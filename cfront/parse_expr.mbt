// Parser: expressions.

///|
fn Parser::expr(self : Parser) -> Node {
  let node = self.assign()
  if self.eq(",") {
    let tok = self.next()
    return new_binary(NComma, node, self.expr(), tok)
  }
  node
}

///|
fn ptr_elem_size_node(ty : CType, tok : Token) -> Node {
  let b = ty.elem()
  if b.kind == TVLA {
    match b.vla_size {
      Some(sv) => return new_var_node(sv, tok)
      None => ()
    }
  }
  let sz = if b.kind == TVoid || b.kind == TFunc || b.size <= 0 {
    1
  } else {
    b.size
  }
  new_long(sz.to_int64(), tok)
}

///|
fn new_add(lhs : Node, rhs : Node, tok : Token) -> Node {
  add_type(lhs)
  add_type(rhs)
  let lt = lhs.t()
  let rt = rhs.t()
  if lt.is_numeric() && rt.is_numeric() {
    return new_binary(NAdd, lhs, rhs, tok)
  }
  if lt.base is Some(_) && rt.base is Some(_) && lt.kind != TFunc {
    error_tok(tok, "invalid operands")
  }
  // canonicalize num + ptr
  if lt.base is None || lt.kind == TFunc {
    if rt.base is Some(_) {
      return new_add(rhs, lhs, tok)
    }
  }
  let r = new_binary(
    NMul,
    new_cast(rhs, ty_long()),
    ptr_elem_size_node(lt, tok),
    tok,
  )
  let n = new_binary(NAdd, lhs, r, tok)
  n
}

///|
fn new_sub(lhs : Node, rhs : Node, tok : Token) -> Node {
  add_type(lhs)
  add_type(rhs)
  let lt = lhs.t()
  let rt = rhs.t()
  if lt.is_numeric() && rt.is_numeric() {
    return new_binary(NSub, lhs, rhs, tok)
  }
  if lt.base is Some(_) && rt.is_integer() {
    let r = new_binary(
      NMul,
      new_cast(rhs, ty_long()),
      ptr_elem_size_node(lt, tok),
      tok,
    )
    add_type(r)
    let n = new_binary(NSub, lhs, r, tok)
    n.ty = Some(lt)
    return n
  }
  if lt.base is Some(_) && rt.base is Some(_) {
    let n = new_binary(NSub, lhs, rhs, tok)
    n.ty = Some(ty_long())
    return new_binary(NDiv, n, ptr_elem_size_node(lt, tok), tok)
  }
  error_tok(tok, "invalid operands")
  lhs
}

///|
fn Parser::new_tmp_var(self : Parser, ty : CType, tok : Token) -> Obj {
  let v = new_obj("", ty, tok)
  v.is_local = true
  self.unique += 1
  v.llname = "tmp.\{self.unique}"
  self.locals.push(v)
  v
}

///|
/// Convert `A op= B` to `tmp = &A, *tmp = *tmp op B`.
fn Parser::to_assign(self : Parser, binary : Node) -> Node {
  add_type(binary.l())
  add_type(binary.r())
  let tok = binary.tok
  let l = binary.l()
  if l.kind == NMember && l.member.unwrap().is_bitfield {
    let tmp = self.new_tmp_var(pointer_to(l.l().t()), tok)
    let e1 = new_binary(
      NAssign,
      new_var_node(tmp, tok),
      new_unary(NAddr, l.l(), tok),
      tok,
    )
    let m1 = new_unary(NMember, new_deref(new_var_node(tmp, tok), tok), tok)
    m1.member = l.member
    let m2 = new_unary(NMember, new_deref(new_var_node(tmp, tok), tok), tok)
    m2.member = l.member
    let op = mk_op(binary.kind, m2, binary.r(), tok)
    let e2 = new_binary(NAssign, m1, op, tok)
    return new_binary(NComma, e1, e2, tok)
  }
  if l.kind == NVar {
    // no need for a temporary pointer
    let op = mk_op(
      binary.kind,
      new_var_node(l.obj.unwrap(), tok),
      binary.r(),
      tok,
    )
    return new_binary(NAssign, new_var_node(l.obj.unwrap(), tok), op, tok)
  }
  let tmp = self.new_tmp_var(pointer_to(l.t()), tok)
  let e1 = new_binary(
    NAssign,
    new_var_node(tmp, tok),
    new_unary(NAddr, l, tok),
    tok,
  )
  let lhs2 = new_deref(new_var_node(tmp, tok), tok)
  let rhs_inner = new_deref(new_var_node(tmp, tok), tok)
  let opn = mk_op(binary.kind, rhs_inner, binary.r(), tok)
  let e2 = new_binary(NAssign, lhs2, opn, tok)
  new_binary(NComma, e1, e2, tok)
}

