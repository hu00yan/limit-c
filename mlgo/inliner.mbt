// MLGO inlining advisor in MoonBit: per call site, approximate the MLGO
// features from textual LLVM IR, ask the official inlining-Oz-v1.2 policy
// (run by the TFLite interpreter in tflite.mbt) and pin the decision as a
// call-site attribute (alwaysinline / noinline) so the LLVM pipeline obeys it.
// Port of the earlier scripts/opt/mlgo_inliner.py (features are approximate,
// weights are the official ones).

///|
let oz_threshold = 25

///|
let call_penalty = 5

///|
let last_call_static_bonus = 15000

///|
struct FnInfo {
  name : String
  first : Int32 // index of first body line
  last : Int32 // index of closing "}"
  internal : Bool
  noinline : Bool
  mut n_bbs : Int32
  mut n_insts : Int32
  mut n_loops : Int32
  mut n_edges : Int32
  mut n_switches : Int32
  mut n_cond : Int32
}

///|
fn ident_end(s : String, start : Int32) -> Int32 {
  let mut i = start
  while i < s.length() {
    let c = s.at(i).to_int()
    if (c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') ||
      (c >= '0' && c <= '9') ||
      c == '_' ||
      c == '.' ||
      c == '$' {
      i += 1
    } else {
      break
    }
  }
  i
}

///|
fn label_refs(line : String) -> Array[String] {
  let out = []
  let mut i = 0
  while true {
    match line.view(start_offset=i).find("label %") {
      None => break
      Some(p) => {
        let s = i + p + 7
        let e = ident_end(line, s)
        out.push(line.view(start_offset=s, end_offset=e).to_string())
        i = e
      }
    }
  }
  out
}

///|
fn parse_fns(lines : Array[String]) -> Array[FnInfo] {
  let out = []
  // function attribute groups: "attributes #3 = { ... noinline ... }"
  let groups : Map[String, String] = {}
  for l in lines {
    if l.has_prefix("attributes #") {
      match l.find(" = ") {
        Some(eq) => groups[l.view(start_offset=11, end_offset=eq).to_string()] = l
        None => ()
      }
    }
  }
  fn group_attrs(l : String) -> String {
    // attribute group references after the ')' of the parameter list
    let mut acc = ""
    let mut k = 0
    while k < l.length() {
      if l[k] == '#' {
        let mut e = k + 1
        while e < l.length() && l[e] >= '0' && l[e] <= '9' {
          e += 1
        }
        if e > k + 1 {
          acc = acc + groups.get(l.view(start_offset=k, end_offset=e).to_string()).unwrap_or("")
        }
        k = e
      } else {
        k += 1
      }
    }
    acc
  }
  let mut i = 0
  while i < lines.length() {
    let l = lines[i]
    if l.has_prefix("define ") {
      let at = l.find("@").unwrap_or(0)
      let e = ident_end(l, at + 1)
      let name = l.view(start_offset=at + 1, end_offset=e).to_string()
      let mut j = i + 1
      while j < lines.length() && lines[j] != "}" {
        j += 1
      }
      let f = {
        name,
        first: i + 1,
        last: j,
        internal: l.contains(" internal ") || l.contains(" private "),
        noinline: l.contains("noinline") || l.contains("optnone") ||
          group_attrs(l).contains("noinline") || group_attrs(l).contains("optnone"),
        n_bbs: 1,
        n_insts: 0,
        n_loops: 0,
        n_edges: 0,
        n_switches: 0,
        n_cond: 0,
      }
      let seen : Map[String, Bool] = {}
      for k in (i + 1)..<j {
        let t = lines[k].trim(chars=" \t").to_string()
        if t.length() == 0 || t.has_prefix(";") {
          continue
        }
        if !lines[k].has_prefix(" ") && t.contains(":") {
          let lab = t.view(end_offset=t.find(":").unwrap_or(0)).to_string()
          if !seen.contains(lab) {
            seen[lab] = true
            f.n_bbs += 1
          }
          continue
        }
        f.n_insts += 1
        if t.has_prefix("switch ") {
          f.n_switches += 1
          f.n_cond += 1
          f.n_edges += label_refs(t).length()
        } else if t.has_prefix("br ") {
          let ds = label_refs(t)
          f.n_edges += ds.length()
          if ds.length() >= 2 {
            f.n_cond += 1
          }
          for d in ds {
            if seen.contains(d) {
              f.n_loops += 1
            }
          }
        }
      }
      out.push(f)
      i = j + 1
    } else {
      i += 1
    }
  }
  out
}

///|
struct Site {
  line : Int32
  callee : String
  args : Array[String]
}

///|
fn split_args(inner : String) -> Array[String] {
  let parts = []
  let mut depth = 0
  let buf = StringBuilder()
  for i in 0..<inner.length() {
    let c = inner.at(i).to_int()
    if c == '(' || c == '{' || c == '[' || c == '<' {
      depth += 1
      buf.write_char(Int32::unsafe_to_char(c))
    } else if c == ')' || c == '}' || c == ']' || c == '>' {
      depth -= 1
      buf.write_char(Int32::unsafe_to_char(c))
    } else if c == ',' && depth == 0 {
      parts.push(buf.to_string().trim(chars=" ").to_string())
      buf.reset()
    } else {
      buf.write_char(Int32::unsafe_to_char(c))
    }
  }
  let last = buf.to_string().trim(chars=" ").to_string()
  if last != "" {
    parts.push(last)
  }
  parts
}

///|
fn call_site(line : String, idx : Int32) -> Site? {
  let t = line.trim(chars=" \t").to_string()
  if !(t.contains("call ") &&
    (
      t.has_prefix("call ") ||
      t.has_prefix("tail call ") ||
      t.has_prefix("notail call ") ||
      t.contains(" = call ") ||
      t.contains(" = tail call ")
    )) {
    return None
  }
  if t.contains("musttail") || t.contains(" asm ") {
    return None
  }
  let at = match t.find("@") {
    Some(a) => a
    None => return None
  }
  let e = ident_end(t, at + 1)
  let callee = t.view(start_offset=at + 1, end_offset=e).to_string()
  if callee.has_prefix("llvm.") || e >= t.length() || t.at(e).to_int() != '(' {
    return None
  }
  let mut depth = 0
  let mut close = e
  for j in e..<t.length() {
    let c = t.at(j).to_int()
    if c == '(' {
      depth += 1
    } else if c == ')' {
      depth -= 1
      if depth == 0 {
        close = j
        break
      }
    }
  }
  let inner = t.view(start_offset=e + 1, end_offset=close).to_string()
  Some({
    line: idx,
    callee,
    args: if inner == "" {
      []
    } else {
      split_args(inner)
    },
  })
}

///|
fn is_const_arg(a : String) -> Bool {
  if a.contains("null") ||
    a.contains("undef") ||
    a.contains("poison") ||
    a.contains("zeroinitializer") {
    return true
  }
  if a.contains("%") || a.contains("@") {
    return false
  }
  a.has_prefix("i") || a.has_prefix("float ") || a.has_prefix("double ")
}

///|
pub struct Decision {
  caller : String
  callee : String
  decision : Int32
  cost_estimate : Int32
}

///|
pub fn features(
  caller_bbs : Int32,
  caller_cond : Int32,
  callee : FnInfo?,
  nargs : Int32,
  const_args : Int32,
  users : Int32,
  is_last : Bool,
) -> Map[String, Double] {
  let (cost, bbs, insts, loops, multi, cond, sw, internal, edges) = match
    callee {
    None => (400, 8, 40, 0, 1, 4, 0, false, 0)
    Some(c) =>
      (
        c.n_insts.max(1),
        c.n_bbs,
        c.n_insts,
        c.n_loops,
        if c.n_bbs > 1 {
          1
        } else {
          0
        },
        c.n_cond,
        c.n_switches,
        c.internal,
        c.n_edges,
      )
  }
  let callsite_cost = call_penalty + nargs
  let last_bonus = if is_last && internal { last_call_static_bonus } else { 0 }
  let mut default = if cost + callsite_cost - last_bonus / 1000 <= oz_threshold {
    1
  } else {
    0
  }
  if last_bonus > 0 && users <= 1 {
    default = 1
  }
  let f : Map[String, Double] = {}
  let set = fn(k : String, v : Int32) { f[k] = v.to_double() }
  set("call_argument_setup", 2 * nargs)
  set("call_penalty", call_penalty)
  set("callee_basic_block_count", bbs)
  set("callee_conditionally_executed_blocks", cond)
  set("callee_users", users.max(1))
  set("caller_basic_block_count", caller_bbs)
  set("caller_conditionally_executed_blocks", caller_cond)
  set("callsite_cost", callsite_cost)
  set("constant_args", const_args)
  set("cost_estimate", cost)
  set("edge_count", edges)
  set("inlining_default", default)
  set("is_multiple_blocks", multi)
  set("last_call_to_static_bonus", last_bonus)
  set("lowered_call_arg_setup", 2 * nargs)
  set("node_count", insts)
  set("nr_ctant_params", const_args)
  set("num_loops", loops)
  set("switch_penalty", 5 * sw)
  set("threshold", oz_threshold)
  f
}

///|
pub fn Model::decide(
  self : Model,
  feats : Map[String, Double],
) -> Int32 raise TFLiteError {
  let feed : Map[Int32, Double] = {}
  for k, v in feats {
    match self.input_index(k) {
      Some(i) => feed[i] = v
      None => ()
    }
  }
  self.invoke(feed)
  self.output_value().to_int()
}

///|
fn annotate(line : String, attr : String) -> String {
  if line.contains("alwaysinline") || line.contains("noinline") {
    line
  } else {
    match line.find(", !") {
      Some(p) =>
        line.view(end_offset=p).to_string() +
        " " +
        attr +
        line.view(start_offset=p).to_string()
      None => line + " " + attr
    }
  }
}

///|
/// Annotate every direct call to a defined function with the policy decision.
pub fn apply(
  ir : String,
  model : Model,
) -> (String, Array[Decision]) raise TFLiteError {
  let lines = ir.split("\n").map(x => x.to_string()).collect()
  let fns = parse_fns(lines)
  let by_name : Map[String, FnInfo] = {}
  for f in fns {
    by_name[f.name] = f
  }
  let sites_of : Map[String, Array[Site]] = {}
  let users : Map[String, Int32] = {}
  for f in fns {
    let ss = []
    for k in f.first..<f.last {
      match call_site(lines[k], k) {
        Some(s) => {
          ss.push(s)
          if s.callee != f.name {
            users[s.callee] = users.get(s.callee).unwrap_or(0) + 1
          }
        }
        None => ()
      }
    }
    sites_of[f.name] = ss
  }
  // Safety rails LLVM's own ML advisor gets from the inliner: never force
  // inlining inside a recursive SCC, never force a big callee, and cap how
  // much any one caller may grow (the model's "yes" is then left to LLVM).
  let scc = scc_ids(fns, sites_of)
  // 1. model decision for every site
  let dec : Map[Int32, Int32] = {} // line -> decision
  let out = []
  for f in fns {
    for s in sites_of[f.name] {
      if s.callee == f.name {
        continue
      }
      let callee = by_name.get(s.callee)
      match callee {
        None => continue // declarations cannot be inlined
        Some(c) => if c.noinline { continue }
      }
      let u = users.get(s.callee).unwrap_or(1)
      let is_last = callee.map(c => c.internal).unwrap_or(false) && u <= 1
      let nconst = s.args.filter(a => is_const_arg(a)).length()
      let feats = features(
        f.n_bbs,
        f.n_cond,
        callee,
        s.args.length(),
        nconst,
        u,
        is_last,
      )
      let d = model.decide(feats)
      dec[s.line] = d
      out.push({
        caller: f.name,
        callee: s.callee,
        decision: d,
        cost_estimate: feats["cost_estimate"].to_int(),
      })
    }
  }
  // 2. force the "yes" sites bottom-up with the size of everything that will
  //    be inlined transitively (alwaysinline sites are copied along).
  let eff : Map[String, Int32] = {}
  fn effsize(name : String) -> Int32 {
    match eff.get(name) {
      Some(e) => return e
      None => ()
    }
    eff[name] = 1 << 30 // cycle guard
    let f = by_name[name]
    let mut total = f.n_insts
    for s in sites_of.get(name).unwrap_or([]) {
      if dec.get(s.line) != Some(1) || scc.get(name) == scc.get(s.callee) {
        continue
      }
      let ce = effsize(s.callee)
      if ce <= max_forced_callee &&
        total + ce <= max_caller_growth.max(f.n_insts * 2) {
        lines[s.line] = annotate(lines[s.line], "alwaysinline")
        total += ce
      }
    }
    eff[name] = total
    total
  }
  for f in fns {
    let _ = effsize(f.name)
    for s in sites_of[f.name] {
      if dec.get(s.line) == Some(0) {
        lines[s.line] = annotate(lines[s.line], "noinline")
      }
    }
  }
  (lines.join("\n"), out)
}

///|
pub fn load_model(path : String) -> Model raise TFLiteError {
  let b = @fs.read_file_to_bytes(path) catch {
    _ => raise TFLiteError("cannot read \{path}")
  }
  Model::load(b)
}

///|
let max_forced_callee : Int32 = 400

///|
let max_caller_growth : Int32 = 4000

///|
/// Strongly connected components of the direct-call graph (Tarjan).
fn scc_ids(
  fns : Array[FnInfo],
  sites_of : Map[String, Array[Site]],
) -> Map[String, Int32] {
  let index : Map[String, Int32] = {}
  let low : Map[String, Int32] = {}
  let on : Map[String, Bool] = {}
  let stack : Array[String] = []
  let comp : Map[String, Int32] = {}
  let defined : Map[String, Bool] = {}
  for f in fns {
    defined[f.name] = true
  }
  let mut counter = 0
  let mut ncomp = 0
  fn strong(v : String) -> Unit {
    index[v] = counter
    low[v] = counter
    counter += 1
    stack.push(v)
    on[v] = true
    for s in sites_of.get(v).unwrap_or([]) {
      let w = s.callee
      if !defined.contains(w) {
        continue
      }
      if !index.contains(w) {
        strong(w)
        low[v] = low[v].min(low[w])
      } else if on.contains(w) {
        low[v] = low[v].min(index[w])
      }
    }
    if low[v] == index[v] {
      while true {
        let w = stack.pop().unwrap()
        on.remove(w)
        comp[w] = ncomp
        if w == v {
          break
        }
      }
      ncomp += 1
    }
  }
  for f in fns {
    if !index.contains(f.name) {
      strong(f.name)
    }
  }
  comp
}
