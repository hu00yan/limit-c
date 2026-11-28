// Parser: initializers (designated, brace elision, strings) and their
// lowering to assignments (locals) or bytes + relocations (globals).

///|
fn new_initializer(ty : CType, tok : Token, is_flexible : Bool) -> Initializer {
  let init = {
    ty,
    tok,
    is_flexible: false,
    expr: None,
    children: [],
    mem: None,
    flex_len: 0,
  }
  match ty.kind {
    TArray =>
      if is_flexible && ty.array_len < 0 {
        init.is_flexible = true
      } else {
        for _ in 0..<ty.array_len.max(0) {
          init.children.push(new_initializer(ty.elem(), tok, false))
        }
      }
    TStruct | TUnion =>
      for i, m in ty.members {
        let last = i == ty.members.length() - 1
        if is_flexible && ty.is_flexible && last && m.ty.kind == TArray {
          init.children.push({
            ty: array_of(m.ty.elem(), -1),
            tok,
            is_flexible: true,
            expr: None,
            children: [],
            mem: None,
            flex_len: 0,
          })
        } else {
          init.children.push(new_initializer(m.ty, tok, false))
        }
      }
    _ => ()
  }
  init
}

///|
fn Parser::is_end(self : Parser) -> Bool {
  self.eq("}") || (self.eq(",") && self.peek(1).text == "}")
}

///|
fn Parser::consume_end(self : Parser) -> Bool {
  if self.consume("}") {
    return true
  }
  if self.eq(",") && self.peek(1).text == "}" {
    let _ = self.next()
    let _ = self.next()
    return true
  }
  false
}

///|
fn Parser::skip_excess_element(self : Parser) -> Unit {
  if self.consume("{") {
    let mut first = true
    while !self.consume_end() {
      if !first {
        self.skip(",")
      }
      first = false
      self.skip_excess_element()
    }
    return
  }
  let _ = self.assign()
}

///|
fn Parser::string_initializer(self : Parser, init : Initializer) -> Unit {
  let t = self.next()
  // adopt flexible length
  if init.is_flexible {
    let len = t.lit_ty.unwrap().array_len
    let ni = new_initializer(array_of(init.ty.elem(), len), t, false)
    init.children = ni.children
    init.is_flexible = false
    init.mem = None
    init.expr = None
    init.flex_len = len
  }
  let n = init.children.length().min(t.lit_ty.unwrap().array_len)
  for i in 0..<n {
    let v = if i < t.str_data.length() { t.str_data[i] } else { 0 }
    let num = new_node(NNum, t)
    num.ival = v.to_int64()
    num.ty = Some(ty_int())
    init.children[i].expr = Some(num)
  }
}

///|
fn Parser::count_array_init_elements(self : Parser, ty : CType) -> Int32 {
  let save = self.pos
  let dummy = new_initializer(ty.elem(), self.tok(), true)
  // A scalar element's initializer is one assignment-expression or one
  // braced list, so it ends at the first ',' or '}' outside brackets; only
  // the count is needed here (the real pass parses and diagnoses it), so
  // skip its tokens instead of parsing it twice.
  let scalar = ty.elem().is_scalar()
  let mut i = 0
  let mut max = 0
  let mut first = true
  while !self.consume_end() {
    if !first {
      self.skip(",")
    }
    first = false
    if self.eq("[") {
      let _ = self.next()
      i = self.const_expr().to_int()
      if self.consume("...") {
        i = self.const_expr().to_int()
      }
      self.skip("]")
      self.designation(dummy)
    } else if scalar {
      self.skip_scalar_initializer()
    } else {
      self.initializer2(dummy)
    }
    i += 1
    max = max.max(i)
  }
  self.pos = save
  max
}

///|
/// After a designator: further designators, optional '=', then a value.
fn Parser::designation(self : Parser, init : Initializer) -> Unit {
  if self.eq("[") && init.ty.kind == TArray {
    let _ = self.next()
    let b = self.const_expr().to_int()
    let mut e = b
    if self.consume("...") {
      e = self.const_expr().to_int()
    }
    self.skip("]")
    let save = self.pos
    let mut endpos = save
    for k in b..<=e {
      self.pos = save
      if k < init.children.length() {
        self.designation(init.children[k])
      } else {
        self.designation(new_initializer(init.ty.elem(), self.tok(), false))
      }
      endpos = self.pos
    }
    self.pos = endpos
    return
  }
  if self.eq(".") && (init.ty.kind == TStruct || init.ty.kind == TUnion) {
    let _ = self.next()
    let name = self.next().text
    let _ = self.member_designation(init, name)
    return
  }
  let _ = self.consume("=")
  self.initializer2(init)
}

