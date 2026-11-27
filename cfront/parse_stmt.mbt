// Parser: statements.

///|
fn new_unary(kind : NK, e : Node, tok : Token) -> Node {
  let n = new_node(kind, tok)
  n.lhs = Some(e)
  n
}

///|
fn new_binary(kind : NK, l : Node, r : Node, tok : Token) -> Node {
  let n = new_node(kind, tok)
  n.lhs = Some(l)
  n.rhs = Some(r)
  n
}

///|
fn new_num(v : Int64, tok : Token) -> Node {
  let n = new_node(NNum, tok)
  n.ival = v
  n
}

///|
fn new_long(v : Int64, tok : Token) -> Node {
  let n = new_node(NNum, tok)
  n.ival = v
  n.ty = Some(ty_long())
  n
}

///|
fn new_ulong(v : Int64, tok : Token) -> Node {
  let n = new_node(NNum, tok)
  n.ival = v
  n.ty = Some(ty_ulong())
  n
}

///|
fn new_var_node(v : Obj, tok : Token) -> Node {
  let n = new_node(NVar, tok)
  n.obj = Some(v)
  n
}

///|
fn new_deref(e : Node, tok : Token) -> Node {
  new_unary(NDeref, e, tok)
}

///|
fn Parser::new_label(self : Parser) -> String {
  self.unique += 1
  "L\{self.unique}"
}

///|
fn Parser::compound_stmt(self : Parser) -> Node {
  // "{" consumed
  let node = new_node(NBlock, self.tok())
  self.enter_scope()
  let body = []
  while !self.consume("}") {
    if self.tok().kind == KEOF {
      error_tok(self.tok(), "unexpected end of file")
    }
    if self.eq("__lc_pragma_pack") {
      self.pack = self.next().ival.to_int()
      continue
    }
    if self.eq("__lc_pragma_restrict") {
      error_tok(
        self.tok(),
        "#pragma limitc restricted must be at file scope (between functions)",
      )
    }
    if self.eq("_Static_assert") {
      self.static_assert()
      continue
    }
    if self.is_typename(self.tok()) && self.peek(1).text != ":" {
      let attr = new_attr()
      let basety = self.declspec(Some(attr))
      if attr.is_typedef {
        self.typedef_decl(basety, attr)
        continue
      }
      if self.is_function_def() {
        error_tok(self.tok(), "nested functions are not supported")
      }
      let d = self.declaration(basety, attr)
      add_type(d)
      body.push(d)
      continue
    }
    let s = self.stmt()
    add_type(s)
    body.push(s)
  }
  self.leave_scope()
  node.body = body
  node
}

///|
fn Parser::asm_stmt(self : Parser) -> Node {
  let node = new_node(NAsm, self.tok())
  let _ = self.next() // asm
  while self.eq("volatile") || self.eq("inline") || self.eq("goto") {
    if self.next().text == "volatile" {
      node.asm_volatile = true
    }
  }
  self.skip("(")
  let sb = StringBuilder()
  while self.tok().kind == KStr {
    sb.write_string(str_contents(self.next()))
  }
  node.asm_str = sb.to_string()
  fn operands(p : Parser) -> Array[AsmOperand] {
    let ops = []
    if !p.consume(":") {
      return ops
    }
    while !p.eq(":") && !p.eq(")") {
      if ops.length() > 0 {
        p.skip(",")
      }
      let mut name = ""
      if p.consume("[") {
        name = p.next().text
        p.skip("]")
      }
      let csb = StringBuilder()
      while p.tok().kind == KStr {
        csb.write_string(str_contents(p.next()))
      }
      p.skip("(")
      let e = p.expr()
      p.skip(")")
      add_type(e)
      ops.push({ constraint: csb.to_string(), expr: e, name, })
    }
    ops
  }

  node.asm_outputs = operands(self)
  node.asm_inputs = operands(self)
  if self.consume(":") {
    while !self.eq(")") && !self.eq(":") {
      if self.consume(",") {
        continue
      }
      node.asm_clobbers.push(str_contents(self.next()))
    }
  }
  if self.consume(":") {
    while !self.eq(")") {
      let _ = self.next()
    }
  }
  self.skip(")")
  self.skip(";")
  if node.asm_outputs.length() == 0 {
    node.asm_volatile = true
  }
  node
}