///|
fn Parser::assign(self : Parser) -> Node {
  let node = self.conditional()
  let tok = self.tok()
  if tok.kind != KPunct {
    return node
  }
  match tok.text {
    "=" => {
      let _ = self.next()
      return new_binary(NAssign, node, self.assign(), tok)
    }
    "+=" => {
      let _ = self.next()
      return self.to_assign(new_add_placeholder(NAdd, node, self.assign(), tok))
    }
    "-=" => {
      let _ = self.next()
      return self.to_assign(new_add_placeholder(NSub, node, self.assign(), tok))
    }
    "*=" | "/=" | "%=" | "&=" | "|=" | "^=" | "<<=" | ">>=" => {
      let _ = self.next()
      let k = match tok.text {
        "*=" => NMul
        "/=" => NDiv
        "%=" => NMod
        "&=" => NBitAnd
        "|=" => NBitOr
        "^=" => NBitXor
        "<<=" => NShl
        _ => NShr
      }
      return self.to_assign(new_binary(k, node, self.assign(), tok))
    }
    _ => node
  }
}

///|
fn new_add_placeholder(kind : NK, l : Node, r : Node, tok : Token) -> Node {
  // for member compound assignment we rebuild with new_add/new_sub later
  new_binary(kind, l, r, tok)
}

///|
fn Parser::conditional(self : Parser) -> Node {
  let c = self.logor()
  if !self.eq("?") {
    return c
  }
  let tok = self.next()
  if self.eq(":") {
    // GNU a ?: b
    let _ = self.next()
    add_type(c)
    let v = self.new_tmp_var(c.t(), tok)
    let lhs = new_binary(NAssign, new_var_node(v, tok), c, tok)
    let rhs = new_node(NCond, tok)
    rhs.cond = Some(new_var_node(v, tok))
    rhs.then_ = Some(new_var_node(v, tok))
    rhs.els = Some(self.conditional())
    return new_binary(NComma, lhs, rhs, tok)
  }
  let node = new_node(NCond, tok)
  node.cond = Some(c)
  node.then_ = Some(self.expr())
  self.skip(":")
  node.els = Some(self.conditional())
  node
}

///|
fn Parser::logor(self : Parser) -> Node {
  let mut node = self.logand()
  while self.eq("||") {
    let tok = self.next()
    node = new_binary(NLogOr, node, self.logand(), tok)
  }
  node
}

///|
fn Parser::logand(self : Parser) -> Node {
  let mut node = self.bitor()
  while self.eq("&&") {
    let tok = self.next()
    node = new_binary(NLogAnd, node, self.bitor(), tok)
  }
  node
}

///|
fn Parser::bitor(self : Parser) -> Node {
  let mut node = self.bitxor()
  while self.eq("|") {
    let tok = self.next()
    node = new_binary(NBitOr, node, self.bitxor(), tok)
  }
  node
}

///|
fn Parser::bitxor(self : Parser) -> Node {
  let mut node = self.bitand()
  while self.eq("^") {
    let tok = self.next()
    node = new_binary(NBitXor, node, self.bitand(), tok)
  }
  node
}

