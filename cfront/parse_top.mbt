// Parser: local declarations, function definitions, top level.

///|
fn Parser::declaration(self : Parser, basety : CType, attr : VarAttr) -> Node {
  let stmts : Array[Node] = []
  let tok0 = self.tok()
  let mut i = 0
  while !self.consume(";") {
    if i > 0 {
      self.skip(",")
    }
    i += 1
    let (ty, name, ntok) = self.declarator(basety)
    let asmname = self.asm_label()
    let a2 = { ..attr, }
    self.attributes(Some(a2), None)
    if ty.kind == TVoid {
      error_tok(ntok, "variable declared void")
    }
    if name == "" {
      error_tok(ntok, "variable name omitted")
    }
    if a2.is_static {
      let v = self.new_anon_gvar(ty, ntok)
      v.name = name
      self.unique += 1
      v.llname = "\{self.fn_prefix()}.\{name}.\{self.unique}"
      self.push_scope(name).obj = Some(v)
      v.is_tls = a2.is_tls
      if a2.align > 0 {
        v.align = a2.align
      }
      if self.consume("=") {
        self.gvar_initializer(v)
      }
      continue
    }
    if a2.is_extern || ty.kind == TFunc {
      let _ = self.declare_global(name, ty, ntok, a2, asmname)
      continue
    }
    if ty.kind == TVLA {
      let v = self.new_lvar(name, ty, ntok)
      let a = self.compute_vla_size(ty, ntok)
      let size_var = ty.vla_size.unwrap()
      let alloc = new_node(NBuiltin, ntok)
      alloc.builtin = "__lc_vla_alloc"
      alloc.lhs = Some(new_var_node(v, ntok))
      alloc.rhs = Some(new_var_node(size_var, ntok))
      alloc.ty = Some(ty_void())
      stmts.push(new_unary(NExprStmt, new_binary(NComma, a, alloc, ntok), ntok))
      continue
    }
    let v = self.new_lvar(name, ty, ntok)
    if a2.align > 0 {
      v.align = a2.align
    }
    if self.consume("=") {
      let e = self.lvar_initializer(v, ntok)
      stmts.push(new_unary(NExprStmt, e, ntok))
    }
    if v.ty.size < 0 {
      error_tok(ntok, "variable '\{name}' has incomplete type")
    }
  }
  let blk = new_node(NBlock, tok0)
  blk.body = stmts
  blk
}

///|
fn Parser::fn_prefix(self : Parser) -> String {
  match self.current_fn {
    Some(f) => f.name
    None => "g"
  }
}

///|
fn Parser::vla_size_expr(self : Parser, ty : CType, tok : Token) -> Node {
  if ty.kind != TVLA {
    let n = new_node(NNum, tok)
    n.ival = ty.size.to_int64()
    n.ty = Some(ty_ulong())
    return n
  }
  let base = self.vla_size_expr(ty.elem(), tok)
  let len = new_cast(ty.vla_len.unwrap(), ty_ulong())
  new_binary(NMul, len, base, tok)
}

///|
/// Assign a size variable to every VLA level of `ty` (innermost first).
fn Parser::compute_vla_size(self : Parser, ty : CType, tok : Token) -> Node {
  let mut node = new_node(NNullExpr, tok)
  node.ty = Some(ty_void())
  match ty.base {
    Some(b) =>
      if ty.kind != TPtr {
        node = new_binary(NComma, node, self.compute_vla_size(b, tok), tok)
      }
    None => ()
  }
  if ty.kind != TVLA {
    return node
  }
  let elem = ty.elem()
  let base_sz = match elem.vla_size {
    Some(v) =>
      if elem.kind == TVLA {
        new_var_node(v, tok)
      } else {
        new_ulong(elem.size.to_int64(), tok)
      }
    None => new_ulong(elem.size.to_int64(), tok)
  }
  let v = self.new_lvar("", ty_ulong(), tok)
  ty.vla_size = Some(v)
  let len = new_cast(ty.vla_len.unwrap(), ty_ulong())
  let e = new_binary(
    NAssign,
    new_var_node(v, tok),
    new_binary(NMul, len, base_sz, tok),
    tok,
  )
  new_binary(NComma, node, e, tok)
}

