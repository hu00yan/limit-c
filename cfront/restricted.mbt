// Restricted C ("Limit-C restricted mode").
//
// A function is restricted when it is defined inside a
//   #pragma limitc restricted ... #pragma limitc unrestricted
// region, in a file listed in the profile's [restricted].files, or named in
// [restricted].functions. Restricted code gives up some C freedoms, the
// frontend checks that (violations are errors), and codegen exploits it:
//
//   rule (all errors)       | what the compiler gets from it
//   ------------------------+------------------------------------------------
//   no dynamic memory       | (malloc/free/alloca/VLA banned) static footprint
//   no pointer aliasing     | pointer params are `noalias` (declared contract)
//   no type punning         | strict TBAA even under -fno-strict-aliasing
//   no layout tricks        | static arrays of structs used only from restricted
//                           | code via a[i].f(.g)* are stored as SoA (one array
//                           | per scalar leaf, nested structs flattened)
//   no inline asm           | (keeps every access analysable)
//
// ABI: restricted functions keep the C ABI (same signature, same struct
// layout), so they link with ordinary C and C++. The SoA layout is only used
// for internal (static) data; parameter SoA changes the ABI and needs the
// explicit profile opt-in [soa] abi = "params".

///|
fn rdiag(f : Obj, tok : Token, rule : String, msg : String) -> Diag {
  {
    tok,
    rule: "restricted/" + rule,
    msg: msg + " in restricted function '\{f.name}' (\{f.restricted_from})",
  }
}

///|
/// Root object a pointer expression is derived from (for alias checks).
fn ptr_root(n : Node) -> Obj? {
  match n.kind {
    NVar => n.obj
    NCast => ptr_root(n.l())
    NAdd | NSub => if n.l().t().is_ptr_like() { ptr_root(n.l()) } else { None }
    NAddr => addr_root(n.l())
    NComma => ptr_root(n.r())
    _ => None
  }
}

///|
fn addr_root(n : Node) -> Obj? {
  match n.kind {
    NVar => n.obj
    NMember => addr_root(n.l())
    NDeref => ptr_root(n.l())
    NCast => addr_root(n.l())
    _ => None
  }
}

///|
fn is_charlike(t : CType) -> Bool {
  t.kind == TVoid || (t.kind == TChar && t.size == 1) || t.kind == TBool
}

///|
fn same_object_type(a : CType, b : CType) -> Bool {
  if a.kind != b.kind || a.size != b.size {
    // int vs enum of the same size is fine
    return (a.kind == TEnum || a.kind == TInt) &&
      (b.kind == TEnum || b.kind == TInt) &&
      a.size == b.size
  }
  match a.kind {
    TStruct | TUnion => a.tag == b.tag
    TPtr | TArray => true
    _ => true
  }
}

///|
let restricted_alloc_fns : Array[String] = [
  "malloc", "calloc", "realloc", "free", "strdup", "strndup", "posix_memalign", "aligned_alloc",
  "valloc", "memalign", "pvalloc", "reallocarray", "alloca", "mmap", "munmap", "sbrk",
  "brk",
]