///|
/// ".name" consumed; designate member `name` (possibly via anonymous members).
/// Returns the index of the top-level member that was initialised.
fn Parser::member_designation(
  self : Parser,
  init : Initializer,
  name : String,
) -> Int32 {
  for i, m in init.ty.members {
    if m.name == "" && (m.ty.kind == TStruct || m.ty.kind == TUnion) {
      if get_struct_member(m.ty, name) is Some(_) {
        if init.ty.kind == TUnion {
          init.mem = Some(m)
        }
        let _ = self.member_designation(init.children[i], name)
        return i
      }
      continue
    }
    if m.name == name {
      if init.ty.kind == TUnion {
        init.mem = Some(m)
      }
      self.designation(init.children[i])
      return i
    }
  }
  error_tok(self.tok(), "struct has no member named '\{name}'")
  0
}

///|
fn Parser::array_initializer1(self : Parser, init : Initializer) -> Unit {
  self.skip("{")
  if init.is_flexible {
    let len = self.count_array_init_elements(init.ty)
    let ni = new_initializer(array_of(init.ty.elem(), len), init.tok, false)
    init.children = ni.children
    init.is_flexible = false
    init.flex_len = len
  }
  let mut i = 0
  let mut first = true
  while !self.consume_end() {
    if !first {
      self.skip(",")
    }
    first = false
    if self.eq("[") {
      let save = self.pos
      let _ = self.next()
      let _ = self.const_expr()
      let mut e = 0
      self.pos = save + 1
      let b = self.const_expr().to_int()
      e = b
      if self.consume("...") {
        e = self.const_expr().to_int()
      }
      self.pos = save
      self.designation(init)
      i = e + 1
      continue
    }
    if i < init.children.length() {
      self.initializer2(init.children[i])
    } else {
      self.skip_excess_element()
    }
    i += 1
  }
}

///|
fn Parser::array_initializer2(self : Parser, init : Initializer) -> Unit {
  // brace elision: consume as many elements as fit
  if init.is_flexible {
    let len = self.count_array_init_elements(init.ty)
    let ni = new_initializer(array_of(init.ty.elem(), len), init.tok, false)
    init.children = ni.children
    init.is_flexible = false
    init.flex_len = len
  }
  let mut i = 0
  while i < init.children.length() && !self.is_end() {
    if i > 0 {
      if !self.eq(",") {
        return
      }
      let save = self.pos
      let _ = self.next()
      if self.eq("[") || self.eq(".") || self.eq("}") {
        self.pos = save
        return
      }
    }
    self.initializer2(init.children[i])
    i += 1
  }
}

///|
fn Parser::struct_initializer1(self : Parser, init : Initializer) -> Unit {
  self.skip("{")
  let mut i = 0
  let mut first = true
  while !self.consume_end() {
    if !first {
      self.skip(",")
    }
    first = false
    if self.eq(".") {
      let _ = self.next()
      let name = self.next().text
      i = self.member_designation(init, name) + 1
      continue
    }
    if i < init.children.length() {
      self.initializer2(init.children[i])
    } else {
      self.skip_excess_element()
    }
    i += 1
  }
}

///|
fn Parser::struct_initializer2(self : Parser, init : Initializer) -> Unit {
  let mut i = 0
  while i < init.children.length() && !self.is_end() {
    if i > 0 {
      if !self.eq(",") {
        return
      }
      let save = self.pos
      let _ = self.next()
      if self.eq("[") || self.eq(".") || self.eq("}") {
        self.pos = save
        return
      }
    }
    self.initializer2(init.children[i])
    i += 1
  }
}

///|
fn Parser::union_initializer(self : Parser, init : Initializer) -> Unit {
  if init.ty.members.length() == 0 {
    if self.eq("{") {
      self.skip_excess_element()
    }
    return
  }
  if self.eq("{") && self.peek(1).text == "." {
    let _ = self.next()
    let mut first = true
    while !self.consume_end() {
      if !first {
        self.skip(",")
      }
      first = false
      let _ = self.next()
      let name = self.next().text
      let _ = self.member_designation(init, name)
    }
    return
  }
  init.mem = Some(init.ty.members[0])
  if self.consume("{") {
    if !self.eq("}") {
      self.initializer2(init.children[0])
    }
    while !self.consume_end() {
      self.skip(",")
      self.skip_excess_element()
    }
  } else {
    self.initializer2(init.children[0])
  }
}

