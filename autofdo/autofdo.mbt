// AutoFDO without LBR: turn IP samples (perf record -e cpu-clock, works in
// VMs without a hardware PMU) into an LLVM sample profile (text format).
// Input 1: `perf script -F ip,sym,symoff,dso` lines.
// Input 2: `nm` of the binary (symbol -> file address).
// Input 3: `llvm-symbolizer --output-style=JSON --inlining` for each address.
// Output: text sample profile for -fprofile-sample-use.

///|
/// (symbol, offset) per sample of `binary` (matched by dso path suffix).
pub fn parse_perf_script(
  text : String,
  binary : String,
) -> Array[(String, Int64)] {
  let out = []
  let base = match binary.rev_find("/") {
    Some(i) => binary.view(start_offset=i + 1).to_string()
    None => binary
  }
  for line in text.split("\n") {
    let l = line.trim(chars=" \t").to_string()
    // "55b2aaa9c7a3 luaV_execute+0xb43 (/tmp/lt/lua_g)"
    let lp = match l.rev_find("(") {
      Some(i) => i
      None => continue
    }
    let dso = l
      .view(start_offset=lp + 1)
      .to_string()
      .trim_end(chars=")")
      .to_string()
    if !(dso == binary || dso.has_suffix("/" + base)) {
      continue
    }
    let head = l.view(end_offset=lp).to_string().trim(chars=" ").to_string()
    let sp = match head.find(" ") {
      Some(i) => i
      None => continue
    }
    let symoff = head
      .view(start_offset=sp + 1)
      .to_string()
      .trim(chars=" ")
      .to_string()
    match symoff.rev_find("+0x") {
      Some(k) => {
        let sym = symoff.view(end_offset=k).to_string()
        let off = parse_hex(symoff.view(start_offset=k + 3).to_string())
        out.push((sym, off))
      }
      None => ()
    }
  }
  out
}

///|
fn parse_hex(s : String) -> Int64 {
  let mut v = 0L
  for c in s {
    let d = if c >= '0' && c <= '9' {
      c.to_int() - '0'.to_int()
    } else if c >= 'a' && c <= 'f' {
      c.to_int() - 'a'.to_int() + 10
    } else if c >= 'A' && c <= 'F' {
      c.to_int() - 'A'.to_int() + 10
    } else {
      break
    }
    v = v * 16L + d.to_int64()
  }
  v
}

///|
/// nm output -> symbol name -> address (text symbols only).
pub fn parse_nm(text : String) -> Map[String, Int64] {
  let m = {}
  for line in text.split("\n") {
    let parts = line
      .split(" ")
      .map(x => x.to_string())
      .filter(x => x != "")
      .collect()
    if parts.length() == 3 &&
      (parts[1] == "T" || parts[1] == "t" || parts[1] == "W" || parts[1] == "w") {
      m[parts[2]] = parse_hex(parts[0])
    }
  }
  m
}

///|
/// Aggregate samples into address -> count.
pub fn addresses(
  samples : Array[(String, Int64)],
  syms : Map[String, Int64],
) -> Map[Int64, Int32] {
  let m : Map[Int64, Int32] = {}
  for s in samples {
    match syms.get(s.0) {
      Some(a) => {
        let k = a + s.1
        m[k] = m.get(k).unwrap_or(0) + 1
      }
      None => ()
    }
  }
  m
}

///|
priv struct Frame {
  name : String
  line : Int32
  start : Int32
  disc : Int32
}

///|
pub(all) struct Node {
  name : String
  mut total : Int32
  body : Map[String, Int32] // "off" or "off.disc" -> samples
  callees : Map[String, Node] // "off|callee"
}

///|
fn Node::new(name : String) -> Node {
  { name, total: 0, body: {}, callees: {}, }
}

///|
fn frames_of(j : Json) -> Array[Frame] {
  let out = []
  guard j is Object(o) else { return out }
  guard o.get("Symbol") is Some(Array(syms)) else { return out }
  for s in syms {
    guard s is Object(f) else { continue }
    let name = match f.get("FunctionName") {
      Some(String(n)) => n
      _ => continue
    }
    fn num(k : String) -> Int32 {
      match f.get(k) {
        Some(Number(x, ..)) => x.to_int()
        _ => 0
      }
    }
    out.push({
      name,
      line: num("Line"),
      start: num("StartLine"),
      disc: num("Discriminator"),
    })
  }
  out
}

///|
/// Build the profile from symbolizer JSON lines and per-address counts.
pub fn build(
  json_lines : String,
  counts : Map[Int64, Int32],
) -> Map[String, Node] {
  let top : Map[String, Node] = {}
  for line in json_lines.split("\n") {
    let l = line.to_string()
    if l == "" {
      continue
    }
    let j = @json.parse(l) catch { _ => continue }
    let addr = match j {
      Object(o) =>
        match o.get("Address") {
          Some(String(a)) => parse_hex(a.view(start_offset=2).to_string())
          _ => continue
        }
      _ => continue
    }
    let c = counts.get(addr).unwrap_or(0)
    let fs = frames_of(j)
    if c == 0 || fs.length() == 0 || fs[0].name == "??" {
      continue
    }
    let outer = fs[fs.length() - 1]
    let mut node = match top.get(outer.name) {
      Some(n) => n
      None => {
        let n = Node::new(outer.name)
        top[outer.name] = n
        n
      }
    }
    node.total += c
    let mut i = fs.length() - 1
    let mut ok = true
    while i > 0 {
      let f = fs[i]
      let off = f.line - f.start
      if f.line == 0 || off < 0 {
        ok = false
        break
      }
      let key = "\{off}|\{fs[i - 1].name}"
      let child = match node.callees.get(key) {
        Some(n) => n
        None => {
          let n = Node::new(fs[i - 1].name)
          node.callees[key] = n
          n
        }
      }
      child.total += c
      node = child
      i -= 1
    }
    if !ok {
      continue
    }
    let f = fs[0]
    let off = f.line - f.start
    if f.line == 0 || off < 0 {
      continue
    }
    let key = if f.disc > 0 { "\{off}.\{f.disc}" } else { off.to_string() }
    node.body[key] = node.body.get(key).unwrap_or(0) + c
  }
  top
}

///|
fn write_node(sb : StringBuilder, n : Node, indent : Int32) -> Unit {
  let pad = String::make(indent, ' ')
  let keys = n.body.keys().collect()
  keys.sort()
  for k in keys {
    sb.write_string("\{pad}\{k}: \{n.body[k]}\n")
  }
  let cks = n.callees.keys().collect()
  cks.sort()
  for k in cks {
    let c = n.callees[k]
    let off = k.view(end_offset=k.find("|").unwrap()).to_string()
    sb.write_string("\{pad}\{off}: \{c.name}:\{c.total}\n")
    write_node(sb, c, indent + 1)
  }
}

///|
/// LLVM text sample profile.
pub fn to_text(top : Map[String, Node]) -> String {
  let sb = StringBuilder()
  let names = top.keys().collect()
  names.sort()
  for name in names {
    let n = top[name]
    sb.write_string("\{name}:\{n.total}:0\n")
    write_node(sb, n, 1)
  }
  sb.to_string()
}
