// Profile-driven checks ("the frontend is the linter") and the SoA rewrite
// support used by irgen.

///|
pub struct Diag {
  tok : Token
  rule : String
  msg : String
}

///|
pub fn Diag::render(self : Diag, level : String) -> String {
  "\{self.tok.loc()}: \{level}: [\{self.rule}] \{self.msg}"
}

///|
fn walk(n : Node?, f : (Node) -> Unit) -> Unit {
  match n {
    None => ()
    Some(x) => {
      f(x)
      walk(x.lhs, f)
      walk(x.rhs, f)
      walk(x.cond, f)
      walk(x.then_, f)
      walk(x.els, f)
      walk(x.init, f)
      walk(x.inc, f)
      for b in x.body {
        walk(Some(b), f)
      }
      for a in x.args {
        walk(Some(a), f)
      }
      for o in x.asm_outputs {
        walk(Some(o.expr), f)
      }
      for o in x.asm_inputs {
        walk(Some(o.expr), f)
      }
    }
  }
}

///|
let alloc_fns : Array[String] = [
  "malloc", "calloc", "realloc", "free", "strdup", "strndup", "posix_memalign", "aligned_alloc",
  "valloc", "memalign", "pvalloc", "reallocarray",
]

///|
/// arena-only: every call to a libc heap allocator is a violation.
pub fn lint_no_malloc(globals : Array[Obj]) -> Array[Diag] {
  let out = []
  for g in globals {
    if g.is_function && g.body is Some(_) {
      walk(g.body, n => {
        if n.kind == NFuncall {
          match n.l().obj {
            Some(o) =>
              if n.l().kind == NVar && alloc_fns.contains(o.name) {
                out.push({
                  tok: n.tok,
                  rule: "arena-only",
                  msg: "call to '\{o.name}' (profile forbids dynamic allocation; use an arena)",
                })
              }
            None => ()
          }
        }
      })
    }
  }
  out
}

///|
fn base_var(n : Node) -> Obj? {
  match n.kind {
    NVar => n.obj
    NMember | NCast => base_var(n.l())
    NComma => base_var(n.r())
    NAdd | NSub =>
      if n.l().t().is_ptr_like() {
        base_var_ptr(n.l())
      } else {
        None
      }
    NDeref => None
    _ => None
  }
}

///|
fn base_var_ptr(n : Node) -> Obj? {
  match n.kind {
    NVar => if n.obj.unwrap().ty.kind == TArray { n.obj } else { None }
    _ => None
  }
}

///|
/// Globals (non-const, defined here) that this translation unit never
/// writes and never takes the address of.
pub fn never_written_globals(globals : Array[Obj]) -> Array[Obj] {
  let written : Map[String, Bool] = {}
  let mark = fn(n : Node) {
    match base_var(n) {
      Some(o) => if !o.is_local { written[o.llname] = true }
      None => ()
    }
  }
  for g in globals {
    if g.is_function && g.body is Some(_) {
      walk(g.body, n => {
        match n.kind {
          NAssign => mark(n.l())
          NAddr => mark(n.l())
          NVar =>
            // arrays decay to pointers: any use other than a direct load may write
            match n.obj {
              Some(o) => if !o.is_local && o.ty.kind == TArray { () }
              None => ()
            }
          _ => ()
        }
      })
      for o in g.locals {
        ignore(o)
      }
    }
    // relocations in initialisers take addresses
    for r in g.rels {
      written[r.label] = true
    }
  }
  // array-typed globals: any appearance outside a plain subscript read counts
  // as escaping; handle conservatively via a second walk.
  for g in globals {
    if g.is_function && g.body is Some(_) {
      walk(g.body, n => {
        if n.kind == NAssign || n.kind == NFuncall {
          let check = fn(e : Node) {
            walk(Some(e), m => {
              if m.kind == NVar {
                match m.obj {
                  Some(o) =>
                    if !o.is_local && o.ty.kind == TArray && n.kind == NFuncall {
                      written[o.llname] = true
                    }
                  None => ()
                }
              }
            })
          }
          if n.kind == NFuncall {
            for a in n.args {
              check(a)
            }
            // p = arr (decay into a pointer variable)
          } else if n.r().t().kind == TPtr {
            check(n.r())
          }
        }
      })
    }
  }
  let out = []
  for g in globals {
    if !g.is_function &&
      g.is_definition &&
      !g.is_extern &&
      !g.ty.is_const &&
      !g.llname.has_prefix("__lc.anon.") &&
      !written.contains(g.llname) &&
      !g.is_tls {
      out.push(g)
    }
  }
  out
}

///|
pub fn lint_const_globals(globals : Array[Obj]) -> Array[Diag] {
  never_written_globals(globals).map(g => {
    tok: g.tok,
    rule: "const-globals",
    msg: "global '\{g.name}' is never written; treated as constant",
  })
}

