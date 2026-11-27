// Opt-in extensions of restricted mode. Each is a profile rule
// (`[rules] no-recursion = "error"`, levels off/warn/error) checked on the
// restricted functions of a translation unit only:
//
//   rule                  | what it buys
//   ----------------------+---------------------------------------------------
//   no-recursion          | acyclic call graph: static stack bound, every
//                         | callee inlinable, `norecurse` facts
//   no-function-pointers  | closed call graph (no indirect calls, no address
//                         | of a function taken): exact call graph for the
//                         | other rules, whole-program devirtualisation
//   no-volatile-setjmp    | no volatile accesses, no setjmp/longjmp: every
//                         | load/store may be reordered, merged or removed;
//                         | no abnormal control flow
//   no-varargs            | no variadic definitions: every call has a fixed,
//                         | checkable signature (inlining, specialisation)
//   no-global-writes      | no store to (and no address of) mutable global
//                         | state: the function only reads globals, so calls
//                         | can be CSE'd/hoisted and run in parallel
//
// Calls to functions not defined in the TU (libc, other files) are not
// followed; `no-recursion` is exact only together with `no-function-pointers`
// and whole-program builds.

///|
pub let restricted_ext_rules : Array[String] = [
  "no-recursion", "no-function-pointers", "no-volatile-setjmp", "no-varargs", "no-global-writes",
]

///|
let nonlocal_jump_fns : Array[String] = [
  "setjmp", "_setjmp", "__setjmp", "sigsetjmp", "__sigsetjmp", "longjmp", "_longjmp",
  "siglongjmp", "__builtin_setjmp", "__builtin_longjmp",
]

///|
fn ext_diag(f : Obj, tok : Token, rule : String, msg : String) -> Diag {
  { tok, rule: "restricted/" + rule, msg: msg + " in restricted function '\{f.name}'" }
}

///|
fn direct_callee(n : Node) -> Obj? {
  if n.kind == NFuncall && n.l().kind == NVar {
    match n.l().obj {
      Some(o) => if o.is_function { Some(o) } else { None }
      None => None
    }
  } else {
    None
  }
}

///|
/// Walk like `walk`, but tell the visitor whether a node is the callee
/// expression of a call.
fn walk_callee(n : Node?, callee : Bool, f : (Node, Bool) -> Unit) -> Unit {
  match n {
    None => ()
    Some(x) => {
      f(x, callee)
      walk_callee(x.lhs, x.kind == NFuncall, f)
      walk_callee(x.rhs, false, f)
      walk_callee(x.cond, false, f)
      walk_callee(x.then_, false, f)
      walk_callee(x.els, false, f)
      walk_callee(x.init, false, f)
      walk_callee(x.inc, false, f)
      for b in x.body {
        walk_callee(Some(b), false, f)
      }
      for a in x.args {
        walk_callee(Some(a), false, f)
      }
      for o in x.asm_outputs {
        walk_callee(Some(o.expr), false, f)
      }
      for o in x.asm_inputs {
        walk_callee(Some(o.expr), false, f)
      }
    }
  }
}

///|
fn is_mutable_global(o : Obj) -> Bool {
  if o.is_local || o.is_function {
    return false
  }
  let mut t = o.ty
  while t.kind == TArray {
    match t.base {
      Some(b) => t = b
      None => break
    }
  }
  !t.is_const
}

///|
/// Violations of one extension rule (see the table above).
pub fn lint_restricted_ext(globals : Array[Obj], rule : String) -> Array[Diag] {
  let out : Array[Diag] = []
  let defined : Map[String, Obj] = {}
  for g in globals {
    if g.is_function && g.body is Some(_) {
      defined[g.name] = g
    }
  }
  match rule {
    "no-recursion" => {
      // direct-call graph over functions defined in this TU
      let edges : Map[String, Array[(String, Token)]] = {}
      for name, g in defined {
        let es = []
        walk(g.body, n => match direct_callee(n) {
          Some(c) => if defined.contains(c.name) { es.push((c.name, n.tok)) }
          None => ()
        })
        edges[name] = es
      }
      for name, g in defined {
        if !g.is_restricted {
          continue
        }
        // is `name` reachable from one of its own callees?
        let seen : Map[String, Bool] = {}
        let stack : Array[String] = []
        let mut first : Token? = None
        for e in edges.get(name).unwrap_or([]) {
          if e.0 == name {
            first = Some(e.1)
          }
          stack.push(e.0)
        }
        let mut cyc = first is Some(_)
        while !cyc && stack.length() > 0 {
          let cur = stack.unsafe_pop()
          if seen.contains(cur) {
            continue
          }
          seen[cur] = true
          for e in edges.get(cur).unwrap_or([]) {
            if e.0 == name {
              cyc = true
            } else if !seen.contains(e.0) {
              stack.push(e.0)
            }
          }
        }
        if cyc {
          out.push(
            ext_diag(
              g,
              first.unwrap_or(g.tok),
              rule,
              "'\{name}' is recursive (directly or through other functions); restricted code needs an acyclic call graph for a static stack bound",
            ),
          )
        }
      }
    }
    _ =>
      for g in globals {
        if !(g.is_function && g.is_restricted && g.body is Some(_)) {
          continue
        }
        if rule == "no-varargs" && g.ty.is_variadic {
          out.push(ext_diag(g, g.tok, rule, "variadic function definition"))
        }
        walk_callee(g.body, false, (n, is_callee) => match rule {
          "no-function-pointers" =>
            if n.kind == NFuncall && direct_callee(n) is None {
              out.push(ext_diag(g, n.tok, rule, "indirect call through a function pointer"))
            } else if n.kind == NVar && !is_callee {
              match n.obj {
                Some(o) =>
                  if o.is_function {
                    out.push(
                      ext_diag(g, n.tok, rule, "address of function '\{o.name}' taken"),
                    )
                  }
                None => ()
              }
            }
          "no-volatile-setjmp" =>
            match direct_callee(n) {
              Some(c) =>
                if nonlocal_jump_fns.contains(c.name) {
                  out.push(ext_diag(g, n.tok, rule, "call to '\{c.name}'"))
                }
              None =>
                if (n.kind == NVar || n.kind == NDeref || n.kind == NMember) &&
                  n.ty is Some(t) &&
                  t.is_volatile {
                  out.push(ext_diag(g, n.tok, rule, "volatile access"))
                }
            }
          "no-global-writes" =>
            match n.kind {
              NAssign =>
                match addr_root(n.l()) {
                  Some(o) =>
                    if is_mutable_global(o) {
                      out.push(
                        ext_diag(g, n.tok, rule, "write to global '\{o.name}'"),
                      )
                    }
                  None => ()
                }
              NAddr =>
                match addr_root(n.l()) {
                  Some(o) =>
                    if is_mutable_global(o) {
                      out.push(
                        ext_diag(
                          g,
                          n.tok,
                          rule,
                          "address of mutable global '\{o.name}' taken (it could be written through the pointer)",
                        ),
                      )
                    }
                  None => ()
                }
              _ => ()
            }
          _ => ()
        })
      }
  }
  out
}
