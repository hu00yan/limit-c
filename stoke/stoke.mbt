// STOKE-style search over short x86 AVX fragments (port of the v0
// scripts/opt/stoke_search.py). Not Stanford STOKE: it implements the public
// algorithm -- exhaustive + MCMC search over a small XMM instruction set,
// accepted only when a battery of random tests agrees with the target.

///|
#derive(Eq)
pub(all) struct Ins {
  op : String // vmov vadd vmul vsub vxor vfmadd231 vfmadd213 vfmadd132
  dst : Int32
  s1 : Int32
  s2 : Int32
  tag : String // ss | ps
}

///|
let ops : Array[String] = [
  "vmov", "vadd", "vmul", "vsub", "vxor", "vfmadd231", "vfmadd213", "vfmadd132",
]

///|
let nreg = 16

///|
priv struct State {
  xmm : Array[Array[Double]]
}

///|
fn State::clone(self : State) -> State {
  { xmm: self.xmm.map(r => r.copy()), }
}

///|
fn exec_ins(st : State, i : Ins, lanes : Int32) -> Unit {
  let n = if i.tag == "ss" { 1 } else { lanes }
  let d = st.xmm[i.dst].copy()
  let a = st.xmm[i.s1]
  let b = st.xmm[i.s2]
  for k in 0..<n {
    d[k] = match i.op {
      "vmov" => a[k]
      "vadd" => a[k] + b[k]
      "vmul" => a[k] * b[k]
      "vsub" => a[k] - b[k]
      "vxor" => 0.0
      "vfmadd231" => d[k] + a[k] * b[k]
      "vfmadd213" => a[k] * d[k] + b[k]
      "vfmadd132" => d[k] * b[k] + a[k]
      _ => d[k]
    }
  }
  st.xmm[i.dst] = d
}

///|
fn run_prog(p : Array[Ins], st : State, lanes : Int32) -> State {
  let c = st.clone()
  for i in p {
    exec_ins(c, i, lanes)
  }
  c
}

///|
priv struct Rng {
  mut s : UInt64
}

///|
fn Rng::next(self : Rng) -> UInt64 {
  let mut x = self.s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.s = x
  x
}

///|
fn Rng::below(self : Rng, n : Int32) -> Int32 {
  (self.next() % n.to_uint64()).to_int()
}

///|
fn Rng::unit(self : Rng) -> Double {
  (self.next() >> 11).to_double() / 9007199254740992.0
}

///|
fn close(x : Double, y : Double) -> Bool {
  let ax = x - y
  let ad = if ax < 0.0 { -ax } else { ax }
  let ay = if y < 0.0 { -y } else { y }
  ad <= 1.0e-6 + 1.0e-5 * ay
}

///|
priv struct Tests {
  cases : Array[(State, State)]
  lanes : Int32
  live : Array[Int32]
}

///|
fn make_tests(
  target : Array[Ins],
  n : Int32,
  lanes : Int32,
  seed : Int32,
  live : Array[Int32],
) -> Tests {
  let r = { s: (seed.to_uint64() * 0x9E3779B97F4A7C15UL) | 1, }
  let cases = []
  for _ in 0..<n {
    let xmm = Array::makei(nreg, _ => {
      Array::makei(16, _ => r.unit() * 16.0 - 8.0)
    })
    let st = { xmm, }
    cases.push((st, run_prog(target, st, lanes)))
  }
  { cases, lanes, live, }
}

///|
fn correct(p : Array[Ins], t : Tests) -> Bool {
  for c in t.cases {
    let got = run_prog(p, c.0, t.lanes)
    for r in t.live {
      for k in 0..<t.lanes {
        if !close(got.xmm[r][k], c.1.xmm[r][k]) {
          return false
        }
      }
    }
  }
  true
}

///|
fn universe(tag : String, regs : Array[Int32]) -> Array[Ins] {
  let out = []
  for op in ops {
    for d in regs {
      for a in regs {
        if op == "vmov" {
          out.push({ op, dst: d, s1: a, s2: 0, tag, })
          continue
        }
        for b in regs {
          out.push({ op, dst: d, s1: a, s2: b, tag, })
        }
      }
    }
  }
  out
}

///|
fn exhaustive(
  target : Array[Ins],
  t : Tests,
  u : Array[Ins],
  max_len : Int32,
) -> Array[Ins]? {
  if max_len >= 1 {
    for a in u {
      if [a].length() < target.length() && correct([a], t) {
        return Some([a])
      }
    }
  }
  if max_len >= 2 && target.length() > 2 {
    for a in u {
      for b in u {
        if correct([a, b], t) {
          return Some([a, b])
        }
      }
    }
  }
  None
}