///|
/// All restricted-mode violations in this translation unit.
pub fn lint_restricted(globals : Array[Obj]) -> Array[Diag] {
  let out : Array[Diag] = []
  let restricted : Map[String, Obj] = {}
  for g in globals {
    if g.is_function && g.is_restricted && g.body is Some(_) {
      restricted[g.name] = g
    }
  }
  for g in globals {
    if !(g.is_function && g.body is Some(_)) {
      continue
    }
    // aliasing: any call (from anywhere in this TU) into a restricted function
    walk(g.body, n => {
      if n.kind == NFuncall && n.l().kind == NVar {
        match n.l().obj {
          Some(callee) =>
            if restricted.contains(callee.name) {
              let seen : Map[String, Bool] = {}
              for a in n.args {
                if a.t().kind == TPtr {
                  match ptr_root(a) {
                    Some(o) => {
                      if seen.contains(o.llname) {
                        out.push({
                          tok: a.tok,
                          rule: "restricted/no-alias",
                          msg: "'\{o.name}' reaches two pointer parameters of restricted function '\{callee.name}' (its parameters are declared non-aliasing; \{callee.restricted_from})",
                        })
                      }
                      seen[o.llname] = true
                    }
                    None => ()
                  }
                }
              }
            }
          None => ()
        }
      }
    })
    if !g.is_restricted {
      continue
    }
    for l in g.locals {
      if l.ty.kind == TVLA {
        out.push(
          rdiag(
            g,
            l.tok,
            "no-dynamic-memory",
            "variable-length array '\{l.name}'",
          ),
        )
      }
    }
    walk(g.body, n => {
      match n.kind {
        NFuncall =>
          if n.l().kind == NVar {
            match n.l().obj {
              Some(o) =>
                if restricted_alloc_fns.contains(o.name) {
                  out.push(
                    rdiag(g, n.tok, "no-dynamic-memory", "call to '\{o.name}'"),
                  )
                }
              None => ()
            }
          }
        NBuiltin =>
          if n.builtin == "alloca" {
            out.push(
              rdiag(g, n.tok, "no-dynamic-memory", "call to '__builtin_alloca'"),
            )
          }
        NAsm => out.push(rdiag(g, n.tok, "no-inline-asm", "inline assembly"))
        NMember =>
          if n.l().t().kind == TUnion {
            out.push(
              rdiag(
                g,
                n.tok,
                "no-type-punning",
                "access to union member '\{n.member.unwrap().name}'",
              ),
            )
          }
        NCast => {
          let to = n.t()
          let from = n.l().t()
          if to.kind == TPtr && from.kind == TPtr {
            let a = to.elem()
            let b = from.elem()
            if !is_charlike(a) &&
              !is_charlike(b) &&
              a.kind != TFunc &&
              b.kind != TFunc &&
              !same_object_type(a, b) {
              out.push(
                rdiag(
                  g,
                  n.tok,
                  "no-type-punning",
                  "pointer cast from '\{type_name(from)}' to '\{type_name(to)}'",
                ),
              )
            }
          } else if to.kind == TPtr &&
            from.is_integer() &&
            !(n.l().kind == NNum && n.l().ival == 0L) {
            out.push(
              rdiag(g, n.tok, "no-layout-tricks", "integer-to-pointer cast"),
            )
          }
        }
        _ => ()
      }
    })
  }
  out
}

///|
fn type_name(t : CType) -> String {
  match t.kind {
    TVoid => "void"
    TBool => "_Bool"
    TChar => "char"
    TShort => "short"
    TInt => "int"
    TLong => "long"
    TInt128 => "__int128"
    TFloat => "float"
    TDouble => "double"
    TLDouble => "long double"
    TEnum => "enum " + t.tag
    TPtr => type_name(t.elem()) + " *"
    TFunc => "function"
    TArray | TVLA => type_name(t.elem()) + "[]"
    TStruct => "struct " + t.tag
    TUnion => "union " + t.tag
  }
}

// ---------------------------------------------------------------------------
// SoA for internal (static) arrays of structs.

///|
pub struct GSoa {
  obj : Obj
  n : Int32 // elements
  stride : Int32 // sizeof(struct)
  leaves : Array[(Int32, CType)] // (byte offset in struct, scalar type)
  // where each leaf lives: leaf offset -> (array suffix, element stride, offset in element)
  place : Map[Int32, (String, Int32, Int32)]
  // arrays to emit: (suffix, element stride, [(src offset, dst offset, size)])
  groups : Array[(String, Int32, Array[(Int32, Int32, Int32)])]
}

///|
fn full_soa(c : GSoa) -> GSoa {
  let place = {}
  let groups = []
  for l in c.leaves {
    let sfx = ".soa." + l.0.to_string()
    place[l.0] = (sfx, l.1.size, 0)
    groups.push((sfx, l.1.size, [(l.0, 0, l.1.size)]))
  }
  { ..c, place, groups, }
}