///|
fn Parser::initializer2(self : Parser, init : Initializer) -> Unit {
  let ty = init.ty
  if ty.kind == TArray && ty.elem().is_integer() {
    if self.tok().kind == KStr {
      self.string_initializer(init)
      return
    }
    if self.eq("{") && self.peek(1).kind == KStr && self.peek(2).text == "}" {
      let _ = self.next()
      self.string_initializer(init)
      self.skip("}")
      return
    }
    if self.eq("{") &&
      self.peek(1).kind == KStr &&
      self.peek(2).text == "," &&
      self.peek(3).text == "}" {
      let _ = self.next()
      self.string_initializer(init)
      let _ = self.next()
      self.skip("}")
      return
    }
  }
  if ty.kind == TArray {
    if self.eq("{") {
      self.array_initializer1(init)
    } else {
      self.array_initializer2(init)
    }
    return
  }
  if ty.kind == TStruct || ty.kind == TUnion {
    if self.eq("{") {
      if ty.kind == TStruct {
        self.struct_initializer1(init)
      } else {
        self.union_initializer(init)
      }
      return
    }
    let save = self.pos
    let e = self.assign()
    add_type(e)
    if e.t().kind == ty.kind {
      init.expr = Some(e)
      return
    }
    self.pos = save
    if ty.kind == TStruct {
      self.struct_initializer2(init)
    } else {
      self.union_initializer(init)
    }
    return
  }
  if self.consume("{") {
    if self.consume_end() {
      let z = new_node(NNum, self.tok())
      z.ty = Some(ty_int())
      init.expr = Some(z)
      return
    }
    self.initializer2(init)
    while !self.consume_end() {
      self.skip(",")
      self.skip_excess_element()
    }
    return
  }
  init.expr = Some(self.assign())
}

///|
fn Parser::initializer(self : Parser, ty : CType) -> (Initializer, CType) {
  let init = new_initializer(ty, self.tok(), true)
  if init.is_flexible {
    // incomplete array at top level
    if self.tok().kind == KStr ||
      (self.eq("{") && self.peek(1).kind == KStr && ty.elem().is_integer()) {
      self.initializer2(init)
    } else if self.eq("{") {
      self.array_initializer1(init)
    } else {
      error_tok(self.tok(), "invalid initializer for array of unknown size")
    }
    let nty = array_of(ty.elem(), init.flex_len)
    return (init, nty)
  }
  self.initializer2(init)
  if (ty.kind == TStruct || ty.kind == TUnion) && ty.is_flexible {
    let last = init.children[init.children.length() - 1]
    if last.flex_len > 0 {
      let nty = ty.copy()
      nty.origin = None
      let ms = nty.members.copy()
      let lm = ms[ms.length() - 1]
      let newm = { ..lm, ty: array_of(lm.ty.elem(), last.flex_len), }
      ms[ms.length() - 1] = newm
      nty.members = ms
      nty.size = (newm.offset + newm.ty.size).max(ty.size)
      return (init, nty)
    }
  }
  (init, ty)
}

///|
fn init_desg_expr(
  path : Array[(Int32, Member?)],
  base : Node,
  tok : Token,
) -> Node {
  let mut n = base
  for step in path {
    match step.1 {
      Some(m) => n = struct_ref_member(n, m, tok)
      None => {
        let idx = new_node(NNum, tok)
        idx.ival = step.0.to_int64()
        idx.ty = Some(ty_long())
        n = new_deref(new_add(n, idx, tok), tok)
      }
    }
  }
  n
}

///|
fn struct_ref_member(lhs : Node, m : Member, tok : Token) -> Node {
  let n = new_node(NMember, tok)
  n.lhs = Some(lhs)
  n.member = Some(m)
  n
}

