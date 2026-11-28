// Parser: declaration specifiers, declarators, struct/union/enum.

///|
fn Parser::declspec(self : Parser, attr : VarAttr?) -> CType {
  let void_ = 1 << 0
  let bool_ = 1 << 2
  let char_ = 1 << 4
  let short_ = 1 << 6
  let int_ = 1 << 8
  let long_ = 1 << 10
  let float_ = 1 << 12
  let double_ = 1 << 14
  let other = 1 << 16
  let signed_ = 1 << 17
  let unsigned_ = 1 << 18
  let int128 = 1 << 19
  let mut ty = ty_int()
  let mut counter = 0
  let mut is_const = false
  let mut is_volatile = false
  while self.is_typename(self.tok()) {
    let t = self.tok()
    if t.kind == KKeyword {
      match t.text {
        "typedef" | "static" | "extern" | "inline" | "_Thread_local" => {
          let _ = self.next()
          match attr {
            Some(a) =>
              match t.text {
                "typedef" => a.is_typedef = true
                "static" => a.is_static = true
                "extern" => a.is_extern = true
                "inline" => a.is_inline = true
                _ => a.is_tls = true
              }
            None =>
              error_tok(
                t, "storage class specifier is not allowed in this context",
              )
          }
          continue
        }
        "__attribute__" => {
          self.attributes(attr, None)
          continue
        }
        "__extension__" | "auto" | "register" | "restrict" | "_Complex" => {
          let _ = self.next()
          continue
        }
        "_Noreturn" => {
          let _ = self.next()
          match attr {
            Some(a) => a.noreturn = true
            None => ()
          }
          continue
        }
        "const" => {
          let _ = self.next()
          is_const = true
          continue
        }
        "volatile" => {
          let _ = self.next()
          is_volatile = true
          continue
        }
        "__label__" => {
          while !self.eq(";") {
            let _ = self.next()
          }
          continue
        }
        "_Atomic" => {
          let _ = self.next()
          if self.eq("(") {
            let _ = self.next()
            ty = self.typename()
            self.skip(")")
            counter += other
          }
          continue
        }
        "_Alignas" => {
          let _ = self.next()
          self.skip("(")
          let al = if self.is_typename(self.tok()) {
            self.typename().align
          } else {
            self.const_expr().to_int()
          }
          match attr {
            Some(a) => a.align = al
            None => ()
          }
          self.skip(")")
          continue
        }
        _ => ()
      }
    }
    let is_user = (
        t.kind == KKeyword &&
        (
          t.text == "struct" ||
          t.text == "union" ||
          t.text == "enum" ||
          t.text == "typeof"
        )
      ) ||
      t.kind == KIdent
    if is_user {
      if counter > 0 {
        break
      }
      let _ = self.next()
      ty = match t.text {
        "struct" => self.struct_union_decl(TStruct)
        "union" => self.struct_union_decl(TUnion)
        "enum" => self.enum_specifier()
        "typeof" =>
          if t.kind == KKeyword {
            self.typeof_specifier()
          } else {
            self.find_var(t.text).unwrap().type_def.unwrap()
          }
        _ => self.find_var(t.text).unwrap().type_def.unwrap()
      }
      counter += other
      continue
    }
    let _ = self.next()
    match t.text {
      "void" => counter += void_
      "_Bool" => counter += bool_
      "char" => counter += char_
      "short" => counter += short_
      "int" => counter += int_
      "long" => counter += long_
      "float" => counter += float_
      "double" => counter += double_
      "signed" => counter = counter | signed_
      "unsigned" => counter = counter | unsigned_
      "__int128" => counter = counter | int128
      _ => error_tok(t, "invalid type")
    }
    let u = (counter & unsigned_) != 0
    let c = counter & (other - 1)
    if (counter & int128) != 0 {
      ty = new_type(TInt128, 16, 16)
      ty.is_unsigned = u
    } else if c == void_ {
      ty = ty_void()
    } else if c == bool_ {
      ty = ty_bool()
    } else if c == char_ {
      ty = if u {
        ty_uchar()
      } else if (counter & signed_) != 0 {
        ty_char()
      } else {
        ty_plain_char()
      }
    } else if c == short_ || c == short_ + int_ {
      ty = if u { ty_ushort() } else { ty_short() }
    } else if c == int_ || c == 0 {
      ty = if u { ty_uint() } else { ty_int() }
    } else if c == long_ ||
      c == long_ + int_ ||
      c == long_ + long_ ||
      c == long_ + long_ + int_ {
      ty = if u { ty_ulong() } else { ty_long() }
    } else if c == float_ {
      ty = ty_float()
    } else if c == double_ {
      ty = ty_double()
    } else if c == long_ + double_ {
      ty = ty_ldouble()
    } else {
      error_tok(t, "invalid type")
    }
  }
  match attr {
    Some(a) =>
      if a.mode > 0 && ty.is_integer() {
        ty = int_of_mode(a.mode, ty.is_unsigned)
        a.mode = 0
      }
    None => ()
  }
  if is_const || is_volatile {
    ty = ty.copy()
    ty.is_const = is_const
    ty.is_volatile = is_volatile
  }
  ty
}