///|
/// no-pointer-aliasing: the same pointer object passed to two pointer
/// parameters of one call is an obvious violation.
pub fn lint_no_alias(globals : Array[Obj]) -> Array[Diag] {
  let out = []
  for g in globals {
    if g.is_function && g.body is Some(_) {
      walk(g.body, n => {
        if n.kind == NFuncall {
          let seen : Map[String, Bool] = {}
          for a in n.args {
            if a.t().kind == TPtr {
              let mut e = a
              while e.kind == NCast {
                e = e.l()
              }
              match (e.kind, e.obj) {
                (NVar, Some(o)) => {
                  if seen.contains(o.llname) {
                    out.push({
                      tok: a.tok,
                      rule: "no-pointer-aliasing",
                      msg: "'\{o.name}' passed to two pointer parameters (profile assumes they never alias)",
                    })
                  }
                  seen[o.llname] = true
                }
                _ => ()
              }
            }
          }
        }
      })
    }
  }
  out
}

// ---------------------------------------------------------------------------
// Forced AoS -> SoA for pointer parameters to opted-in structs.
// `void f(struct S *p, ...)` becomes `void f(T0 *p_f0, T1 *p_f1, ...)` with
// each field pointer noalias; `p[i].f` / `p->f` become `p_f[i]` / `p_f[0]`.

///|
pub fn soa_param(o : Obj, soa : Array[String]) -> Bool {
  let t = o.ty
  if t.kind != TPtr {
    return false
  }
  let s = t.elem()
  if s.kind != TStruct || !soa.contains(s.tag) {
    return false
  }
  for m in s.members {
    if m.is_bitfield || m.ty.is_aggregate() {
      return false
    }
  }
  true
}

///|
/// Match `p[i].f` / `p->f` where p is an SoA parameter: returns
/// (param, member, index expr or None for index 0).
fn soa_match(n : Node, params : Map[String, Obj]) -> (Obj, Member, Node?)? {
  if n.kind != NMember {
    return None
  }
  let d = n.l()
  if d.kind != NDeref {
    return None
  }
  let p = strip_ptr_casts(d.l())
  match p.kind {
    NVar =>
      match p.obj {
        Some(o) =>
          if params.contains(o.llname) {
            return Some((o, n.member.unwrap(), None))
          }
        None => ()
      }
    NAdd => {
      let l = strip_ptr_casts(p.l())
      let r = p.r()
      if l.kind == NVar && r.kind == NMul {
        match l.obj {
          Some(o) =>
            if params.contains(o.llname) {
              return Some((o, n.member.unwrap(), Some(r.l())))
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
/// Returns the SoA params of `f` and the violations that prevent the rewrite.
pub fn soa_check(f : Obj, soa : Array[String]) -> (Array[Obj], Array[Diag]) {
  let params : Map[String, Obj] = {}
  let ps = []
  for p in f.params {
    if soa_param(p, soa) {
      params[p.llname] = p
      ps.push(p)
    }
  }
  let diags = []
  if ps.length() == 0 {
    return (ps, diags)
  }
  // count matched uses vs all uses of each param
  let ok_nodes : Map[String, Int32] = {}
  let all_uses : Map[String, Int32] = {}
  walk(f.body, n => {
    match soa_match(n, params) {
      Some((o, _, _)) =>
        ok_nodes[o.llname] = ok_nodes.get(o.llname).unwrap_or(0) + 1
      None => ()
    }
    if n.kind == NVar {
      match n.obj {
        Some(o) =>
          if params.contains(o.llname) {
            all_uses[o.llname] = all_uses.get(o.llname).unwrap_or(0) + 1
          }
        None => ()
      }
    }
  })
  for p in ps {
    let ok = ok_nodes.get(p.llname).unwrap_or(0)
    let all = all_uses.get(p.llname).unwrap_or(0)
    if ok != all {
      diags.push({
        tok: p.tok,
        rule: "soa",
        msg: "parameter '\{p.name}' (struct \{p.ty.elem().tag} *) is used other than as p[i].field / p->field; cannot convert to SoA",
      })
    }
  }
  (ps, diags)
}

///|
/// Calls (in this TU) to functions whose definition takes an SoA param.
pub fn soa_call_violations(
  globals : Array[Obj],
  soa : Array[String],
) -> Array[Diag] {
  let out = []
  for g in globals {
    if g.is_function && g.body is Some(_) {
      walk(g.body, n => {
        if n.kind == NFuncall && n.l().kind == NVar {
          match n.l().obj {
            Some(o) =>
              for p in o.ty.params {
                if p.kind == TPtr &&
                  p.elem().kind == TStruct &&
                  soa.contains(p.elem().tag) {
                  out.push({
                    tok: n.tok,
                    rule: "soa",
                    msg: "call to '\{o.name}' passes struct \{p.elem().tag} * but the profile converts it to SoA field pointers",
                  })
                  break
                }
              }
            None => ()
          }
        }
      })
    }
  }
  out
}

///|
/// add_type wraps pointer operands in no-op casts to the same pointer type.
fn strip_ptr_casts(n : Node) -> Node {
  let mut e = n
  while e.kind == NCast &&
        e.t().kind == TPtr &&
        e.l().t().kind == TPtr &&
        e.t().elem().kind == e.l().t().elem().kind &&
        e.t().elem().size == e.l().t().elem().size {
    e = e.l()
  }
  e
}