///|
fn create_lvar_init(
  init : Initializer,
  ty : CType,
  path : Array[(Int32, Member?)],
  base : Node,
  tok : Token,
) -> Node {
  if ty.kind == TArray && init.expr is None {
    let mut node = new_node(NNullExpr, tok)
    for i in 0..<ty.array_len.max(0) {
      if i >= init.children.length() {
        break
      }
      let p = path.copy()
      p.push((i, None))
      let rhs = create_lvar_init(init.children[i], ty.elem(), p, base, tok)
      node = new_binary(NComma, node, rhs, tok)
    }
    return node
  }
  if ty.kind == TStruct && init.expr is None {
    let mut node = new_node(NNullExpr, tok)
    for i, m in ty.members {
      if i >= init.children.length() {
        break
      }
      let p = path.copy()
      p.push((0, Some(m)))
      let rhs = create_lvar_init(init.children[i], m.ty, p, base, tok)
      node = new_binary(NComma, node, rhs, tok)
    }
    return node
  }
  if ty.kind == TUnion && init.expr is None {
    let m = match init.mem {
      Some(m) => m
      None => return new_node(NNullExpr, tok)
    }
    let mut idx = 0
    for i, mm in ty.members {
      if physical_equal(mm, m) {
        idx = i
      }
    }
    let p = path.copy()
    p.push((0, Some(m)))
    return create_lvar_init(init.children[idx], m.ty, p, base, tok)
  }
  match init.expr {
    None => new_node(NNullExpr, tok)
    Some(e) => new_binary(NAssign, init_desg_expr(path, base, tok), e, tok)
  }
}

///|
fn Parser::lvar_initializer(self : Parser, v : Obj, tok : Token) -> Node {
  let (init, ty) = self.initializer(v.ty)
  v.ty = ty
  let base = new_var_node(v, tok)
  let lhs = new_node(NMemzero, tok)
  lhs.obj = Some(v)
  let rhs = create_lvar_init(init, ty, [], base, tok)
  new_binary(NComma, lhs, rhs, tok)
}

///|
fn write_buf(
  buf : FixedArray[Byte],
  off : Int32,
  v : Int64,
  size : Int32,
) -> Unit {
  for k in 0..<size {
    if off + k >= 0 && off + k < buf.length() {
      buf[off + k] = ((v >> (8 * k)) & 0xFFL).to_byte()
    }
  }
}

///|
fn Parser::write_gvar_data(
  self : Parser,
  rels : Array[Relocation],
  init : Initializer,
  ty : CType,
  buf : FixedArray[Byte],
  offset : Int32,
) -> Unit {
  if ty.kind == TArray && init.expr is None {
    let sz = ty.elem().size
    for i in 0..<ty.array_len.max(0) {
      if i < init.children.length() {
        self.write_gvar_data(
          rels,
          init.children[i],
          ty.elem(),
          buf,
          offset + sz * i,
        )
      }
    }
    return
  }
  if ty.kind == TStruct && init.expr is None {
    for i, m in ty.members {
      if i >= init.children.length() {
        break
      }
      let child = init.children[i]
      if m.is_bitfield {
        match child.expr {
          Some(e) => {
            add_type(e)
            let v = self.eval(e)
            let nbytes = (m.bit_offset + m.bit_width + 7) / 8
            let mut old = 0L
            for k in 0..<nbytes {
              if offset + m.offset + k < buf.length() {
                old = old | (buf[offset + m.offset + k].to_int64() << (8 * k))
              }
            }
            let mask = if m.bit_width >= 64 {
              -1L
            } else {
              (1L << m.bit_width) - 1L
            }
            let nv = old | ((v & mask) << m.bit_offset)
            write_buf(buf, offset + m.offset, nv, nbytes)
          }
          None => ()
        }
      } else {
        self.write_gvar_data(rels, child, m.ty, buf, offset + m.offset)
      }
    }
    return
  }
  if ty.kind == TUnion && init.expr is None {
    match init.mem {
      Some(m) =>
        for i, mm in ty.members {
          if physical_equal(mm, m) && i < init.children.length() {
            self.write_gvar_data(rels, init.children[i], m.ty, buf, offset)
          }
        }
      None => ()
    }
    return
  }
  match init.expr {
    None => ()
    Some(e) => {
      add_type(e)
      if ty.kind == TStruct || ty.kind == TUnion || ty.kind == TArray {
        match const_struct_source(e) {
          Some(src) => {
            for k in 0..<ty.size {
              if k < src.init_data.length() && offset + k < buf.length() {
                buf[offset + k] = src.init_data[k]
              }
            }
            for r in src.rels {
              rels.push({
                offset: offset + r.offset,
                label: r.label,
                addend: r.addend,
              })
            }
          }
          None => error_tok(e.tok, "initializer element is not constant")
        }
        return
      }
      if ty.kind == TFloat {
        let f = self.eval_double(e)
        let bits = Float::from_double(f).reinterpret_as_int().to_int64()
        write_buf(buf, offset, bits, 4)
        return
      }
      if ty.kind == TDouble {
        write_buf(buf, offset, self.eval_double(e).reinterpret_as_int64(), 8)
        return
      }
      if ty.kind == TLDouble {
        let (lo, hi) = match ldouble_node_words(e) {
          Some(w) => w
          None => ldouble_words(self.eval_double(e))
        }
        write_buf(buf, offset, lo, 8)
        write_buf(buf, offset + 8, hi, 8)
        return
      }
      let (v, label) = self.eval2(e)
      match label {
        None => {
          let v2 = if ty.kind == TBool {
            if v != 0L {
              1L
            } else {
              0L
            }
          } else {
            v
          }
          write_buf(buf, offset, v2, ty.size)
        }
        Some(l) => rels.push({ offset, label: l, addend: v, })
      }
    }
  }
}