///|
fn Parser::typeof_specifier(self : Parser) -> CType {
  self.skip("(")
  let ty = if self.is_typename(self.tok()) {
    self.typename()
  } else {
    let n = self.expr()
    add_type(n)
    n.t()
  }
  self.skip(")")
  ty
}

///|
fn Parser::func_params(self : Parser, ty : CType) -> CType {
  // "(" already consumed
  let fty = func_type(ty)
  if self.eq("void") && self.peek(1).text == ")" {
    let _ = self.next()
    let _ = self.next()
    return fty
  }
  if self.eq(")") {
    let _ = self.next()
    fty.has_proto = false
    return fty
  }
  let params : Array[CType] = []
  let names : Array[String] = []
  // K&R identifier list
  if self.tok().kind == KIdent && !self.is_typename(self.tok()) {
    while !self.eq(")") {
      let t = self.next()
      if t.text != "," {
        names.push(t.text)
        params.push(ty_int())
      }
    }
    let _ = self.next()
    fty.params = params
    fty.param_names = names
    fty.has_proto = false
    return fty
  }
  let mut variadic = false
  while !self.eq(")") {
    if params.length() > 0 {
      self.skip(",")
    }
    if self.eq("...") {
      let _ = self.next()
      variadic = true
      break
    }
    let attr = new_attr()
    let ty2 = self.declspec(Some(attr))
    let (pty, name, _) = self.declarator(ty2)
    self.attributes(Some(attr), None)
    let pty2 = if pty.kind == TArray || pty.kind == TVLA {
      let p = pointer_to(pty.elem())
      p.is_restrict = pty.is_restrict
      p
    } else if pty.kind == TFunc {
      pointer_to(pty)
    } else {
      pty
    }
    params.push(pty2)
    names.push(name)
  }
  self.skip(")")
  fty.params = params
  fty.param_names = names
  fty.is_variadic = variadic
  fty
}

///|
fn Parser::array_dimensions(self : Parser, ty : CType) -> CType {
  // "[" consumed
  while self.eq("static") ||
        self.eq("restrict") ||
        self.eq("const") ||
        self.eq("volatile") {
    let _ = self.next()
  }
  if self.consume("]") {
    let t = self.type_suffix(ty)
    return array_of(t, -1)
  }
  if self.eq("*") && self.peek(1).text == "]" {
    let _ = self.next()
    let _ = self.next()
    let t = self.type_suffix(ty)
    return array_of(t, -1)
  }
  let e = self.conditional()
  self.skip("]")
  let t = self.type_suffix(ty)
  add_type(e)
  match self.try_eval(e) {
    Some(v) =>
      if t.kind == TVLA {
        vla_of(t, e)
      } else {
        array_of(t, v.to_int())
      }
    None => vla_of(t, e)
  }
}