///|
fn Parser::bitand(self : Parser) -> Node {
  let mut node = self.equality()
  while self.eq("&") {
    let tok = self.next()
    node = new_binary(NBitAnd, node, self.equality(), tok)
  }
  node
}

///|
fn Parser::equality(self : Parser) -> Node {
  let mut node = self.relational()
  while true {
    if self.eq("==") {
      let tok = self.next()
      node = new_binary(NEq, node, self.relational(), tok)
    } else if self.eq("!=") {
      let tok = self.next()
      node = new_binary(NNe, node, self.relational(), tok)
    } else {
      break
    }
  }
  node
}

///|
fn Parser::relational(self : Parser) -> Node {
  let mut node = self.shift()
  while true {
    let tok = self.tok()
    if self.eq("<") {
      let _ = self.next()
      node = new_binary(NLt, node, self.shift(), tok)
    } else if self.eq("<=") {
      let _ = self.next()
      node = new_binary(NLe, node, self.shift(), tok)
    } else if self.eq(">") {
      let _ = self.next()
      node = new_binary(NLt, self.shift(), node, tok)
    } else if self.eq(">=") {
      let _ = self.next()
      node = new_binary(NLe, self.shift(), node, tok)
    } else {
      break
    }
  }
  node
}

///|
fn Parser::shift(self : Parser) -> Node {
  let mut node = self.add()
  while true {
    let tok = self.tok()
    if self.eq("<<") {
      let _ = self.next()
      node = new_binary(NShl, node, self.add(), tok)
    } else if self.eq(">>") {
      let _ = self.next()
      node = new_binary(NShr, node, self.add(), tok)
    } else {
      break
    }
  }
  node
}

///|
fn Parser::add(self : Parser) -> Node {
  let mut node = self.mul()
  while true {
    let tok = self.tok()
    if self.eq("+") {
      let _ = self.next()
      node = new_add(node, self.mul(), tok)
    } else if self.eq("-") {
      let _ = self.next()
      node = new_sub(node, self.mul(), tok)
    } else {
      break
    }
  }
  node
}

///|
fn Parser::mul(self : Parser) -> Node {
  let mut node = self.cast()
  while true {
    let tok = self.tok()
    if self.eq("*") {
      let _ = self.next()
      node = new_binary(NMul, node, self.cast(), tok)
    } else if self.eq("/") {
      let _ = self.next()
      node = new_binary(NDiv, node, self.cast(), tok)
    } else if self.eq("%") {
      let _ = self.next()
      node = new_binary(NMod, node, self.cast(), tok)
    } else {
      break
    }
  }
  node
}

///|
fn Parser::cast(self : Parser) -> Node {
  if self.eq("(") && self.is_typename(self.peek(1)) {
    let start = self.pos
    let tok = self.next()
    let ty = self.typename()
    self.skip(")")
    if self.eq("{") {
      // compound literal
      self.pos = start
      return self.unary()
    }
    let e = self.cast()
    let n = new_cast(e, ty)
    ignore(tok)
    return n
  }
  self.unary()
}

///|
fn Parser::unary(self : Parser) -> Node {
  let tok = self.tok()
  if tok.kind == KPunct {
    match tok.text {
      "+" => {
        let _ = self.next()
        let e = self.cast()
        add_type(e)
        if e.t().is_integer() && e.t().size < 4 {
          return new_cast(e, ty_int())
        }
        return e
      }
      "-" => {
        let _ = self.next()
        return new_unary(NNeg, self.cast(), tok)
      }
      "&" => {
        let _ = self.next()
        let lhs = self.cast()
        add_type(lhs)
        if lhs.kind == NMember && lhs.member.unwrap().is_bitfield {
          error_tok(tok, "cannot take address of bitfield")
        }
        return new_unary(NAddr, lhs, tok)
      }
      "*" => {
        let _ = self.next()
        let e = self.cast()
        add_type(e)
        if e.t().kind == TFunc {
          return e
        }
        return new_deref(e, tok)
      }
      "!" => {
        let _ = self.next()
        return new_unary(NNot, self.cast(), tok)
      }
      "~" => {
        let _ = self.next()
        return new_unary(NBitNot, self.cast(), tok)
      }
      "++" => {
        let _ = self.next()
        return self.to_assign(
          new_binary(NAdd, self.unary(), new_num(1L, tok), tok),
        )
      }
      "--" => {
        let _ = self.next()
        return self.to_assign(
          new_binary(NSub, self.unary(), new_num(1L, tok), tok),
        )
      }
      "&&" => {
        // GNU labels as values
        let _ = self.next()
        let node = new_node(NLabelVal, tok)
        node.label = self.next().text
        self.gotos.push(node)
        match self.current_fn {
          Some(f) => {
            node.ival = label_vals.length().to_int64()
            label_vals.push((f.llname, node))
          }
          None => ()
        }
        return node
      }
      _ => ()
    }
  }
  if tok.kind == KKeyword && tok.text == "__extension__" {
    let _ = self.next()
    return self.cast()
  }
  self.postfix()
}

