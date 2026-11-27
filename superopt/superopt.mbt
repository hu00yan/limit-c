// Souper-style integer superoptimizer, in MoonBit.
// Harvests single-output integer DAGs (depth <= 3, single-use interior nodes)
// from each basic block of an optimized LLVM module, enumerates cheaper
// candidate expressions, filters them by random testing and rewrites only
// when z3 proves bit-vector equivalence for all inputs.

///|
#borrow(a, b)
extern "C" fn lc_z3_equiv(
  a : Bytes,
  b : Bytes,
  width : Int32,
  timeout_ms : Int32,
) -> Int32 = "lc_z3_equiv"

///|
fn cstr(s : String) -> Bytes {
  let b = Bytes::make(s.length() + 1, b'\x00')
  let fa = FixedArray::make(s.length() + 1, b'\x00')
  for i in 0..<s.length() {
    fa[i] = (s.at(i).to_int() & 0xFF).to_byte()
  }
  ignore(b)
  Bytes::from_fixedarray(fa)
}

///|
/// 1 proved, 0 refuted, -1 unknown
pub fn z3_equiv(a : String, b : String, width : Int32) -> Int32 {
  lc_z3_equiv(cstr(a), cstr(b), width, 500)
}

///|
#derive(Eq, Debug)
pub(all) enum Expr {
  Leaf(Int32)
  Const(Int64)
  Bin(String, Expr, Expr)
}

///|
pub fn Expr::cost(self : Expr) -> Int32 {
  match self {
    Bin(_, a, b) => 1 + a.cost() + b.cost()
    _ => 0
  }
}

///|
pub fn Expr::to_sexpr(self : Expr) -> String {
  match self {
    Leaf(i) => "v\{i}"
    Const(c) => "#\{c}"
    Bin(op, a, b) => "(\{op} \{a.to_sexpr()} \{b.to_sexpr()})"
  }
}

///|
fn mask(v : Int64, w : Int32) -> Int64 {
  if w >= 64 {
    v
  } else {
    v & ((1L << w) - 1L)
  }
}

///|
fn sext(v : Int64, w : Int32) -> Int64 {
  if w >= 64 {
    v
  } else {
    v << (64 - w) >> (64 - w)
  }
}

///|
pub fn Expr::eval(self : Expr, env : Array[Int64], w : Int32) -> Int64 {
  match self {
    Leaf(i) => mask(env[i], w)
    Const(c) => mask(c, w)
    Bin(op, a, b) => {
      let x = a.eval(env, w)
      let y = b.eval(env, w)
      let r = match op {
        "add" => x + y
        "sub" => x - y
        "mul" => x * y
        "and" => x & y
        "or" => x | y
        "xor" => x ^ y
        "shl" => if y.to_int() >= w || y < 0L { 0L } else { x << y.to_int() }
        "lshr" =>
          if y.to_int() >= w || y < 0L {
            0L
          } else {
            (x.reinterpret_as_uint64() >> y.to_int()).reinterpret_as_int64()
          }
        _ =>
          if y.to_int() >= w || y < 0L {
            if sext(x, w) < 0L {
              -1L
            } else {
              0L
            }
          } else {
            sext(x, w) >> y.to_int()
          }
      }
      mask(r, w)
    }
  }
}

///|
struct Inst {
  line : Int32
  name : String
  op : String
  width : Int32
  a : String
  b : String
  block : Int32
}

///|
let int_ops : Array[String] = [
  "add", "sub", "mul", "and", "or", "xor", "shl", "lshr", "ashr",
]

///|
let flag_words : Array[String] = ["nuw", "nsw", "exact", "disjoint"]

///|
fn parse_binop(line : String, idx : Int32, block : Int32) -> Inst? {
  let t = line.trim(chars=" \t").to_string()
  if !t.has_prefix("%") {
    return None
  }
  let eq = match t.find(" = ") {
    Some(e) => e
    None => return None
  }
  let name = t.view(end_offset=eq).to_string()
  let rest = t.view(start_offset=eq + 3).to_string()
  let words = rest
    .split(" ")
    .map(x => x.to_string())
    .filter(x => x != "")
    .collect()
  if words.length() < 4 || !int_ops.contains(words[0]) {
    return None
  }
  let mut k = 1
  while k < words.length() && flag_words.contains(words[k]) {
    k += 1
  }
  if k + 2 >= words.length() {
    return None
  }
  let ty = words[k]
  let width = match ty {
    "i8" => 8
    "i16" => 16
    "i32" => 32
    "i64" => 64
    _ => return None
  }
  let a = words[k + 1]
  if !a.has_suffix(",") {
    return None
  }
  let b = words[k + 2]
  if k + 3 != words.length() {
    return None // metadata or vector forms
  }
  Some({
    line: idx,
    name,
    op: words[0],
    width,
    a: a.view(end_offset=a.length() - 1).to_string(),
    b,
    block,
  })
}