///|
/// Hot/cold split: hot leaves get their own arrays (SoA), the cold leaves stay
/// together in one packed "cold" array of structs.
fn hot_cold(c : GSoa, weight : Map[Int32, Double]) -> GSoa {
  let mut mx = 0.0
  for l in c.leaves {
    mx = mx.max(weight.get(l.0).unwrap_or(0.0))
  }
  let place = {}
  let groups = []
  let cold = []
  let mut coff = 0
  let mut calign = 1
  for l in c.leaves {
    let w = weight.get(l.0).unwrap_or(0.0)
    if mx > 0.0 && w >= mx * 0.1 {
      let sfx = ".soa." + l.0.to_string()
      place[l.0] = (sfx, l.1.size, 0)
      groups.push((sfx, l.1.size, [(l.0, 0, l.1.size)]))
    } else {
      let a = l.1.align.max(1)
      coff = (coff + a - 1) / a * a
      cold.push((l.0, coff, l.1.size))
      coff += l.1.size
      calign = calign.max(a)
    }
  }
  if cold.length() > 0 {
    let cstride = (coff + calign - 1) / calign * calign
    for x in cold {
      place[x.0] = (".cold", cstride, x.1)
    }
    groups.push((".cold", cstride, cold))
  }
  { ..c, place, groups, }
}

///|
/// Static profile of leaf accesses: each access weighs 8^loop-depth.
fn leaf_weights(
  globals : Array[Obj],
  c : GSoa,
  cands : Map[String, GSoa],
) -> Map[Int32, Double] {
  let w : Map[Int32, Double] = {}
  fn go(n : Node?, depth : Int32) -> Unit {
    match n {
      None => ()
      Some(x) => {
        match gsoa_match(x, cands) {
          Some((g, off, _)) =>
            if g.obj.llname == c.obj.llname {
              w[off] = w.get(off).unwrap_or(0.0) +
                8.0.pow(depth.min(4).to_double())
            }
          None => ()
        }
        let d2 = if x.kind == NFor || x.kind == NDo { depth + 1 } else { depth }
        go(x.lhs, depth)
        go(x.rhs, depth)
        go(x.cond, d2)
        go(x.then_, d2)
        go(x.els, depth)
        go(x.init, depth)
        go(x.inc, d2)
        for b in x.body {
          go(Some(b), d2)
        }
        for a in x.args {
          go(Some(a), depth)
        }
      }
    }
  }
  for g in globals {
    if g.is_function && g.body is Some(_) {
      go(g.body, 0)
    }
  }
  w
}

///|
fn soa_leaves(
  t : CType,
  base : Int32,
  out : Array[(Int32, CType)],
  arrays~ : Bool = false,
) -> Bool {
  if t.is_packed || t.is_flexible {
    return false
  }
  for m in t.members {
    if m.is_bitfield {
      return false
    }
    if m.ty.kind == TStruct {
      if !soa_leaves(m.ty, base + m.offset, out, arrays~) {
        return false
      }
    } else if arrays && m.ty.kind == TArray && m.ty.size > 0 {
      // opaque blob leaf (field-split mode only; moved as a whole)
      out.push((base + m.offset, m.ty))
    } else if m.ty.is_aggregate() ||
      m.ty.kind == TUnion ||
      m.ty.kind == TLDouble {
      return false
    } else {
      out.push((base + m.offset, m.ty))
    }
  }
  out.length() > 0
}

///|
/// `a[i].f.g` / `a->f` on a candidate array => (array obj, leaf offset, index).
fn gsoa_match(n : Node, cands : Map[String, GSoa]) -> (GSoa, Int32, Node?)? {
  if n.kind != NMember || n.member.unwrap().is_bitfield {
    return None
  }
  if n.t().is_aggregate() && n.t().kind != TArray {
    return None
  }
  match gsoa_match_raw(n, cands) {
    Some((c, off, ix)) as r =>
      if c.leaves.iter().any(l => l.0 == off && l.1.kind == n.t().kind) {
        let _ = ix
        r
      } else {
        None
      }
    None => None
  }
}