///|
fn Parser::stmt(self : Parser) -> Node {
  let tok = self.tok()
  if self.eq("return") {
    let _ = self.next()
    let node = new_node(NReturn, tok)
    if self.consume(";") {
      return node
    }
    let e = self.expr()
    self.skip(";")
    add_type(e)
    let rt = self.current_fn.unwrap().ty.ret()
    if rt.kind != TStruct && rt.kind != TUnion && rt.kind != TVoid {
      node.lhs = Some(new_cast(e, rt))
    } else {
      node.lhs = Some(e)
    }
    return node
  }
  if self.eq("if") {
    let _ = self.next()
    let node = new_node(NIf, tok)
    self.skip("(")
    node.cond = Some(self.expr())
    self.skip(")")
    node.then_ = Some(self.stmt())
    if self.consume("else") {
      node.els = Some(self.stmt())
    }
    return node
  }
  if self.eq("switch") {
    let _ = self.next()
    let node = new_node(NSwitch, tok)
    self.skip("(")
    let c = self.expr()
    add_type(c)
    // integer promotion of the controlling expression
    if c.t().is_integer() && c.t().size < 4 {
      node.cond = Some(new_cast(c, ty_int()))
    } else {
      node.cond = Some(c)
    }
    self.skip(")")
    let sw = self.current_switch
    self.current_switch = Some(node)
    let brk = self.brk_label
    node.brk_label = self.new_label()
    self.brk_label = node.brk_label
    node.then_ = Some(self.stmt())
    let ct = node.cond.unwrap().t()
    if ct.is_integer() {
      let rs = node.cases.map(cs => (cs.case_begin, cs.case_end))
      match find_case_overlap(rs, ct.bits(), ct.is_unsigned) {
        Some(i) => error_tok(node.cases[i].tok, "duplicate (or overlapping) case value")
        None => ()
      }
    }
    self.current_switch = sw
    self.brk_label = brk
    return node
  }
  if self.eq("case") {
    let _ = self.next()
    let sw = match self.current_switch {
      Some(s) => s
      None => {
        error_tok(tok, "stray case")
        new_node(NSwitch, tok)
      }
    }
    let node = new_node(NCase, tok)
    let b = self.const_expr()
    let mut e = b
    if self.consume("...") {
      e = self.const_expr()
    }
    self.skip(":")
    node.label = self.new_label()
    node.case_begin = b
    node.case_end = e
    node.lhs = Some(self.case_body())
    sw.cases.push(node)
    return node
  }
  if self.eq("default") {
    let _ = self.next()
    let sw = match self.current_switch {
      Some(s) => s
      None => {
        error_tok(tok, "stray default")
        new_node(NSwitch, tok)
      }
    }
    self.skip(":")
    let node = new_node(NCase, tok)
    node.label = self.new_label()
    node.lhs = Some(self.case_body())
    sw.default_case = Some(node)
    return node
  }
  if self.eq("for") {
    let _ = self.next()
    let node = new_node(NFor, tok)
    self.skip("(")
    self.enter_scope()
    let brk = self.brk_label
    let cont = self.cont_label
    node.brk_label = self.new_label()
    node.cont_label = self.new_label()
    self.brk_label = node.brk_label
    self.cont_label = node.cont_label
    if self.is_typename(self.tok()) {
      let attr = new_attr()
      let basety = self.declspec(Some(attr))
      node.init = Some(self.declaration(basety, attr))
    } else if self.consume(";") {
      ()
    } else {
      let e = self.expr()
      self.skip(";")
      node.init = Some(new_unary(NExprStmt, e, tok))
    }
    if !self.eq(";") {
      node.cond = Some(self.expr())
    }
    self.skip(";")
    if !self.eq(")") {
      node.inc = Some(self.expr())
    }
    self.skip(")")
    node.then_ = Some(self.stmt())
    self.leave_scope()
    self.brk_label = brk
    self.cont_label = cont
    return node
  }
  if self.eq("while") {
    let _ = self.next()
    let node = new_node(NFor, tok)
    self.skip("(")
    node.cond = Some(self.expr())
    self.skip(")")
    let brk = self.brk_label
    let cont = self.cont_label
    node.brk_label = self.new_label()
    node.cont_label = self.new_label()
    self.brk_label = node.brk_label
    self.cont_label = node.cont_label
    node.then_ = Some(self.stmt())
    self.brk_label = brk
    self.cont_label = cont
    return node
  }
  if self.eq("do") {
    let _ = self.next()
    let node = new_node(NDo, tok)
    let brk = self.brk_label
    let cont = self.cont_label
    node.brk_label = self.new_label()
    node.cont_label = self.new_label()
    self.brk_label = node.brk_label
    self.cont_label = node.cont_label
    node.then_ = Some(self.stmt())
    self.brk_label = brk
    self.cont_label = cont
    self.skip("while")
    self.skip("(")
    node.cond = Some(self.expr())
    self.skip(")")
    self.skip(";")
    return node
  }
  if self.eq("asm") {
    return self.asm_stmt()
  }
  if self.eq("goto") {
    let _ = self.next()
    if self.consume("*") {
      let node = new_node(NGotoExpr, tok)
      node.lhs = Some(self.expr())
      self.skip(";")
      return node
    }
    let node = new_node(NGoto, tok)
    node.label = self.next().text
    self.gotos.push(node)
    self.skip(";")
    return node
  }
  if self.eq("break") {
    let _ = self.next()
    if self.brk_label == "" {
      error_tok(tok, "stray break")
    }
    let node = new_node(NGoto, tok)
    node.unique_label = self.brk_label
    self.skip(";")
    return node
  }
  if self.eq("continue") {
    let _ = self.next()
    if self.cont_label == "" {
      error_tok(tok, "stray continue")
    }
    let node = new_node(NGoto, tok)
    node.unique_label = self.cont_label
    self.skip(";")
    return node
  }
  if self.tok().kind == KIdent && self.peek(1).text == ":" {
    let node = new_node(NLabel, tok)
    node.label = self.next().text
    let _ = self.next()
    self.attributes(None, None)
    node.unique_label = self.new_label()
    node.lhs = Some(self.label_body())
    self.labels.push(node)
    return node
  }
  if self.consume("{") {
    return self.compound_stmt()
  }
  self.expr_stmt()
}

///|
fn Parser::case_body(self : Parser) -> Node {
  // C allows a label to precede a declaration in practice (GNU); also `}`.
  if self.eq("}") {
    return new_node(NBlock, self.tok())
  }
  if self.is_typename(self.tok()) && self.peek(1).text != ":" {
    let attr = new_attr()
    let basety = self.declspec(Some(attr))
    return self.declaration(basety, attr)
  }
  self.stmt()
}

///|
fn Parser::label_body(self : Parser) -> Node {
  self.case_body()
}

///|
fn Parser::expr_stmt(self : Parser) -> Node {
  let tok = self.tok()
  if self.consume(";") {
    return new_node(NBlock, tok)
  }
  let node = new_node(NExprStmt, tok)
  node.lhs = Some(self.expr())
  self.skip(";")
  node
}