///|
fn is_int_literal(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for i in 0..<s.length() {
    let c = s.at(i).to_int()
    if !((c >= '0' && c <= '9') || (i == 0 && c == '-')) {
      return false
    }
  }
  s != "-"
}

///|
fn parse_i64(s : String) -> Int64 {
  let mut v = 0L
  let mut neg = false
  for i in 0..<s.length() {
    let c = s.at(i).to_int()
    if c == '-' {
      neg = true
    } else {
      v = v * 10L + (c - '0').to_int64()
    }
  }
  if neg {
    -v
  } else {
    v
  }
}

///|
pub struct Stats {
  mut roots : Int32
  mut candidates : Int32
  mut z3_calls : Int32
  mut rewrites : Int32
  log : Array[String]
}

///|
fn count_uses(body : Array[String], name : String) -> Int32 {
  let mut n = 0
  for l in body {
    let mut i = 0
    while true {
      match l.view(start_offset=i).find(name) {
        None => break
        Some(p) => {
          let e = i + p + name.length()
          let next_ok = e >= l.length() ||
            ({
              let c = l.at(e).to_int()
              !((c >= 'a' && c <= 'z') ||
              (c >= 'A' && c <= 'Z') ||
              (c >= '0' && c <= '9') ||
              c == '_' ||
              c == '.')
            })
          if next_ok {
            n += 1
          }
          i = e
        }
      }
    }
  }
  n
}

///|
fn candidates(
  leaves : Int32,
  consts : Array[Int64],
  w : Int32,
  max_cost : Int32,
) -> Array[Expr] {
  let atoms : Array[Expr] = []
  for i in 0..<leaves {
    atoms.push(Leaf(i))
  }
  let cs = [0L, 1L, -1L]
  for c in consts {
    if !cs.contains(c) {
      cs.push(c)
    }
  }
  let catoms = cs.map(c => Const(c))
  let out : Array[Expr] = []
  for a in atoms {
    out.push(a)
  }
  for c in catoms {
    out.push(c)
  }
  if max_cost >= 2 {
    for op in ["add", "sub", "mul", "and", "or", "xor"] {
      for x in atoms {
        for y in atoms {
          out.push(Bin(op, x, y))
        }
        for c in catoms {
          out.push(Bin(op, x, c))
        }
      }
    }
    for op in ["shl", "lshr", "ashr"] {
      for x in atoms {
        for c in cs {
          if c > 0L && c < w.to_int64() {
            out.push(Bin(op, x, Const(c)))
          }
        }
      }
    }
  }
  out
}

///|
let rng_state : Ref[UInt64] = { val: 0x9E3779B97F4A7C15UL, }

///|
fn rnd() -> Int64 {
  let mut x = rng_state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  rng_state.val = x
  x.reinterpret_as_int64()
}

///|
fn random_equiv(a : Expr, b : Expr, leaves : Int32, w : Int32) -> Bool {
  let specials = [0L, 1L, -1L, 2L, 0x80L, 0x8000_0000L, 0x7FFF_FFFFL]
  for t in 0..<24 {
    let env = []
    for i in 0..<leaves {
      env.push(
        if t < specials.length() {
          specials[(t + i) % specials.length()]
        } else {
          rnd()
        },
      )
    }
    if a.eval(env, w) != b.eval(env, w) {
      return false
    }
  }
  true
}