///|
fn mcmc(
  target : Array[Ins],
  t : Tests,
  u : Array[Ins],
  iters : Int32,
  seed : Int32,
) -> Array[Ins]? {
  let r = { s: ((seed.to_uint64() + 0x1234567UL) * 0x2545F4914F6CDD1DUL) | 1, }
  let mut cur = target.copy()
  let mut best : Array[Ins]? = None
  let mut best_cost = target.length()
  for it in 0..<iters {
    let temp = @math.maximum(
      0.15,
      2.0 * (1.0 - it.to_double() / iters.to_double()),
    )
    let cand = cur.copy()
    match r.below(5) {
      2 =>
        if cand.length() > 0 {
          cand.remove(r.below(cand.length())) |> ignore
        }
      3 => cand.insert(r.below(cand.length() + 1), u[r.below(u.length())])
      4 =>
        if cand.length() >= 2 {
          let a = r.below(cand.length())
          let b = r.below(cand.length())
          let x = cand[a]
          cand[a] = cand[b]
          cand[b] = x
        }
      _ =>
        if cand.length() > 0 {
          cand[r.below(cand.length())] = u[r.below(u.length())]
        }
    }
    if cand.length() == 0 || !correct(cand, t) {
      continue
    }
    let d = (cand.length() - cur.length()).to_double()
    if d <= 0.0 || r.unit() < @math.exp(-d / temp) {
      cur = cand
      if cand.length() < best_cost {
        best = Some(cand.copy())
        best_cost = cand.length()
      }
    }
  }
  best
}

///|
pub fn fmt_ins(i : Ins) -> String {
  if i.op == "vmov" {
    "vmov\{i.tag} %xmm\{i.s1}, %xmm\{i.dst}"
  } else {
    "\{i.op}\{i.tag} %xmm\{i.s2}, %xmm\{i.s1}, %xmm\{i.dst}"
  }
}

///|
pub(all) struct Result {
  function : String
  harvested : Array[Ins]
  skipped : Int32
  found : Array[Ins]?
  method : String
  note : String
}

///|
fn live_regs(p : Array[Ins]) -> Array[Int32] {
  let s : Array[Int32] = []
  fn add(r : Int32) {
    if !s.contains(r) {
      s.push(r)
    }
  }
  for i in p {
    add(i.dst)
    add(i.s1)
    if i.op != "vmov" {
      add(i.s2)
    }
  }
  s.sort()
  s
}

///|
/// Search for a strictly shorter equivalent of `target`.
/// `live` = registers compared after execution.
pub fn search(
  target : Array[Ins],
  live : Array[Int32],
  seed~ : Int32 = 1,
  iters~ : Int32 = 3000,
) -> (Array[Ins]?, String) {
  if target.length() == 0 {
    return (None, "empty")
  }
  let tag = if target.iter().all(i => i.tag == "ss") { "ss" } else { "ps" }
  let lanes = if tag == "ss" { 1 } else { 8 }
  let t = make_tests(target, 48, lanes, seed, live)
  let regs = live_regs(target)
  for r in live {
    if !regs.contains(r) {
      regs.push(r)
    }
  }
  // register universe: registers the fragment touches (+1 scratch), max 6
  let scratch = (0).until(nreg).find_first(r => !regs.contains(r))
  if scratch is Some(s) && regs.length() < 6 {
    regs.push(s)
  }
  let u = universe(tag, regs)
  match exhaustive(target, t, u, @math.minimum(2, target.length() - 1)) {
    Some(p) => (Some(p), "exhaustive")
    None =>
      match mcmc(target, t, u, iters, seed) {
        Some(p) => (Some(p), "mcmc")
        None => (None, "mcmc")
      }
  }
}