///|
fn Parser::type_suffix(self : Parser, ty : CType) -> CType {
  if self.consume("(") {
    return self.func_params(ty)
  }
  if self.consume("[") {
    return self.array_dimensions(ty)
  }
  ty
}

///|
fn Parser::pointers(self : Parser, ty0 : CType) -> CType {
  let mut ty = ty0
  while self.consume("*") {
    ty = pointer_to(ty)
    while true {
      if self.eq("const") || self.eq("volatile") || self.eq("_Atomic") {
        let t = self.next()
        if t.text == "const" {
          ty.is_const = true
        }
      } else if self.eq("restrict") {
        let _ = self.next()
        ty.is_restrict = true
      } else if self.eq("__attribute__") {
        self.attributes(None, None)
      } else if self.eq("__extension__") {
        let _ = self.next()
      } else {
        break
      }
    }
  }
  ty
}

///|
/// declarator = pointers ("(" declarator ")" | ident)? type-suffix
fn Parser::declarator(self : Parser, ty0 : CType) -> (CType, String, Token) {
  let mut ty = self.pointers(ty0)
  self.attributes(None, None)
  if self.eq("(") && !self.is_typename(self.peek(1)) && self.peek(1).text != ")" {
    let start = self.pos
    let _ = self.next()
    let mut depth = 1
    while depth > 0 {
      let t = self.next()
      if t.kind == KEOF {
        error_tok(t, "unbalanced parentheses in declarator")
      }
      if t.text == "(" {
        depth += 1
      } else if t.text == ")" {
        depth -= 1
      }
    }
    ty = self.type_suffix(ty)
    let end = self.pos
    self.pos = start + 1
    let (t2, name, ntok) = self.declarator(ty)
    self.skip(")")
    self.pos = end
    return (t2, name, ntok)
  }
  let ntok = self.tok()
  let mut name = ""
  if self.tok().kind == KIdent {
    name = self.next().text
  }
  self.attributes(None, None)
  ty = self.type_suffix(ty)
  (ty, name, ntok)
}

///|
fn Parser::typename(self : Parser) -> CType {
  let ty = self.declspec(None)
  let (t, _, _) = self.declarator(ty)
  self.attributes(None, None)
  t
}

///|
fn Parser::enum_specifier(self : Parser) -> CType {
  let ty = ty_enum()
  self.attributes(None, None)
  let mut tag = ""
  if self.tok().kind == KIdent {
    tag = self.next().text
  }
  if tag != "" && !self.eq("{") {
    match self.find_tag(tag) {
      Some(t) => return t
      None => {
        self.push_tag(tag, ty)
        return ty
      }
    }
  }
  self.skip("{")
  let mut val = 0L
  let mut first = true
  let mut has_neg = false
  let mut maxv = 0L
  let scs = []
  while !self.consume("}") {
    if !first {
      self.skip(",")
      if self.consume("}") {
        break
      }
    }
    first = false
    let name = self.next().text
    self.attributes(None, None)
    if self.consume("=") {
      val = self.const_expr()
    }
    let sc = self.push_scope(name)
    sc.enum_ty = Some(ty)
    sc.enum_val = val
    scs.push(sc)
    if val < 0L {
      has_neg = true
    }
    if val > maxv {
      maxv = val
    }
    val = val + 1L
  }
  if maxv > 0xffffffffL || (has_neg && maxv > 0x7fffffffL) {
    ty.size = 8
    ty.align = 8
    ty.kind = TLong
  } else if maxv > 0x7fffffffL && !has_neg {
    ty.is_unsigned = true
  }
  self.attributes(None, None)
  if tag != "" {
    self.push_tag(tag, ty)
  }
  ty
}

