// Type assignment for expression nodes (chibicc type.c).

///|
fn get_common_type(t1 : CType, t2 : CType) -> CType {
  if t1.base is Some(_) &&
    (t1.kind == TPtr || t1.kind == TArray || t1.kind == TVLA) {
    return pointer_to(t1.elem())
  }
  if t1.kind == TFunc {
    return pointer_to(t1)
  }
  if t2.kind == TFunc {
    return pointer_to(t2)
  }
  if t1.kind == TLDouble || t2.kind == TLDouble {
    return ty_ldouble()
  }
  if t1.kind == TDouble || t2.kind == TDouble {
    return ty_double()
  }
  if t1.kind == TFloat || t2.kind == TFloat {
    return ty_float()
  }
  let a = if t1.size < 4 { ty_int() } else { t1 }
  let b = if t2.size < 4 { ty_int() } else { t2 }
  if a.size != b.size {
    return if a.size < b.size { b } else { a }
  }
  if b.is_unsigned {
    return b
  }
  a
}

///|
fn new_cast(expr : Node, ty : CType) -> Node {
  add_type(expr)
  let n = new_node(NCast, expr.tok)
  n.lhs = Some(expr)
  n.ty = Some(ty.copy_shallow())
  n
}

///|
fn CType::copy_shallow(self : CType) -> CType {
  self
}

///|
fn usual_arith_conv(node : Node) -> Unit {
  let ty = get_common_type(node.l().t(), node.r().t())
  node.lhs = Some(new_cast(node.l(), ty))
  node.rhs = Some(new_cast(node.r(), ty))
}

///|
pub fn add_type(node : Node) -> Unit {
  if node.ty is Some(_) {
    return
  }
  match node.lhs {
    Some(n) => add_type(n)
    None => ()
  }
  match node.rhs {
    Some(n) => add_type(n)
    None => ()
  }
  match node.cond {
    Some(n) => add_type(n)
    None => ()
  }
  match node.then_ {
    Some(n) => add_type(n)
    None => ()
  }
  match node.els {
    Some(n) => add_type(n)
    None => ()
  }
  match node.init {
    Some(n) => add_type(n)
    None => ()
  }
  match node.inc {
    Some(n) => add_type(n)
    None => ()
  }
  for b in node.body {
    add_type(b)
  }
  for a in node.args {
    add_type(a)
  }
  match node.kind {
    NNum => node.ty = Some(ty_int())
    NAdd | NSub | NMul | NDiv | NMod | NBitAnd | NBitOr | NBitXor => {
      let lt = node.l().t()
      if (node.kind == NAdd || node.kind == NSub) &&
        (
          lt.kind == TPtr ||
          lt.kind == TArray ||
          lt.kind == TVLA ||
          lt.kind == TFunc
        ) &&
        node.r().t().is_integer() {
        // pointer +/- byte offset (already scaled): keep operands as they are
        node.ty = Some(
          if lt.kind == TArray || lt.kind == TVLA {
            pointer_to(lt.elem())
          } else {
            lt
          },
        )
        return
      }
      usual_arith_conv(node)
      node.ty = node.l().ty
    }
    NNeg => {
      let ty = get_common_type(ty_int(), node.l().t())
      node.lhs = Some(new_cast(node.l(), ty))
      node.ty = Some(ty)
    }
    NAssign => {
      let lt = node.l().t()
      if lt.kind == TArray {
        error_tok(node.l().tok, "not an lvalue")
      }
      if lt.kind != TStruct && lt.kind != TUnion {
        node.rhs = Some(new_cast(node.r(), lt))
      }
      node.ty = Some(lt)
    }
    NEq | NNe | NLt | NLe => {
      usual_arith_conv(node)
      node.ty = Some(ty_int())
    }
    NFuncall => if node.ty is None { node.ty = Some(ty_long()) }
    NNot | NLogOr | NLogAnd => node.ty = Some(ty_int())
    NBitNot | NShl | NShr => {
      // integer promotion of lhs
      let lt = node.l().t()
      if lt.size < 4 && lt.is_integer() {
        node.lhs = Some(new_cast(node.l(), ty_int()))
      }
      node.ty = node.l().ty
    }
    NVar | NVlaPtr => node.ty = Some(node.obj.unwrap().ty)
    NCond => {
      let t1 = node.then_.unwrap().t()
      let t2 = node.els.unwrap().t()
      if t1.kind == TVoid || t2.kind == TVoid {
        node.ty = Some(ty_void())
      } else if t1.kind == TStruct || t1.kind == TUnion {
        node.ty = Some(t1)
      } else if t1.kind == TPtr && t2.is_integer() {
        node.ty = Some(t1)
        node.els = Some(new_cast(node.els.unwrap(), t1))
      } else if t2.kind == TPtr && t1.is_integer() {
        node.ty = Some(t2)
        node.then_ = Some(new_cast(node.then_.unwrap(), t2))
      } else if t1.kind == TPtr && t2.kind == TPtr {
        node.ty = Some(if t1.elem().kind == TVoid { t2 } else { t1 })
      } else {
        let ty = get_common_type(t1, t2)
        node.then_ = Some(new_cast(node.then_.unwrap(), ty))
        node.els = Some(new_cast(node.els.unwrap(), ty))
        node.ty = Some(ty)
      }
    }
    NComma => node.ty = node.r().ty
    NMember => node.ty = Some(node.member.unwrap().ty)
    NAddr => {
      let t = node.l().t()
      if t.kind == TArray {
        node.ty = Some(pointer_to(t.elem()))
      } else {
        node.ty = Some(pointer_to(t))
      }
    }
    NDeref => {
      let t = node.l().t()
      match t.base {
        Some(b) =>
          if t.kind == TPtr || t.kind == TArray || t.kind == TVLA {
            if b.kind == TVoid {
              // GNU: deref of void* yields void
              node.ty = Some(b)
            } else {
              node.ty = Some(b)
            }
          } else {
            error_tok(node.tok, "invalid pointer dereference")
          }
        None =>
          if t.kind == TFunc {
            node.ty = Some(t)
          } else {
            error_tok(node.tok, "invalid pointer dereference")
          }
      }
    }
    NStmtExpr =>
      if node.body.length() > 0 {
        let last = node.body[node.body.length() - 1]
        if last.kind == NExprStmt {
          node.ty = last.l().ty
          return
        }
        node.ty = Some(ty_void())
      } else {
        node.ty = Some(ty_void())
      }
    NLabelVal => node.ty = Some(pointer_to(ty_void()))
    NBuiltin => if node.ty is None { node.ty = Some(ty_int()) }
    _ => ()
  }
}