///|
fn Parser::declare_global(
  self : Parser,
  name : String,
  ty : CType,
  tok : Token,
  attr : VarAttr,
  asmname : String,
) -> Obj {
  let mut existing : Obj? = None
  match self.scopes[0].vars.get(name) {
    Some(sc) =>
      match sc.obj {
        Some(v) => if !v.is_local { existing = Some(v) }
        None => ()
      }
    None => ()
  }
  if existing is None && self.scopes.length() > 1 {
    match self.find_var(name) {
      Some(sc) =>
        match sc.obj {
          Some(v) =>
            if !v.is_local && !v.llname.has_prefix(".") {
              existing = Some(v)
            }
          None => ()
        }
      None => ()
    }
  }
  let v = match existing {
    Some(v) => {
      if ty.kind == TFunc && v.ty.kind == TFunc {
        if ty.has_proto || !v.ty.has_proto {
          if !v.is_definition {
            v.ty = ty
          }
        }
      } else if ty.kind == TArray && ty.array_len >= 0 {
        v.ty = ty
      } else if v.ty.size < 0 && ty.size >= 0 {
        v.ty = ty
      }
      v
    }
    None => {
      let v = new_obj(name, ty, tok)
      v.is_function = ty.kind == TFunc
      self.globals.push(v)
      v
    }
  }
  if self.scopes.length() > 1 {
    self.push_scope(name).obj = Some(v)
  }
  self.scopes[0].vars[name] = {
    obj: Some(v),
    type_def: None,
    enum_ty: None,
    enum_val: 0L,
  }
  if asmname != "" {
    v.asm_name = asmname
    v.llname = asmname
  }
  if attr.is_static {
    v.is_static = true
  }
  if attr.is_inline {
    v.is_inline = true
  }
  if attr.is_extern {
    v.is_extern = true
  }
  if attr.weak {
    v.is_weak = true
  }
  if attr.alias_of != "" {
    v.alias_of = attr.alias_of
  }
  if attr.section != "" {
    v.section = attr.section
  }
  if attr.constructor {
    v.is_constructor = true
  }
  if attr.destructor {
    v.is_destructor = true
  }
  if attr.used {
    v.is_used = true
  }
  if attr.noreturn {
    v.is_noreturn = true
  }
  for a in attr.fn_attrs {
    if !v.fn_attrs.contains(a) {
      v.fn_attrs.push(a)
    }
  }
  if attr.is_tls {
    v.is_tls = true
  }
  if attr.align > 0 {
    v.align = attr.align.max(v.ty.align)
  } else {
    v.align = v.align.max(v.ty.align)
  }
  v
}

///|
fn Parser::typedef_decl(self : Parser, basety : CType, attr : VarAttr) -> Unit {
  let mut first = true
  while !self.consume(";") {
    if !first {
      self.skip(",")
    }
    first = false
    let (ty0, name, ntok) = self.declarator(basety)
    let a2 = new_attr()
    self.attributes(Some(a2), None)
    let mut ty = ty0
    if a2.mode > 0 && ty.is_integer() {
      ty = int_of_mode(a2.mode, ty.is_unsigned)
    }
    if a2.align > 0 || attr.align > 0 {
      ty = ty.copy()
      ty.align = a2.align.max(attr.align)
    }
    if a2.vector_size > 0 {
      let vt = array_of(ty, a2.vector_size / ty.size.max(1))
      vt.align = a2.vector_size
      ty = vt
    }
    if name == "" {
      error_tok(ntok, "typedef name omitted")
    }
    self.push_scope(name).type_def = Some(ty)
  }
}

///|
fn Parser::is_function_def(self : Parser) -> Bool {
  if self.eq(";") {
    return false
  }
  let save = self.pos
  let (ty, _, _) = self.declarator(ty_int())
  let _ = self.asm_label()
  self.attributes(None, None)
  let r = ty.kind == TFunc &&
    (self.eq("{") || (!ty.has_proto && self.is_typename(self.tok())))
  self.pos = save
  r
}

///|
fn Parser::function_def(self : Parser, basety : CType, attr : VarAttr) -> Unit {
  let (ty, name, ntok) = self.declarator(basety)
  let asmname = self.asm_label()
  self.attributes(Some(attr), None)
  let f = self.declare_global(name, ty, ntok, attr, asmname)
  if f.is_definition && f.body is Some(_) && !f.is_gnu_inline_only {
    error_tok(ntok, "redefinition of '\{name}'")
  }
  f.is_function = true
  f.is_definition = true
  f.ty = ty
  if self.restricted {
    f.is_restricted = true
    f.restricted_from = self.restricted_from
  }
  // gnu89: "extern inline" is an inline-only definition (no symbol)
  f.is_gnu_inline_only = attr.is_inline && attr.is_extern
  self.current_fn = Some(f)
  self.locals = []
  self.enter_scope()
  if !ty.has_proto && ty.param_names.length() > 0 {
    let ptypes : Map[String, CType] = {}
    while !self.eq("{") {
      let a = new_attr()
      let bt = self.declspec(Some(a))
      let mut first = true
      while !self.consume(";") {
        if !first {
          self.skip(",")
        }
        first = false
        let (pt, pn, _) = self.declarator(bt)
        let pt2 = if pt.kind == TArray {
          pointer_to(pt.elem())
        } else if pt.kind == TFunc {
          pointer_to(pt)
        } else {
          pt
        }
        ptypes[pn] = pt2
      }
    }
    let ps = []
    for n in ty.param_names {
      ps.push(
        match ptypes.get(n) {
          Some(t) => if t.kind == TFloat { ty_double() } else { t }
          None => ty_int()
        },
      )
    }
    ty.params = ps
  }
  let params = []
  for i, pty in ty.params {
    let pname = if i < ty.param_names.length() { ty.param_names[i] } else { "" }
    params.push(self.new_lvar(pname, pty, ntok))
  }
  f.params = params
  let fname_tok = ntok.copy()
  fname_tok.kind = KStr
  fname_tok.str_data = []
  for k in 0..<name.length() {
    fname_tok.str_data.push(name.at(k).to_int())
  }
  fname_tok.lit_ty = Some(array_of(ty_plain_char(), name.length() + 1))
  let fn_name = self.new_string_literal(fname_tok)
  self.push_scope("__func__").obj = Some(fn_name)
  self.push_scope("__FUNCTION__").obj = Some(fn_name)
  self.push_scope("__PRETTY_FUNCTION__").obj = Some(fn_name)
  self.gotos = []
  self.labels = []
  self.skip("{")
  let body = self.compound_stmt()
  f.body = Some(body)
  f.locals = self.locals
  self.leave_scope()
  self.resolve_goto_labels()
  self.current_fn = None
}