///|
fn Parser::static_assert(self : Parser) -> Unit {
  let t = self.next()
  self.skip("(")
  let v = self.const_expr()
  if self.consume(",") {
    while self.tok().kind == KStr {
      let _ = self.next()
    }
  }
  self.skip(")")
  self.skip(";")
  if v == 0L {
    error_tok(t, "static assertion failed")
  }
}

///|
fn Parser::struct_members(self : Parser, ty : CType) -> Unit {
  let mems : Array[Member] = []
  while !self.consume("}") {
    if self.eq("__lc_pragma_pack") {
      self.pack = self.next().ival.to_int()
      continue
    }
    if self.consume(";") {
      continue
    }
    if self.eq("_Static_assert") {
      self.static_assert()
      continue
    }
    let attr = new_attr()
    let basety = self.declspec(Some(attr))
    if (basety.kind == TStruct || basety.kind == TUnion) && self.consume(";") {
      mems.push({
        ty: basety,
        name: "",
        offset: 0,
        align: if attr.align > 0 {
          attr.align
        } else {
          basety.align
        },
        is_bitfield: false,
        bit_offset: 0,
        bit_width: 0,
      })
      continue
    }
    let mut first = true
    while !self.consume(";") {
      if !first {
        self.skip(",")
      }
      first = false
      let (mty0, name, _) = self.declarator(basety)
      let mattr = { ..attr, }
      self.attributes(Some(mattr), None)
      let mut mty = mty0
      if mattr.mode > 0 && mty.is_integer() {
        mty = int_of_mode(mattr.mode, mty.is_unsigned)
      }
      let m = {
        ty: mty,
        name,
        offset: 0,
        align: mty.align,
        is_bitfield: false,
        bit_offset: 0,
        bit_width: 0,
      }
      if self.consume(":") {
        m.is_bitfield = true
        m.bit_width = self.const_expr().to_int()
      }
      self.attributes(Some(mattr), None)
      if mattr.packed {
        m.align = 1
      }
      if mattr.align > 0 {
        m.align = mattr.align
      }
      mems.push(m)
    }
  }
  if mems.length() > 0 {
    let last = mems[mems.length() - 1]
    if last.ty.kind == TArray && last.ty.array_len < 0 {
      last.ty = array_of(last.ty.elem(), 0)
      ty.is_flexible = true
    } else if last.ty.kind == TArray && last.ty.array_len == 0 {
      ty.is_flexible = true
    }
  }
  ty.members = mems
}

///|
fn Parser::struct_union_decl(self : Parser, kind : TyKind) -> CType {
  let attr = new_attr()
  self.attributes(Some(attr), None)
  let mut tag = ""
  if self.tok().kind == KIdent {
    tag = self.next().text
  }
  self.attributes(Some(attr), None)
  if tag != "" && !self.eq("{") {
    match self.find_tag(tag) {
      Some(t) => return t
      None => {
        let t = new_type(kind, -1, 1)
        t.tag = tag
        self.push_tag(tag, t)
        return t
      }
    }
  }
  self.skip("{")
  let ty = new_type(kind, -1, 1)
  ty.tag = tag
  let outer_pack = self.pack
  self.struct_members(ty)
  self.attributes(Some(attr), None)
  let pk = outer_pack
  if attr.packed {
    ty.is_packed = true
    for m in ty.members {
      if m.align == m.ty.align {
        m.align = 1
      }
    }
  }
  if pk > 0 {
    for m in ty.members {
      m.align = m.align.min(pk)
    }
  }
  if kind == TStruct {
    layout_struct(ty)
    if field_reorder.val &&
      !attr.packed &&
      pk == 0 &&
      !self.tok().file.name.has_prefix("/usr/") {
      reorder_fields(ty)
    }
  } else {
    layout_union(ty)
  }
  if attr.align > 0 {
    ty.align = ty.align.max(attr.align)
    ty.size = align_to(ty.size, ty.align)
  }
  if tag != "" {
    match self.scopes[self.scopes.length() - 1].tags.get(tag) {
      Some(old) => {
        old.kind = ty.kind
        old.size = ty.size
        old.align = ty.align
        old.members = ty.members
        old.is_flexible = ty.is_flexible
        old.is_packed = ty.is_packed
        complete_copies_of(old)
        return old
      }
      None => self.push_tag(tag, ty)
    }
  }
  ty
}