///|
fn render_candidate(
  e : Expr,
  leaf_names : Array[String],
  w : Int32,
  name : String,
) -> String {
  let lines : Array[String] = []
  let mut k = 0
  fn go(x : Expr, dst : String) -> String {
    match x {
      Leaf(i) => leaf_names[i]
      Const(c) => c.to_string()
      Bin(op, a, b) => {
        let sa = go(a, "")
        let sb = go(b, "")
        let d = if dst != "" {
          dst
        } else {
          k += 1
          "\{name}.so\{k}"
        }
        lines.push("  \{d} = \{op} i\{w} \{sa}, \{sb}")
        d
      }
    }
  }

  match e {
    Leaf(_) | Const(_) => "  \{name} = add i\{w} \{go(e, "")}, 0"
    _ => {
      let _ = go(e, name)
      lines.join("\n")
    }
  }
}

///|
/// Fixed probe inputs for observational-equivalence pruning.
fn probes(leaves : Int32) -> Array[Array[Int64]] {
  let specials = [
    0L, 1L, -1L, 2L, 0x80L, 0x8000_0000L, 0x7FFF_FFFFL, 3L, 0x5555L,
  ]
  let out = []
  for t in 0..<20 {
    let env = []
    for i in 0..<leaves {
      env.push(
        if t < specials.length() {
          specials[(t + 2 * i) % specials.length()]
        } else {
          (0x9E3779B97F4A7C15L * (t * 7 + i + 1).to_int64()) ^
          (t.to_int64() << 17)
        },
      )
    }
    out.push(env)
  }
  out
}

///|
fn signature(e : Expr, ps : Array[Array[Int64]], w : Int32) -> Int64 {
  // 64-bit fingerprint of the outputs on the probes (FNV-style mixing);
  // a collision only costs a wasted z3 call, never a wrong rewrite.
  let mut h = 0xcbf29ce484222325L
  for env in ps {
    h = (h ^ mask(e.eval(env, w), w)) * 0x100000001b3L
  }
  h
}

///|
/// Enumerative synthesis (Souper-style, bottom-up with observational
/// equivalence): all expressions of cost <= 2 over the leaves and constants,
/// plus constants synthesised from input/output examples
/// (x op c with c solved from one probe and checked on the rest).
/// Returns candidates cheaper than `max_cost` whose probe signature matches
/// `target`, cheapest first.
fn synthesize(
  target : Expr,
  leaves : Int32,
  consts : Array[Int64],
  w : Int32,
  max_cost : Int32,
) -> Array[Expr] {
  let ps = probes(leaves)
  let want = signature(target, ps, w)
  let found : Array[Expr] = []
  let seen : Map[Int64, Bool] = {}
  let level0 : Array[Expr] = []
  for i in 0..<leaves {
    level0.push(Leaf(i))
  }
  let cs = [0L, 1L, -1L]
  for c in consts {
    if !cs.contains(c) {
      cs.push(c)
    }
  }
  for c in cs {
    level0.push(Const(c))
  }
  for e in level0 {
    let sg = signature(e, ps, w)
    if sg == want {
      found.push(e)
    }
    seen[sg] = true
  }
  if max_cost <= 1 {
    return found
  }
  // constants from examples: x op c
  for i in 0..<leaves {
    let x0 = ps[0][i]
    let t0 = target.eval(ps[0], w)
    for op in ["add", "sub", "xor"] {
      let c = match op {
        "add" => t0 - x0
        "sub" => x0 - t0
        _ => t0 ^ x0
      }
      let c = sext(mask(c, w), w)
      let e = Bin(op, Leaf(i), Const(c))
      if signature(e, ps, w) == want {
        found.push(e)
      }
    }
  }
  let bin_ops = ["add", "sub", "mul", "and", "or", "xor"]
  let shift_ops = ["shl", "lshr", "ashr"]
  let level1 : Array[Expr] = []
  fn consider(e : Expr, keep : Array[Expr]) -> Unit {
    let sg = signature(e, ps, w)
    if sg == want {
      found.push(e)
    }
    if !seen.contains(sg) {
      seen[sg] = true
      keep.push(e)
    }
  }

  for op in bin_ops {
    for x in level0 {
      for y in level0 {
        if x is Const(_) && y is Const(_) {
          continue
        }
        consider(Bin(op, x, y), level1)
      }
    }
  }
  for op in shift_ops {
    for x in level0 {
      for c in 1..<w {
        if x is Leaf(_) {
          consider(Bin(op, x, Const(c.to_int64())), level1)
        }
      }
    }
  }
  if max_cost <= 2 || found.length() > 0 || leaves > 3 {
    return found
  }
  // cost 2: one level-1 node combined with an atom
  let level2 : Array[Expr] = []
  for op in bin_ops {
    for x in level1 {
      for y in level0 {
        consider(Bin(op, x, y), level2)
        if op == "sub" {
          consider(Bin(op, y, x), level2)
        }
      }
    }
    if found.length() > 0 {
      break
    }
  }
  if found.length() == 0 {
    for op in shift_ops {
      for x in level1 {
        for c in 1..<w {
          consider(Bin(op, x, Const(c.to_int64())), level2)
        }
      }
    }
  }
  found
}