///|
fn Parser::resolve_goto_labels(self : Parser) -> Unit {
  for g in self.gotos {
    let mut found = false
    for l in self.labels {
      if l.label == g.label {
        g.unique_label = l.unique_label
        found = true
        break
      }
    }
    if !found {
      error_tok(g.tok, "use of undeclared label '\{g.label}'")
    }
  }
  for l in self.labels {
    l.ival = 0L
  }
}

///|
fn Parser::global_variable(
  self : Parser,
  basety : CType,
  attr : VarAttr,
) -> Unit {
  let mut first = true
  while !self.consume(";") {
    if !first {
      self.skip(",")
    }
    first = false
    let (ty, name, ntok) = self.declarator(basety)
    let asmname = self.asm_label()
    let a2 = { ..attr, }
    self.attributes(Some(a2), None)
    if name == "" {
      error_tok(ntok, "variable name omitted")
    }
    let v = self.declare_global(name, ty, ntok, a2, asmname)
    if ty.kind == TFunc {
      v.is_function = true
      continue
    }
    if !a2.is_extern {
      if !v.has_init {
        v.is_tentative = true
      }
      v.is_definition = true
      v.is_extern = false
    }
    if self.consume("=") {
      v.is_definition = true
      v.is_tentative = false
      v.is_extern = false
      self.gvar_initializer(v)
    }
  }
}

///|
pub fn Parser::parse(self : Parser) -> Array[Obj] {
  if is_a64() {
    // AAPCS64: struct { void *__stack, *__gr_top, *__vr_top; int __gr_offs, __vr_offs; }
    let va = new_type(TStruct, 32, 8)
    va.tag = "__va_list"
    self.push_scope("__builtin_va_list").type_def = Some(va)
  } else {
    let va_elem = new_type(TStruct, 24, 8)
    va_elem.tag = "__va_list_tag"
    self.push_scope("__builtin_va_list").type_def = Some(array_of(va_elem, 1))
  }
  // GCC's predefined typedefs for the 128-bit integers
  let i128 = new_type(TInt128, 16, 16)
  self.push_scope("__int128_t").type_def = Some(i128)
  let u128 = new_type(TInt128, 16, 16)
  u128.is_unsigned = true
  self.push_scope("__uint128_t").type_def = Some(u128)
  while self.tok().kind != KEOF {
    if self.eq("__lc_pragma_pack") {
      self.pack = self.next().ival.to_int()
      continue
    }
    if self.eq("__lc_pragma_restrict") {
      let t = self.next()
      self.restricted = t.ival == 1L
      self.restricted_from = "#pragma limitc restricted at \{t.loc()}"
      continue
    }
    if self.consume(";") {
      continue
    }
    if self.eq("_Static_assert") {
      self.static_assert()
      continue
    }
    if self.eq("asm") {
      let _ = self.next()
      self.skip("(")
      let sb = StringBuilder()
      while !self.eq(")") {
        let t = self.next()
        if t.kind == KStr {
          sb.write_string(str_contents(t))
        }
      }
      self.skip(")")
      self.skip(";")
      self.toplevel_asm.push(sb.to_string())
      continue
    }
    let attr = new_attr()
    let basety = self.declspec(Some(attr))
    if attr.is_typedef {
      self.typedef_decl(basety, attr)
      continue
    }
    if self.is_function_def() {
      self.function_def(basety, attr)
      continue
    }
    self.global_variable(basety, attr)
  }
  self.globals
}