///|
fn layout_struct(ty : CType) -> Unit {
  let mut bits = 0
  let mut maxalign = 1
  for m in ty.members {
    if m.is_bitfield && m.bit_width == 0 {
      bits = align_to(bits, m.ty.size * 8)
      // AAPCS64 (GCC, clang): a zero-width bit-field also raises the
      // struct's alignment to its declared type's; x86-64 SysV ignores it
      if is_a64() {
        maxalign = maxalign.max(m.align)
      }
      continue
    }
    if m.is_bitfield {
      let sz = m.ty.size
      if m.align >= sz {
        if bits / (sz * 8) != (bits + m.bit_width - 1) / (sz * 8) {
          bits = align_to(bits, sz * 8)
        }
        m.offset = bits / (sz * 8) * sz
        m.bit_offset = bits - m.offset * 8
      } else {
        // packed bitfield: byte-granular storage unit
        m.offset = bits / 8
        m.bit_offset = bits % 8
      }
      bits += m.bit_width
      maxalign = maxalign.max(m.align)
    } else {
      bits = align_to(bits, m.align * 8)
      m.offset = bits / 8
      bits += m.ty.size.max(0) * 8
      maxalign = maxalign.max(m.align)
    }
  }
  ty.align = maxalign
  ty.size = align_to((bits + 7) / 8, maxalign)
}

///|
fn layout_union(ty : CType) -> Unit {
  let mut size = 0
  let mut maxalign = 1
  for m in ty.members {
    m.offset = 0
    if m.is_bitfield {
      m.bit_offset = 0
      size = size.max((m.bit_width + 7) / 8)
    } else {
      size = size.max(m.ty.size)
    }
    maxalign = maxalign.max(m.align)
  }
  ty.align = maxalign
  ty.size = align_to(size, maxalign)
}

///|
fn get_struct_member(ty : CType, name : String) -> (Member, Array[Member])? {
  for m in ty.members {
    if m.name == "" && (m.ty.kind == TStruct || m.ty.kind == TUnion) {
      match get_struct_member(m.ty, name) {
        Some((mm, path)) => {
          let p = [m]
          p.append(path)
          return Some((mm, p))
        }
        None => ()
      }
      continue
    }
    if m.name == name {
      return Some((m, []))
    }
  }
  None
}

///|
/// Profile option opt.field-reorder: the program promises it never depends
/// on member layout (no offsetof games, no binary I/O of the struct, no
/// punning beyond the first member). Members keep their declaration order
/// (initializers stay positional) but get offsets assigned largest-alignment
/// first, removing padding. The first member stays at offset 0.
pub let field_reorder : Ref[Bool] = { val: false, }

///|
fn reorder_fields(ty : CType) -> Unit {
  let ms = ty.members
  if ms.length() < 3 {
    return
  }
  for m in ms {
    if m.is_bitfield ||
      (m.ty.kind == TArray && m.ty.array_len < 0) ||
      m.ty.size < 0 {
      return
    }
  }
  let idx = Array::makei(ms.length() - 1, i => i + 1)
  idx.sort_by((a, b) => {
    let c = ms[b].align - ms[a].align
    if c != 0 {
      c
    } else {
      a - b
    }
  })
  let mut off = ms[0].ty.size
  let mut maxalign = ms[0].align.max(1)
  for i in idx {
    let m = ms[i]
    off = align_to(off, m.align.max(1))
    m.offset = off
    off += m.ty.size
    maxalign = maxalign.max(m.align)
  }
  let size = align_to(off, maxalign)
  if size < ty.size {
    ty.size = size
  } else {
    // no gain: restore declaration-order layout
    layout_struct(ty)
  }
}