///|
/// Run the superoptimizer over textual LLVM IR. Returns the rewritten text.
pub fn run(
  ir : String,
  max_roots~ : Int32 = 2000,
  cross_block~ : Bool = true,
) -> (String, Stats) {
  let lines = ir.split("\n").map(x => x.to_string()).collect()
  let stats = { roots: 0, candidates: 0, z3_calls: 0, rewrites: 0, log: [], }
  let mut i = 0
  while i < lines.length() {
    if !lines[i].has_prefix("define ") {
      i += 1
      continue
    }
    // function body [i+1, end)
    let mut end = i + 1
    while end < lines.length() && lines[end] != "}" {
      end += 1
    }
    let body = lines[i + 1:end].to_array()
    let defs : Map[String, Inst] = {}
    let mut block = 0
    let insts = []
    for k, l in body {
      if l.length() > 0 &&
        !l.has_prefix(" ") &&
        !l.has_prefix(";") &&
        l.contains(":") {
        block += 1
      }
      match parse_binop(l, i + 1 + k, block) {
        Some(ins) => {
          defs[ins.name] = ins
          insts.push(ins)
        }
        None => ()
      }
    }
    let uses : Map[String, Int32] = {}
    for ins in insts {
      uses[ins.name] = count_uses(body, ins.name) - 1
    }
    for root in insts {
      if stats.roots >= max_roots {
        break
      }
      let leaf_names : Array[String] = []
      let consts : Array[Int64] = []
      fn build(s : String, depth : Int32, blk : Int32) -> Expr {
        if is_int_literal(s) {
          let c = parse_i64(s)
          if !consts.contains(c) {
            consts.push(c)
          }
          return Const(c)
        }
        match defs.get(s) {
          Some(d) =>
            // cross-block: a single-use def dominates its only use, and its
            // operands dominate it, so the rewrite at the root is valid
            if depth < 4 &&
              (d.block == blk || cross_block) &&
              uses.get(s).unwrap_or(2) == 1 &&
              (
                (d.op != "shl" && d.op != "lshr" && d.op != "ashr") ||
                is_int_literal(d.b)
              ) {
              return Bin(
                d.op,
                build(d.a, depth + 1, blk),
                build(d.b, depth + 1, blk),
              )
            }
          None => ()
        }
        match leaf_names.search(s) {
          Some(ix) => Leaf(ix)
          None => {
            leaf_names.push(s)
            Leaf(leaf_names.length() - 1)
          }
        }
      }

      let e = Bin(
        root.op,
        build(root.a, 1, root.block),
        build(root.b, 1, root.block),
      )
      let cost = e.cost()
      if cost < 2 || leaf_names.length() > 4 {
        continue
      }
      stats.roots += 1
      let se = e.to_sexpr()
      let mut done = false
      let cands = synthesize(e, leaf_names.length(), consts, root.width, cost)
      cands.sort_by((a, b) => a.cost() - b.cost())
      for cand in cands {
        if done || cand.cost() >= cost {
          continue
        }
        stats.candidates += 1
        if !random_equiv(e, cand, leaf_names.length(), root.width) {
          continue
        }
        stats.z3_calls += 1
        if z3_equiv(se, cand.to_sexpr(), root.width) == 1 {
          lines[root.line] = render_candidate(
            cand,
            leaf_names,
            root.width,
            root.name,
          )
          stats.rewrites += 1
          stats.log.push(
            "\{root.name}: \{se} (cost \{cost}) => \{cand.to_sexpr()} (cost \{cand.cost()})",
          )
          done = true
        }
      }
    }
    i = end + 1
  }
  (lines.join("\n"), stats)
}