///|
/// Parse one AT&T line `vaddss %xmm2, %xmm1, %xmm0` into an Ins.
pub fn parse_att_xmm(line : String) -> Ins? {
  let s = line.trim(chars=" \t").to_string()
  if s.has_prefix(".") || s.has_suffix(":") || !s.has_prefix("v") {
    return None
  }
  let sp = match (s.find(" "), s.find("\t")) {
    (Some(a), Some(b)) => @math.minimum(a, b)
    (Some(a), None) | (None, Some(a)) => a
    (None, None) => return None
  }
  let opfull = s.view(end_offset=sp).to_string()
  let tag = if opfull.has_suffix("ss") {
    "ss"
  } else if opfull.has_suffix("ps") {
    "ps"
  } else {
    return None
  }
  let stem = opfull.view(end_offset=opfull.length() - 2).to_string()
  if !ops.contains(stem) {
    return None
  }
  let mut rest = s.view(start_offset=sp).to_string()
  match rest.find("#") {
    Some(k) => rest = rest.view(end_offset=k).to_string()
    None => ()
  }
  // every operand must be a register (no memory operands)
  let regs = []
  for part in rest.split(",") {
    let p = part.trim(chars=" \t").to_string()
    if p.length() < 5 || !(p.has_prefix("%xmm") || p.has_prefix("%ymm")) {
      return None
    }
    let mut n = 0
    for ch in p.view(start_offset=4) {
      if ch < '0' || ch > '9' {
        return None
      }
      n = n * 10 + (ch.to_int() - '0'.to_int())
    }
    regs.push(n)
  }
  if stem == "vmov" && regs.length() == 2 {
    return Some({ op: "vmov", dst: regs[1], s1: regs[0], s2: 0, tag, })
  }
  if regs.length() == 3 {
    return Some({ op: stem, dst: regs[2], s1: regs[1], s2: regs[0], tag, })
  }
  if regs.length() == 2 {
    return Some({ op: stem, dst: regs[1], s1: regs[1], s2: regs[0], tag, })
  }
  None
}

///|
/// Split an assembly file into (function, body lines) for each global function.
pub fn functions_of_asm(asm : String) -> Array[(String, Array[String])] {
  let out = []
  let mut cur : String? = None
  let mut body : Array[String] = []
  for l in asm.split("\n") {
    let line = l.to_string()
    let t = line.trim(chars=" \t").to_string()
    if line.length() > 0 &&
      !line.has_prefix(" ") &&
      !line.has_prefix("\t") &&
      !line.has_prefix(".") &&
      line.contains(":") &&
      !line.has_prefix("#") {
      let name = line.view(end_offset=line.find(":").unwrap()).to_string()
      if cur is Some(c) && body.length() > 0 {
        out.push((c, body))
      }
      cur = Some(name)
      body = []
      continue
    }
    if line.has_prefix(".Lfunc_end") {
      if cur is Some(c) && body.length() > 0 {
        out.push((c, body))
      }
      cur = None
      body = []
      continue
    }
    if line.has_prefix(".L") {
      continue
    }
    if cur is Some(c) {
      if t.has_prefix(".size") || t.has_prefix(".Lfunc_end") {
        if body.length() > 0 {
          out.push((c, body))
        }
        cur = None
        body = []
      } else if !t.has_prefix(".") && t.length() > 0 && !t.has_prefix("#") {
        body.push(t)
      }
    }
  }
  if cur is Some(c) && body.length() > 0 {
    out.push((c, body))
  }
  if cur is Some(c) && body.length() > 0 {
    out.push((c, body))
  }
  out
}

///|
/// Harvest the straight-line XMM fragment of one function and search it.
pub fn harvest_and_search(
  name : String,
  body : Array[String],
  seed~ : Int32 = 1,
  ret_regs~ : Array[Int32] = [0, 1],
) -> Result {
  let parsed = []
  let mut skipped = 0
  for l in body {
    match parse_att_xmm(l) {
      Some(i) => parsed.push(i)
      None => skipped += 1
    }
  }
  if parsed.length() < 2 {
    return {
      function: name,
      harvested: parsed,
      skipped,
      found: None,
      method: "-",
      note: "fewer than 2 XMM ops",
    }
  }
  // Whole leaf function whose only non-XMM instruction is `ret`: under the
  // SysV ABI every XMM register is caller-saved, so only the return
  // registers (xmm0, xmm1) are live-out. Otherwise every mentioned register
  // is live (a harvested fragment is not closed).
  let only_ret = body
    .iter()
    .all(l => parse_att_xmm(l) is Some(_) || l.has_prefix("ret"))
  let live = if only_ret { ret_regs } else { live_regs(parsed) }
  let (found, method) = search(parsed, live, seed~)
  {
    function: name,
    harvested: parsed,
    skipped,
    found,
    method,
    note: if only_ret {
      "leaf function: live-out = SysV XMM return registers only"
    } else if skipped > 0 {
      "\{skipped} non-XMM instructions; search restricted to the XMM fragment"
    } else {
      ""
    },
  }
}
