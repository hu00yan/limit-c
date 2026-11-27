// Propeller support (basic-block-section relinking, Shen et al., ASPLOS'23).
//
//   -fbasic-block-address-map      emit SHT_LLVM_BB_ADDR_MAP (profiling build)
//   --propeller-profile=DIR|FILE   use DIR/cc_profile.txt (block clusters) and
//                                  DIR/ld_profile.txt (symbol order), e.g. from
//                                  create_llvm_prof on an LBR machine
//   -fbasic-block-sections=list=F  clusters only
//   limitc --propeller-convert BIN PROFILE -o DIR
//                                  build cc/ld profiles from either a BOLT
//                                  instrumentation .fdata or `perf script -F
//                                  ip,brstack` LBR text, using BIN's bb-addr-map
//   --propeller-train="CMD {}"     whole loop on one machine, no LBR needed:
//                                  labels build -> BOLT-instrument -> run CMD ->
//                                  convert -> relink with block sections

///|
struct PBlock {
  id : Int32
  off : Int32 // offset from the function start
  size : Int32
}

///|
struct PFunc {
  name : String
  addr : Int64
  blocks : Array[PBlock]
  count : Map[Int32, Int64] // block id -> executions
  edges : Map[String, Int64] // "src>dst" -> count
}

///|
fn hex_or_dec(s : String) -> Int64 {
  let t = s.trim(chars=" \t").to_string()
  if t.has_prefix("0x") || t.has_prefix("0X") {
    let mut v = 0L
    for c in t.view(start_offset=2) {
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
  } else {
    let mut v = 0L
    for c in t {
      if c < '0' || c > '9' {
        break
      }
      v = v * 10L + (c.to_int() - '0'.to_int()).to_int64()
    }
    v
  }
}

///|
/// Parse `llvm-readobj --bb-addr-map` text output.
pub fn parse_bb_addr_map(text : String) -> Map[String, PFunc] {
  let fs : Map[String, PFunc] = {}
  let mut cur : PFunc? = None
  let mut base = 0L
  let mut id = -1
  let mut off = 0
  for raw in text.split("\n") {
    let l = raw.trim(chars=" \t").to_string()
    if l.has_prefix("At: ") {
      cur = Some({
        name: "",
        addr: hex_or_dec(l.view(start_offset=4).to_string()),
        blocks: [],
        count: {},
        edges: {},
      })
    } else if l.has_prefix("Name: ") {
      match cur {
        Some(f) => {
          let f2 = { ..f, name: l.view(start_offset=6).to_string(), }
          cur = Some(f2)
          fs[f2.name] = f2
          base = f2.addr
        }
        None => ()
      }
    } else if l.has_prefix("Base Address: ") {
      base = hex_or_dec(l.view(start_offset=14).to_string())
    } else if l.has_prefix("ID: ") {
      id = hex_or_dec(l.view(start_offset=4).to_string()).to_int()
    } else if l.has_prefix("Offset: ") {
      off = hex_or_dec(l.view(start_offset=8).to_string()).to_int()
    } else if l.has_prefix("Size: ") {
      match cur {
        Some(f) =>
          match fs.get(f.name) {
            Some(ff) =>
              ff.blocks.push({
                id,
                off: (base - ff.addr).to_int() + off,
                size: hex_or_dec(l.view(start_offset=6).to_string()).to_int(),
              })
            None => ()
          }
        None => ()
      }
    }
  }
  fs
}

///|
fn PFunc::block_at(f : PFunc, off : Int32) -> PBlock? {
  for b in f.blocks {
    if off >= b.off && off < b.off + b.size.max(1) {
      return Some(b)
    }
  }
  None
}

///|
fn PFunc::add_edge(f : PFunc, s : Int32, t : Int32, c : Int64) -> Unit {
  let k = "\{s}>\{t}"
  f.edges[k] = f.edges.get(k).unwrap_or(0L) + c
}

///|
fn PFunc::bump(f : PFunc, id : Int32, c : Int64) -> Unit {
  f.count[id] = f.count.get(id).unwrap_or(0L) + c
}

///|
fn strip_local_suffix(n : String) -> String {
  // BOLT names local symbols "foo/1"
  match n.find("/") {
    Some(i) => n.view(end_offset=i).to_string()
    None => n
  }
}

///|
/// BOLT instrumentation profile: `1 F OFF 1 G OFF MISPRED COUNT` (taken and
/// fall-through edges) and `0 [unknown] 0 1 F 0 0 N` entries.
pub fn apply_fdata(fs : Map[String, PFunc], text : String) -> Unit {
  for raw in text.split("\n") {
    let w = raw.to_string().split(" ").map(x => x.to_string()).to_array()
    if w.length() < 8 {
      continue
    }
    let c = hex_or_dec(w[7])
    let g = strip_local_suffix(w[4])
    // offsets are hex without 0x, the count is decimal
    let toff = hex_or_dec("0x" + w[5]).to_int()
    match fs.get(g) {
      None => continue
      Some(gf) => {
        let f = strip_local_suffix(w[1])
        guard gf.block_at(toff) is Some(tb) else { continue }
        gf.bump(tb.id, c)
        if f == g && w[0] == "1" {
          match gf.block_at(hex_or_dec("0x" + w[2]).to_int()) {
            Some(sb) => gf.add_edge(sb.id, tb.id, c)
            None => ()
          }
        }
      }
    }
  }
}

///|
/// `perf script -F ip,brstack` text: each sample is a list of
/// FROM/TO/flags... branch records, newest first (as LBR stores them).
pub fn apply_brstack(fs : Map[String, PFunc], text : String) -> Unit {
  let funcs = fs.values().to_array()
  funcs.sort_by_key(f => f.addr)
  fn find(a : Int64) -> (PFunc, Int32)? {
    // binary search on start address
    let mut lo = 0
    let mut hi = funcs.length() - 1
    let mut r = -1
    while lo <= hi {
      let m = (lo + hi) / 2
      if funcs[m].addr <= a {
        r = m
        lo = m + 1
      } else {
        hi = m - 1
      }
    }
    if r < 0 {
      return None
    }
    let f = funcs[r]
    let off = (a - f.addr).to_int()
    match f.blocks.last() {
      Some(b) => if off < b.off + b.size { Some((f, off)) } else { None }
      None => None
    }
  }
  for raw in text.split("\n") {
    let recs : Array[(Int64, Int64)] = []
    for tok in raw.to_string().split(" ") {
      let parts = tok.to_string().split("/").map(x => x.to_string()).to_array()
      if parts.length() >= 2 &&
        parts[0].has_prefix("0x") &&
        parts[1].has_prefix("0x") {
        recs.push((hex_or_dec(parts[0]), hex_or_dec(parts[1])))
      }
    }
    // oldest first
    recs.rev_in_place()
    for i, r in recs {
      let (from, to) = r
      // taken branch
      match (find(from), find(to)) {
        (Some((ff, fo)), Some((tf, to_))) =>
          match tf.block_at(to_) {
            Some(tb) => {
              tf.bump(tb.id, 1L)
              if ff.name == tf.name {
                match ff.block_at(fo) {
                  Some(sb) => ff.add_edge(sb.id, tb.id, 1L)
                  None => ()
                }
              }
            }
            None => ()
          }
        _ => ()
      }
      // fall-through range: from this branch's target to the next branch
      if i + 1 < recs.length() {
        let (nfrom, _) = recs[i + 1]
        match (find(to), find(nfrom)) {
          (Some((f1, o1)), Some((f2, o2))) =>
            if f1.name == f2.name && o1 <= o2 {
              let mut prev = -1
              for b in f1.blocks {
                if b.off + b.size > o1 && b.off <= o2 {
                  if prev >= 0 {
                    f1.bump(b.id, 1L)
                    f1.add_edge(prev, b.id, 1L)
                  }
                  prev = b.id
                }
              }
            }
          _ => ()
        }
      }
    }
  }
}

///|
/// Greedy chain layout of the executed blocks (entry first, then the
/// hottest unplaced successor, else the hottest remaining block);
/// unexecuted blocks are left out and go to the function's .cold section.
pub fn PFunc::layout(f : PFunc) -> Array[Int32] {
  let hot = f.blocks.filter(b => f.count.get(b.id).unwrap_or(0L) > 0L)
  if hot.length() == 0 || f.blocks.length() == 0 {
    return []
  }
  let entry = f.blocks[0].id
  let placed : Map[Int32, Bool] = {}
  placed[entry] = true
  let order = [entry]
  let mut cur = entry
  while order.length() <
        hot.length() +
        (if f.count.get(entry).unwrap_or(0L) > 0L { 0 } else { 1 }) {
    let mut best = -1
    let mut bc = 0L
    for b in hot {
      if !placed.contains(b.id) {
        let c = f.edges.get("\{cur}>\{b.id}").unwrap_or(0L)
        if c > bc {
          bc = c
          best = b.id
        }
      }
    }
    if best < 0 {
      for b in hot {
        if !placed.contains(b.id) {
          let c = f.count.get(b.id).unwrap_or(0L)
          if c > bc {
            bc = c
            best = b.id
          }
        }
      }
    }
    if best < 0 {
      break
    }
    placed[best] = true
    order.push(best)
    cur = best
  }
  order
}

///|
fn PFunc::total(f : PFunc) -> Int64 {
  let mut s = 0L
  for _, c in f.count {
    s += c
  }
  s
}

///|
/// (cc_profile.txt, ld_profile.txt) contents.
pub fn propeller_profiles(fs : Map[String, PFunc]) -> (String, String) {
  let hot = fs.values().filter(f => f.total() > 0L).to_array()
  hot.sort_by(fn(a, b) {
    // hottest per byte first
    let sa = a.blocks.fold(init=1, (s, b) => s + b.size)
    let sb = b.blocks.fold(init=1, (s, b) => s + b.size)
    let da = a.total().to_double() / sa.to_double()
    let db = b.total().to_double() / sb.to_double()
    if da > db {
      -1
    } else if da < db {
      1
    } else {
      a.name.compare(b.name)
    }
  })
  let cc = StringBuilder::new()
  let ld = StringBuilder::new()
  cc.write_string("v1\n")
  for f in hot {
    let o = f.layout()
    if o.length() == 0 {
      continue
    }
    cc.write_string("f \{f.name}\nc")
    for id in o {
      cc.write_string(" \{id}")
    }
    cc.write_string("\n")
    ld.write_string(f.name + "\n")
  }
  (cc.to_string(), ld.to_string())
}

///|
fn propeller_convert_files(
  bin : String,
  prof : String,
  outdir : String,
) -> Int32 {
  let tmp = "/tmp/limitc-bbmap-\{@llvm.now_ns()}.txt"
  let ro = llvm_bindir() + "/llvm-readobj"
  if @llvm.system(
      "\{shell_quote(ro)} --bb-addr-map \{shell_quote(bin)} > \{tmp} 2>/dev/null",
    ) !=
    0 {
    @cfront.eprint(
      "limitc: llvm-readobj --bb-addr-map failed (build \{bin} with -fbasic-block-address-map)\n",
    )
    return 1
  }
  let fs = parse_bb_addr_map(read_text(tmp))
  let _ = @llvm.system("rm -f \{tmp}")
  if fs.length() == 0 {
    @cfront.eprint(
      "limitc: \{bin} has no basic block address map (build it with -fbasic-block-address-map)\n",
    )
    return 1
  }
  let text = read_text(prof)
  if text.contains("brstack") ||
    text.contains("/P/") ||
    text.contains("/M/") ||
    text.contains("/-/") {
    apply_brstack(fs, text)
  } else {
    apply_fdata(fs, text)
  }
  let (cc, ld) = propeller_profiles(fs)
  let _ = @llvm.system("mkdir -p \{shell_quote(outdir)}")
  write_text(outdir + "/cc_profile.txt", cc)
  write_text(outdir + "/ld_profile.txt", ld)
  0
}

///|
/// limitc --propeller-convert BIN PROFILE -o DIR
fn propeller_convert(args : Array[String]) -> Unit {
  let pos = []
  let mut out = "propeller"
  let mut i = 2
  while i < args.length() {
    if args[i] == "-o" && i + 1 < args.length() {
      out = args[i + 1]
      i += 2
      continue
    }
    pos.push(args[i])
    i += 1
  }
  if pos.length() != 2 {
    @cfront.die(
      "usage: limitc --propeller-convert BINARY (PROFILE.fdata | perf-script-brstack.txt) -o DIR",
    )
  }
  @cfront.exit_process(propeller_convert_files(pos[0], pos[1], out))
}

///|
/// --propeller-train="CMD {}": labels build, BOLT instrumentation as the
/// profiler (no LBR needed), convert, final build with block sections.
fn propeller_train(args : Array[String]) -> Unit {
  let self_exe = bytes_to_string(lc_self_exe())
  let mut train = ""
  let mut out = "a.out"
  let rest = []
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a.has_prefix("--propeller-train=") {
      train = a.view(start_offset=18).to_string()
    } else {
      if a == "-o" && i + 1 < args.length() {
        out = args[i + 1]
      }
      rest.push(shell_quote(a))
    }
    i += 1
  }
  let abs = if out.has_prefix("/") {
    out
  } else {
    @env.current_dir().unwrap_or(".") + "/" + out
  }
  let lab = abs + ".prop-labels"
  let inst = abs + ".prop-inst"
  let fd = abs + ".prop.fdata"
  let dir = abs + ".propeller"
  let base = rest.filter(a => a != shell_quote(out) && a != "'-o'").join(" ")
  let step = fn(what : String, cmd : String) {
    if @llvm.system(cmd) != 0 {
      @cfront.die("propeller: \{what} failed: \{cmd}")
    }
  }
  step(
    "labels build",
    "\{shell_quote(self_exe)} \{base} -fbasic-block-address-map -fuse-ld=lld -Wl,--emit-relocs -o \{shell_quote(lab)}",
  )
  let _ = @llvm.system("rm -f \{shell_quote(fd)}")
  // BOLT instrumentation is only the profiler here (functions it cannot
  // rewrite, e.g. computed-goto interpreters, are skipped and stay unprofiled)
  if !bolt_run_v(
      false,
      "\{shell_quote(lab)} -instrument -instrumentation-file=\{shell_quote(fd)} -o \{shell_quote(inst)}",
    ) {
    @cfront.die("propeller: llvm-bolt -instrument failed")
  }
  step("training", train.replace_all(old="{}", new=shell_quote(inst)))
  if propeller_convert_files(lab, fd, dir) != 0 {
    @cfront.die("propeller: profile conversion failed")
  }
  step(
    "optimized build",
    "\{shell_quote(self_exe)} \{base} --propeller-profile=\{shell_quote(dir)} -o \{shell_quote(out)}",
  )
  let _ = @llvm.system("rm -f \{shell_quote(inst)} \{shell_quote(lab)}")
  @cfront.exit_process(0)
}