///|
fn Parser::new_inc_dec(
  self : Parser,
  node : Node,
  tok : Token,
  addend : Int64,
) -> Node {
  add_type(node)
  let ty = node.t()
  let a = self.to_assign(new_binary(NAdd, node, new_num(addend, tok), tok))
  let back = if ty.base is Some(_) {
    new_add(a, new_num(-addend, tok), tok)
  } else {
    new_binary(NAdd, a, new_num(-addend, tok), tok)
  }
  new_cast(back, ty)
}

///|
fn struct_ref(lhs : Node, tok : Token, name_tok : Token) -> Node {
  add_type(lhs)
  let ty = lhs.t()
  if ty.kind != TStruct && ty.kind != TUnion {
    error_tok(tok, "not a struct nor a union")
  }
  match get_struct_member(ty, name_tok.text) {
    None => {
      error_tok(name_tok, "no such member")
      lhs
    }
    Some((m, path)) => {
      let mut n = lhs
      for p in path {
        let x = new_unary(NMember, n, tok)
        x.member = Some(p)
        n = x
      }
      let x = new_unary(NMember, n, tok)
      x.member = Some(m)
      x
    }
  }
}

///|
fn Parser::postfix(self : Parser) -> Node {
  let mut node = self.primary()
  while true {
    let tok = self.tok()
    if tok.kind != KPunct {
      break
    }
    match tok.text {
      "(" => {
        let _ = self.next()
        node = self.funcall(node, tok)
      }
      "[" => {
        let _ = self.next()
        let idx = self.expr()
        self.skip("]")
        node = new_deref(new_add(node, idx, tok), tok)
      }
      "." => {
        let _ = self.next()
        node = struct_ref(node, tok, self.next())
      }
      "->" => {
        let _ = self.next()
        node = struct_ref(new_deref(node, tok), tok, self.next())
      }
      "++" => {
        let _ = self.next()
        node = self.new_inc_dec(node, tok, 1L)
      }
      "--" => {
        let _ = self.next()
        node = self.new_inc_dec(node, tok, -1L)
      }
      _ => break
    }
  }
  node
}

///|
fn Parser::funcall(self : Parser, fnode : Node, tok : Token) -> Node {
  add_type(fnode)
  let ft = fnode.t()
  let fty = if ft.kind == TFunc {
    ft
  } else if ft.kind == TPtr && ft.elem().kind == TFunc {
    ft.elem()
  } else {
    error_tok(fnode.tok, "not a function")
    ft
  }
  let args = []
  let mut i = 0
  while !self.consume(")") {
    if i > 0 {
      self.skip(",")
    }
    let arg = self.assign()
    add_type(arg)
    let at = arg.t()
    if i < fty.params.length() && fty.has_proto {
      let pt = fty.params[i]
      if pt.kind != TStruct && pt.kind != TUnion {
        args.push(new_cast(arg, pt))
      } else {
        args.push(arg)
      }
    } else if at.kind == TFloat {
      args.push(new_cast(arg, ty_double()))
    } else if at.is_integer() && at.size < 4 {
      args.push(new_cast(arg, ty_int()))
    } else if at.kind == TArray {
      args.push(new_cast(arg, pointer_to(at.elem())))
    } else if at.kind == TFunc {
      args.push(new_cast(arg, pointer_to(at)))
    } else {
      args.push(arg)
    }
    i += 1
  }
  let node = new_unary(NFuncall, fnode, tok)
  node.func_ty = Some(fty)
  node.ty = Some(fty.ret())
  node.args = args
  node
}