///|
fn gsoa_match_raw(n : Node, cands : Map[String, GSoa]) -> (GSoa, Int32, Node?)? {
  let mut off = n.member.unwrap().offset
  let mut e = n.l()
  while e.kind == NMember {
    off += e.member.unwrap().offset
    e = e.l()
  }
  if e.kind != NDeref {
    return None
  }
  let p = strip_decay(e.l())
  match p.kind {
    NVar =>
      match p.obj {
        Some(o) =>
          match cands.get(o.llname) {
            Some(c) => return Some((c, off, None))
            None => ()
          }
        None => ()
      }
    NAdd => {
      let l = strip_decay(p.l())
      let r = p.r()
      if l.kind == NVar && r.kind == NMul {
        match l.obj {
          Some(o) =>
            match cands.get(o.llname) {
              Some(c) =>
                if const_of(r.r()) == Some(c.stride.to_int64()) {
                  return Some((c, off, Some(r.l())))
                }
              None => ()
            }
          None => ()
        }
      }
    }
    _ => ()
  }
  None
}

///|
/// Static arrays of structs that are only touched by restricted functions,
/// only through a[i].field(.field)* scalar accesses.
pub fn gsoa_candidates(
  globals : Array[Obj],
  field_split~ : Bool = false,
) -> Map[String, GSoa] {
  let cands : Map[String, GSoa] = {}
  for g in globals {
    if !g.is_function &&
      g.is_definition &&
      g.is_static &&
      !g.is_tls &&
      g.section == "" &&
      g.ty.kind == TArray &&
      g.ty.elem().kind == TStruct &&
      g.rels.length() == 0 &&
      g.ty.array_len > 1 {
      let leaves = []
      if soa_leaves(g.ty.elem(), 0, leaves, arrays=field_split) {
        cands[g.llname] = {
          obj: g,
          n: g.ty.array_len,
          stride: g.ty.elem().size,
          leaves,
          place: {},
          groups: [],
        }
      }
    }
  }
  if cands.length() == 0 {
    return cands
  }
  let matched : Map[String, Int32] = {}
  let uses : Map[String, Int32] = {}
  let bad : Map[String, Bool] = {}
  for g in globals {
    for r in g.rels {
      bad[r.label] = true
    }
    if !(g.is_function && g.body is Some(_)) {
      continue
    }
    walk(g.body, n => {
      match gsoa_match(n, cands) {
        Some((c, _, _)) =>
          matched[c.obj.llname] = matched.get(c.obj.llname).unwrap_or(0) + 1
        None => ()
      }
      if n.kind == NVar {
        match n.obj {
          Some(o) =>
            if cands.contains(o.llname) {
              uses[o.llname] = uses.get(o.llname).unwrap_or(0) + 1
              if !g.is_restricted && !field_split {
                bad[o.llname] = true
              }
            }
          None => ()
        }
      }
    })
  }
  let out : Map[String, GSoa] = {}
  for k, c in cands {
    let u = uses.get(k).unwrap_or(0)
    if @env.get_env_var("LIMITC_DEBUG_SOA") is Some(_) {
      eprint(
        "[gsoa] \{c.obj.name}: uses=\{u} matched=\{matched.get(k).unwrap_or(0)} bad=\{bad.contains(k)}\n",
      )
    }
    if u > 0 && u == matched.get(k).unwrap_or(0) && !bad.contains(k) {
      out[k] = if field_split {
        hot_cold(c, leaf_weights(globals, c, cands))
      } else {
        full_soa(c)
      }
    }
  }
  out
}

///|
/// Strip pointer casts and array-to-pointer decay casts.
fn strip_decay(n : Node) -> Node {
  let mut e = n
  while e.kind == NCast &&
        e.t().kind == TPtr &&
        (e.l().t().kind == TPtr || e.l().t().kind == TArray) {
    e = e.l()
  }
  e
}

///|
fn const_of(n : Node) -> Int64? {
  let mut e = n
  while e.kind == NCast && e.t().is_integer() {
    e = e.l()
  }
  if e.kind == NNum {
    Some(e.ival)
  } else {
    None
  }
}