///|
fn const_struct_source(e : Node) -> Obj? {
  match e.kind {
    NVar => {
      let v = e.obj.unwrap()
      if !v.is_local && v.has_init {
        Some(v)
      } else {
        None
      }
    }
    NCast => const_struct_source(e.l())
    NComma => const_struct_source(e.r())
    _ => None
  }
}

///|
/// Convert a double to x87 80-bit extended: (mantissa, sign|exponent).
pub fn double_to_x87(f : Double) -> (Int64, Int64) {
  let bits = f.reinterpret_as_int64()
  let sign = (bits >> 63) & 1L
  let exp = ((bits >> 52) & 0x7FFL).to_int()
  let mant = bits & 0xFFFFFFFFFFFFFL
  if exp == 0 && mant == 0L {
    return (0L, sign << 15)
  }
  if exp == 0x7FF {
    return ((1L << 63) | (mant << 11), (sign << 15) | 0x7FFFL)
  }
  if exp == 0 {
    let mut m = mant
    let mut e = -1022
    while (m & (1L << 52)) == 0L {
      m = m << 1
      e -= 1
    }
    return (m << 11, (sign << 15) | (e + 16383).to_int64())
  }
  ((1L << 63) | (mant << 11), (sign << 15) | (exp - 1023 + 16383).to_int64())
}

///|
/// IEEE binary128 (AArch64 long double) of a double: (low, high) 64-bit words.
pub fn double_to_quad(f : Double) -> (Int64, Int64) {
  let bits = f.reinterpret_as_int64()
  let sign = (bits >> 63) & 1L
  let exp = ((bits >> 52) & 0x7FFL).to_int()
  let mant = bits & 0xFFFFFFFFFFFFFL
  let (e, m) = if exp == 0 && mant == 0L {
    (0, 0L)
  } else if exp == 0x7FF {
    (0x7FFF, mant)
  } else if exp == 0 {
    // double subnormal: normal in binary128
    let mut m = mant
    let mut e = -1022
    while (m & (1L << 52)) == 0L {
      m = m << 1
      e -= 1
    }
    (e + 16383, m & 0xFFFFFFFFFFFFFL)
  } else {
    (exp - 1023 + 16383, mant)
  }
  // 52-bit fraction -> top of the 112-bit fraction
  ((m & 0xFL) << 60, (sign << 63) | (e.to_int64() << 48) | (m >> 4))
}

///|
/// Memory image of a long double constant for the target: (low, high).
fn ldouble_words(f : Double) -> (Int64, Int64) {
  if is_a64() {
    double_to_quad(f)
  } else {
    double_to_x87(f)
  }
}

///|
fn Parser::gvar_initializer(self : Parser, v : Obj) -> Unit {
  let (init, ty) = self.initializer(v.ty)
  v.ty = ty
  let buf = FixedArray::make(ty.size.max(0), b'\x00')
  let rels = []
  self.write_gvar_data(rels, init, ty, buf, 0)
  v.init_data = Bytes::from_fixedarray(buf)
  v.rels = rels
  v.has_init = true
}

///|
/// Skip one scalar initializer: tokens up to the next top-level ',' or '}'.
fn Parser::skip_scalar_initializer(self : Parser) -> Unit {
  let mut depth = 0
  while true {
    let t = self.tok()
    if t.kind == KEOF {
      return
    }
    if t.kind == KPunct {
      match t.text {
        "(" | "[" | "{" => depth += 1
        ")" | "]" | "}" => {
          if depth == 0 {
            return
          }
          depth -= 1
        }
        "," => if depth == 0 { return }
        _ => ()
      }
    }
    let _ = self.next()
  }
}