///|
fn Parser::generic_selection(self : Parser) -> Node {
  let tok = self.tok()
  self.skip("(")
  let ctrl = self.assign()
  add_type(ctrl)
  let mut t1 = ctrl.t()
  if t1.kind == TFunc {
    t1 = pointer_to(t1)
  } else if t1.kind == TArray {
    t1 = pointer_to(t1.elem())
  }
  let mut ret : Node? = None
  while !self.consume(")") {
    self.skip(",")
    if self.consume("default") {
      self.skip(":")
      let n = self.assign()
      if ret is None {
        ret = Some(n)
      }
      continue
    }
    let t2 = self.typename()
    self.skip(":")
    let n = self.assign()
    if is_compatible(t1, t2) {
      ret = Some(n)
    }
  }
  match ret {
    Some(n) => n
    None => {
      error_tok(
        tok, "controlling expression type not compatible with any generic association type",
      )
      ctrl
    }
  }
}

///|
fn Parser::compound_literal(self : Parser, ty : CType, tok : Token) -> Node {
  if self.scopes.length() == 1 || self.current_fn is None {
    let v = self.new_anon_gvar(ty, tok)
    self.gvar_initializer(v)
    return new_var_node(v, tok)
  }
  let v = self.new_tmp_var(ty, tok)
  let lhs = self.lvar_initializer(v, tok)
  new_binary(NComma, lhs, new_var_node(v, tok), tok)
}

///|
fn Parser::sizeof_type(self : Parser, ty : CType, tok : Token) -> Node {
  if ty.kind == TVLA {
    match ty.vla_size {
      Some(sv) => return new_var_node(sv, tok)
      None => return new_cast(self.vla_size_expr(ty, tok), ty_ulong())
    }
  }
  let sz = if ty.kind == TVoid || ty.kind == TFunc { 1 } else { ty.size }
  if sz < 0 {
    error_tok(tok, "invalid application of sizeof to an incomplete type")
  }
  new_ulong(sz.to_int64(), tok)
}

///|
fn Parser::primary(self : Parser) -> Node {
  let tok = self.tok()
  if self.eq("(") && self.peek(1).text == "{" {
    // GNU statement expression
    let _ = self.next()
    let _ = self.next()
    let node = new_node(NStmtExpr, tok)
    node.body = self.compound_stmt().body
    self.skip(")")
    return node
  }
  if self.eq("(") && self.is_typename(self.peek(1)) {
    // compound literal
    let _ = self.next()
    let ty = self.typename()
    self.skip(")")
    return self.compound_literal(ty, tok)
  }
  if self.consume("(") {
    let n = self.expr()
    self.skip(")")
    return n
  }
  if tok.kind == KKeyword {
    match tok.text {
      "sizeof" => {
        let _ = self.next()
        if self.eq("(") && self.is_typename(self.peek(1)) {
          let save = self.pos
          let _ = self.next()
          let ty = self.typename()
          self.skip(")")
          if self.eq("{") {
            // sizeof (T){...}
            self.pos = save
            let e = self.unary()
            add_type(e)
            return self.sizeof_type(e.t(), tok)
          }
          return self.sizeof_type(ty, tok)
        }
        let e = self.unary()
        add_type(e)
        return self.sizeof_type(e.t(), tok)
      }
      "_Alignof" => {
        let _ = self.next()
        if self.eq("(") && self.is_typename(self.peek(1)) {
          let _ = self.next()
          let ty = self.typename()
          self.skip(")")
          return new_ulong(ty.align.to_int64(), tok)
        }
        let e = self.unary()
        add_type(e)
        let al = match e.obj {
          Some(v) => if e.kind == NVar { v.align } else { e.t().align }
          None => e.t().align
        }
        return new_ulong(al.to_int64(), tok)
      }
      "_Generic" => {
        let _ = self.next()
        return self.generic_selection()
      }
      "__builtin_offsetof" => {
        let _ = self.next()
        self.skip("(")
        let ty = self.typename()
        self.skip(",")
        let mut off = 0L
        let mut cur = ty
        let mut first = true
        while !self.eq(")") {
          if !first {
            if self.consume(".") {
              ()
            } else if self.consume("[") {
              let idx = self.const_expr()
              self.skip("]")
              off = off + idx * cur.elem().size.to_int64()
              cur = cur.elem()
              continue
            }
          }
          first = false
          let nt = self.next()
          match get_struct_member(cur, nt.text) {
            Some((m, path)) => {
              for p in path {
                off = off + p.offset.to_int64()
              }
              off = off + m.offset.to_int64()
              cur = m.ty
            }
            None => error_tok(nt, "no such member")
          }
        }
        self.skip(")")
        return new_ulong(off, tok)
      }
      "__builtin_va_arg" => {
        let _ = self.next()
        self.skip("(")
        let ap = self.assign()
        self.skip(",")
        let ty = self.typename()
        self.skip(")")
        let node = new_node(NBuiltin, tok)
        node.builtin = "va_arg"
        node.lhs = Some(ap)
        node.ty = Some(ty)
        return node
      }
      "__builtin_types_compatible_p" => {
        let _ = self.next()
        self.skip("(")
        let t1 = self.typename()
        self.skip(",")
        let t2 = self.typename()
        self.skip(")")
        return new_num(if is_compatible(t1, t2) { 1L } else { 0L }, tok)
      }
      _ => ()
    }
  }
  if tok.kind == KIdent {
    let name = tok.text
    if name.has_prefix("__builtin_") ||
      name.has_prefix("__sync_") ||
      name.has_prefix("__atomic_") {
      match self.find_var(name) {
        Some(_) => ()
        None => return self.builtin_call()
      }
    }
    let _ = self.next()
    match self.find_var(name) {
      Some(sc) => {
        match sc.obj {
          Some(v) => {
            v.is_referenced = true
            return new_var_node(v, tok)
          }
          None => ()
        }
        match sc.enum_ty {
          Some(ety) => {
            let n = new_num(sc.enum_val, tok)
            n.ty = Some(
              if ety.size == 8 {
                ty_long()
              } else if ety.is_unsigned {
                ty_uint()
              } else {
                ty_int()
              },
            )
            return n
          }
          None => ()
        }
      }
      None => ()
    }
    if self.eq("(") {
      // implicit function declaration (C89)
      warn_tok(tok, "implicit declaration of function '\{name}'")
      let fty = func_type(ty_int())
      fty.has_proto = false
      let v = self.declare_global(name, fty, tok, new_attr(), "")
      v.is_function = true
      v.is_referenced = true
      return new_var_node(v, tok)
    }
    error_tok(tok, "undefined variable '\{name}'")
  }
  if tok.kind == KStr {
    let _ = self.next()
    let v = self.new_string_literal(tok)
    return new_var_node(v, tok)
  }
  if tok.kind == KNum {
    let _ = self.next()
    let node = new_node(NNum, tok)
    let ty = tok.lit_ty.unwrap()
    if ty.is_flonum() {
      node.fval = tok.fval
    } else {
      node.ival = tok.ival
    }
    node.ty = Some(ty)
    return node
  }
  error_tok(tok, "expected an expression")
  new_num(0L, tok)
}

///|
fn mk_op(kind : NK, l : Node, r : Node, tok : Token) -> Node {
  match kind {
    NAdd => new_add(l, r, tok)
    NSub => new_sub(l, r, tok)
    _ => new_binary(kind, l, r, tok)
  }
}
