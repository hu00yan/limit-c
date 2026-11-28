// Expression code generation.

///|
fn IRGen::local_addr(self : IRGen, o : Obj) -> String {
  match self.local_names.get(o.llname) {
    Some(a) => a
    None => self.lname(o)
  }
}

///|
fn IRGen::var_addr(self : IRGen, o : Obj) -> String {
  if o.is_local {
    self.local_addr(o)
  } else {
    self.gname(o)
  }
}

///|
fn lval_align(n : Node) -> Int32 {
  match n.kind {
    NMember => {
      let m = n.member.unwrap()
      let base = lval_align(n.l())
      let a = if m.align > 0 { m.align } else { m.ty.align }
      a.min(base.max(1)).max(1)
    }
    NVar => {
      let o = n.obj.unwrap()
      o.align.max(1)
    }
    _ => n.t().align.max(1)
  }
}

///|
fn IRGen::load(
  self : IRGen,
  addr : String,
  ty : CType,
  align : Int32,
  lv? : Node,
) -> String {
  let v = self.fresh()
  let vol = if ty.is_volatile { "volatile " } else { "" }
  self.emit(
    "\{v} = load \{vol}\{ty.llty()}, ptr \{addr}, align \{align.max(1)}\{self.tbaa(ty, lv)}",
  )
  v
}

///|
/// Scalar type-based alias tag (clang-compatible type names). Accesses that
/// go through a union member get no tag (type punning via unions is allowed).
fn IRGen::tbaa(self : IRGen, ty : CType, lv : Node?) -> String {
  if !self.opts.strict_aliasing && !self.cur_restricted() {
    return ""
  }
  let n = match lv {
    Some(n) => n
    None => return ""
  }
  if via_union(n) {
    return ""
  }
  let k = match ty.kind {
    TChar | TBool => 0
    TShort => 1
    TInt | TEnum => 2
    TLong => 3
    TFloat => 4
    TDouble => 5
    TLDouble => 6
    TPtr => 7
    _ => return ""
  }
  ", !tbaa !\{30 + k}"
}

///|
fn via_union(n : Node) -> Bool {
  match n.kind {
    NMember =>
      match n.l().ty {
        Some(t) => t.kind == TUnion || via_union(n.l())
        None => true
      }
    NVar | NDeref => false
    NCast => via_union(n.l())
    _ => true
  }
}

///|
fn IRGen::store(
  self : IRGen,
  v : String,
  addr : String,
  ty : CType,
  align : Int32,
  lv? : Node,
) -> Unit {
  let vol = if ty.is_volatile { "volatile " } else { "" }
  self.emit(
    "store \{vol}\{ty.llty()} \{v}, ptr \{addr}, align \{align.max(1)}\{self.tbaa(ty, lv)}",
  )
}

///|
fn IRGen::gep(self : IRGen, base : String, off : String) -> String {
  if off == "0" {
    return base
  }
  let v = self.fresh()
  self.emit("\{v} = getelementptr inbounds i8, ptr \{base}, i64 \{off}")
  v
}

///|
fn IRGen::gep_raw(self : IRGen, base : String, off : String) -> String {
  let v = self.fresh()
  self.emit("\{v} = getelementptr i8, ptr \{base}, i64 \{off}")
  v
}

///|
fn IRGen::addr(self : IRGen, n : Node) -> String {
  match n.kind {
    NVar => {
      let o = n.obj.unwrap()
      if o.ty.kind == TVLA && o.is_local {
        return self.load(self.local_addr(o), ty_ulong_ptr(), 8)
      }
      self.var_addr(o)
    }
    NVlaPtr => self.var_addr(n.obj.unwrap())
    NDeref => self.expr(n.l())
    NMember => {
      if self.gsoa.length() > 0 {
        match gsoa_match(n, self.gsoa) {
          Some((c, off, idx)) => {
            let (sfx, stride, inoff) = c.place[off]
            let arr = "@" + quote_name(c.obj.llname + sfx)
            let base = if inoff == 0 {
              arr
            } else {
              self.gep(arr, inoff.to_string())
            }
            match idx {
              None => return base
              Some(ix) => {
                let iv = self.cast_val(self.expr(ix), ix.t(), ty_long())
                let o = self.fresh()
                self.emit("\{o} = mul nsw i64 \{iv}, \{stride}")
                return self.gep(base, o)
              }
            }
          }
          None => ()
        }
      }
      if self.soa_params.length() > 0 {
        match soa_match(n, self.soa_params) {
          Some((o, m, idx)) => {
            let slot = self.soa_slots[o.llname + "/" + m.name]
            let base = self.load(slot, ty_ulong_ptr(), 8)
            match idx {
              None => return base
              Some(ix) => {
                let iv = self.cast_val(self.expr(ix), ix.t(), ty_long())
                let off = self.fresh()
                self.emit("\{off} = mul nsw i64 \{iv}, \{m.ty.size}")
                return self.gep(base, off)
              }
            }
          }
          None => ()
        }
      }
      let base = self.addr(n.l())
      self.gep(base, n.member.unwrap().offset.to_string())
    }
    NComma => {
      let _ = self.expr(n.l())
      self.addr(n.r())
    }
    NFuncall | NAssign | NCond | NStmtExpr | NBuiltin =>
      if n.t().is_aggregate() {
        self.expr(n)
      } else {
        let v = self.expr(n)
        let t = self.alloca_tmp(n.t())
        self.store(v, t, n.t(), n.t().align)
        t
      }
    NCast => self.addr(n.l())
    _ => {
      error_tok(n.tok, "not an lvalue")
      "null"
    }
  }
}

///|
fn IRGen::cur_restricted(self : IRGen) -> Bool {
  match self.cur_fn {
    Some(f) => f.is_restricted
    None => false
  }
}

///|
fn ty_ulong_ptr() -> CType {
  pointer_to(ty_void())
}

///|
fn IRGen::load_bitfield(
  self : IRGen,
  addr : String,
  m : Member,
  align : Int32,
) -> String {
  let st = m.ty
  let bits = st.size * 8
  let lt = "i\{bits}"
  let raw = self.fresh()
  self.emit(
    "\{raw} = load \{lt}, ptr \{addr}, align \{align.min(st.align).max(1)}",
  )
  let shl = bits - m.bit_width - m.bit_offset
  let sh = bits - m.bit_width
  let a = self.fresh()
  self.emit("\{a} = shl \{lt} \{raw}, \{shl}")
  let b = self.fresh()
  let op = if st.is_unsigned || st.kind == TBool { "lshr" } else { "ashr" }
  self.emit("\{b} = \{op} \{lt} \{a}, \{sh}")
  if st.llty() != lt {
    return self.cast_val(b, ty_of_bits(bits, true), st)
  }
  b
}

///|
fn ty_of_bits(bits : Int32, unsigned : Bool) -> CType {
  let t = match bits {
    8 => ty_char()
    16 => ty_short()
    32 => ty_int()
    64 => ty_long()
    _ => new_type(TInt128, 16, 16)
  }
  let t2 = t.copy()
  t2.is_unsigned = unsigned
  t2
}

///|
fn IRGen::store_bitfield(
  self : IRGen,
  addr : String,
  m : Member,
  v : String,
  align : Int32,
) -> String {
  let st = m.ty
  let bits = st.size * 8
  let lt = "i\{bits}"
  let iv = if st.llty() != lt {
    self.cast_val(v, st, ty_of_bits(bits, true))
  } else {
    v
  }
  let al = align.min(st.align).max(1)
  let raw = self.fresh()
  self.emit("\{raw} = load \{lt}, ptr \{addr}, align \{al}")
  let mask = if m.bit_width >= 64 { -1L } else { (1L << m.bit_width) - 1L }
  let maskt = mask_str(mask, m.bit_offset, bits)
  let inv = mask_str_inv(mask, m.bit_offset, bits)
  let a = self.fresh()
  self.emit("\{a} = shl \{lt} \{iv}, \{m.bit_offset}")
  let b = self.fresh()
  self.emit("\{b} = and \{lt} \{a}, \{maskt}")
  let c = self.fresh()
  self.emit("\{c} = and \{lt} \{raw}, \{inv}")
  let d = self.fresh()
  self.emit("\{d} = or \{lt} \{b}, \{c}")
  self.emit("store \{lt} \{d}, ptr \{addr}, align \{al}")
  // value of the assignment: the stored field, re-extended
  let shl = bits - m.bit_width
  let e = self.fresh()
  self.emit("\{e} = shl \{lt} \{iv}, \{shl}")
  let f = self.fresh()
  let op = if st.is_unsigned || st.kind == TBool { "lshr" } else { "ashr" }
  self.emit("\{f} = \{op} \{lt} \{e}, \{shl}")
  if st.llty() != lt {
    return self.cast_val(f, ty_of_bits(bits, true), st)
  }
  f
}

///|
fn mask_str(mask : Int64, off : Int32, bits : Int32) -> String {
  if bits == 128 {
    // compute in two halves using a decimal-free hex constant is awkward;
    // fall back to shl in i128 via constant expression
    return "shl (i128 \{mask}, i128 \{off})"
  }
  let m = mask << off
  trunc_signed(m, bits).to_string()
}

///|
fn mask_str_inv(mask : Int64, off : Int32, bits : Int32) -> String {
  if bits == 128 {
    return "xor (i128 shl (i128 \{mask}, i128 \{off}), i128 -1)"
  }
  let m = (mask << off).lnot()
  trunc_signed(m, bits).to_string()
}

///|
fn trunc_signed(v : Int64, bits : Int32) -> Int64 {
  if bits >= 64 {
    v
  } else {
    v << (64 - bits) >> (64 - bits)
  }
}

///|
fn IRGen::cast_val(
  self : IRGen,
  v : String,
  from : CType,
  to : CType,
) -> String {
  if to.kind == TVoid {
    return ""
  }
  let fk = from.kind
  if to.kind == TBool {
    if fk == TBool {
      return v
    }
    let c = self.to_i1(v, from)
    let r = self.fresh()
    self.emit("\{r} = zext i1 \{c} to i8")
    return r
  }
  if to.kind == TStruct || to.kind == TUnion || fk == TStruct || fk == TUnion {
    return v
  }
  let fptr = fk == TPtr || fk == TArray || fk == TFunc || fk == TVLA
  let tptr = to.kind == TPtr ||
    to.kind == TFunc ||
    to.kind == TVLA ||
    to.kind == TArray
  if fptr && tptr {
    return v
  }
  if fptr {
    if to.is_flonum() {
      let i = self.fresh()
      self.emit("\{i} = ptrtoint ptr \{v} to i64")
      let r = self.fresh()
      self.emit("\{r} = uitofp i64 \{i} to \{to.llty()}")
      return r
    }
    let r = self.fresh()
    self.emit("\{r} = ptrtoint ptr \{v} to \{to.llty()}")
    return r
  }
  if tptr {
    if from.is_flonum() {
      let i = self.fresh()
      self.emit("\{i} = fptoui \{from.llty()} \{v} to i64")
      let r = self.fresh()
      self.emit("\{r} = inttoptr i64 \{i} to ptr")
      return r
    }
    let r = self.fresh()
    self.emit("\{r} = inttoptr \{from.llty()} \{v} to ptr")
    return r
  }
  if from.is_integer() && to.is_integer() {
    let fb = from.bits()
    let tb = to.bits()
    if fb == tb {
      return v
    }
    let r = self.fresh()
    if fb > tb {
      self.emit("\{r} = trunc \{from.llty()} \{v} to \{to.llty()}")
    } else if from.is_unsigned || fk == TBool {
      self.emit("\{r} = zext \{from.llty()} \{v} to \{to.llty()}")
    } else {
      self.emit("\{r} = sext \{from.llty()} \{v} to \{to.llty()}")
    }
    return r
  }
  if from.is_integer() && to.is_flonum() {
    let r = self.fresh()
    let op = if from.is_unsigned || fk == TBool { "uitofp" } else { "sitofp" }
    self.emit("\{r} = \{op} \{from.llty()} \{v} to \{to.llty()}")
    return r
  }
  if from.is_flonum() && to.is_integer() {
    let r = self.fresh()
    let op = if to.is_unsigned { "fptoui" } else { "fptosi" }
    self.emit("\{r} = \{op} \{from.llty()} \{v} to \{to.llty()}")
    return r
  }
  if from.is_flonum() && to.is_flonum() {
    if from.kind == to.kind {
      return v
    }
    let r = self.fresh()
    let op = if fl_rank(from) < fl_rank(to) { "fpext" } else { "fptrunc" }
    self.emit("\{r} = \{op} \{from.llty()} \{v} to \{to.llty()}")
    return r
  }
  v
}

///|
fn fl_rank(t : CType) -> Int32 {
  match t.kind {
    TFloat => 0
    TDouble => 1
    _ => 2
  }
}

///|
fn IRGen::to_i1(self : IRGen, v : String, ty : CType) -> String {
  let r = self.fresh()
  match ty.kind {
    TFloat | TDouble | TLDouble =>
      self.emit("\{r} = fcmp une \{ty.llty()} \{v}, \{float_const(ty, 0.0)}")
    TPtr | TArray | TFunc | TVLA => self.emit("\{r} = icmp ne ptr \{v}, null")
    _ => self.emit("\{r} = icmp ne \{ty.llty()} \{v}, 0")
  }
  r
}

///|
fn IRGen::cond(self : IRGen, n : Node) -> String {
  match n.kind {
    NEq | NNe | NLt | NLe => self.compare(n)
    NNot => {
      let c = self.cond(n.l())
      let r = self.fresh()
      self.emit("\{r} = xor i1 \{c}, true")
      r
    }
    _ => {
      let v = self.expr(n)
      self.to_i1(v, n.t())
    }
  }
}

///|
fn IRGen::compare(self : IRGen, n : Node) -> String {
  let lt = n.l().t()
  let a = self.expr(n.l())
  let b0 = self.expr(n.r())
  let b = self.cast_val(b0, n.r().t(), lt)
  let r = self.fresh()
  if lt.is_flonum() {
    let op = match n.kind {
      NEq => "oeq"
      NNe => "une"
      NLt => "olt"
      _ => "ole"
    }
    self.emit("\{r} = fcmp \{op} \{lt.llty()} \{a}, \{b}")
  } else {
    let uns = lt.is_unsigned ||
      lt.is_ptr_like() ||
      lt.kind == TFunc ||
      lt.kind == TBool
    let op = match n.kind {
      NEq => "eq"
      NNe => "ne"
      NLt => if uns { "ult" } else { "slt" }
      _ => if uns { "ule" } else { "sle" }
    }
    let ty = if lt.is_ptr_like() || lt.kind == TFunc {
      "ptr"
    } else {
      lt.llty()
    }
    self.emit("\{r} = icmp \{op} \{ty} \{a}, \{b}")
  }
  r
}

///|
fn IRGen::i1_to(self : IRGen, c : String, ty : CType) -> String {
  let r = self.fresh()
  self.emit("\{r} = zext i1 \{c} to \{ty.llty()}")
  r
}

///|
fn IRGen::num(self : IRGen, n : Node) -> String {
  ignore(self)
  let t = n.t()
  if t.is_flonum() {
    match (t.kind, ldouble_node_words(n)) {
      (TLDouble, Some((lo, hi))) =>
        if is_a64() {
          "0xL" + hex64(lo) + hex64(hi)
        } else {
          "0xK" + hex16(hi) + hex64(lo)
        }
      _ => float_const(t, n.fval)
    }
  } else if t.kind == TPtr {
    if n.ival == 0L {
      "null"
    } else {
      "inttoptr (i64 \{n.ival} to ptr)"
    }
  } else if t.kind == TInt128 {
    // ival holds the low 64 bits sign-extended
    n.ival.to_string()
  } else {
    trunc_signed(n.ival, t.bits()).to_string()
  }
}

///|
fn IRGen::expr(self : IRGen, n : Node) -> String {
  self.at(n.tok)
  let t = match n.ty {
    Some(t) => t
    None => {
      if n.kind != NMemzero && n.kind != NNullExpr {
        add_type(n)
      }
      n.ty.unwrap_or(ty_void())
    }
  }
  match n.kind {
    NNullExpr => ""
    NNum => self.num(n)
    NVar | NMember | NDeref | NVlaPtr => {
      if n.kind == NVar {
        match n.obj {
          Some(o) => if o.ty.kind == TFunc { return self.gname(o) }
          None => ()
        }
      }
      if n.kind == NVlaPtr {
        return self.addr(n)
      }
      let a = self.addr(n)
      if t.kind == TArray ||
        t.kind == TStruct ||
        t.kind == TUnion ||
        t.kind == TFunc ||
        t.kind == TVLA {
        return a
      }
      if n.kind == NMember && n.member.unwrap().is_bitfield {
        return self.load_bitfield(a, n.member.unwrap(), lval_align(n))
      }
      self.load(a, t, lval_align(n), lv=n)
    }
    NAddr => self.addr(n.l())
    NAssign => {
      let l = n.l()
      if t.is_aggregate() {
        let dst = self.addr(l)
        let src = self.expr(n.r())
        self.memcpy(dst, src, t.size, t.align)
        return dst
      }
      if l.kind == NMember && l.member.unwrap().is_bitfield {
        let a = self.addr(l)
        let v = self.cast_val(self.expr(n.r()), n.r().t(), t)
        return self.store_bitfield(a, l.member.unwrap(), v, lval_align(l))
      }
      let a = self.addr(l)
      let v = self.cast_val(self.expr(n.r()), n.r().t(), t)
      self.store(v, a, t, lval_align(l), lv=l)
      v
    }
    NComma => {
      let _ = self.expr(n.l())
      self.expr(n.r())
    }
    NCast => {
      let v = self.expr(n.l())
      self.cast_val(v, n.l().t(), t)
    }
    NMemzero => {
      let o = n.obj.unwrap()
      self.memset0(self.var_addr(o), o.ty.size.max(0).to_string())
      ""
    }
    NNeg => {
      let v = self.expr(n.l())
      let r = self.fresh()
      if t.is_flonum() {
        self.emit("\{r} = fneg \{t.llty()} \{v}")
      } else {
        self.emit("\{r} = sub \{t.llty()} 0, \{v}")
      }
      r
    }
    NBitNot => {
      let v = self.expr(n.l())
      let r = self.fresh()
      self.emit("\{r} = xor \{t.llty()} \{v}, -1")
      r
    }
    NNot => {
      let c = self.cond(n.l())
      let r = self.fresh()
      self.emit("\{r} = xor i1 \{c}, true")
      self.i1_to(r, t)
    }
    NEq | NNe | NLt | NLe => self.i1_to(self.compare(n), t)
    NLogAnd | NLogOr => {
      let is_and = n.kind == NLogAnd
      let c1 = self.cond(n.l())
      let b1 = self.cur_block
      let rhs = self.fresh_label("land.rhs")
      let end = self.fresh_label("land.end")
      if is_and {
        self.emit_term("br i1 \{c1}, label %\{rhs}, label %\{end}")
      } else {
        self.emit_term("br i1 \{c1}, label %\{end}, label %\{rhs}")
      }
      self.label(rhs)
      let c2 = self.cond(n.r())
      let b2 = self.cur_block
      self.br(end)
      self.label(end)
      let p = self.fresh()
      let k = if is_and { "false" } else { "true" }
      self.emit("\{p} = phi i1 [ \{k}, %\{b1} ], [ \{c2}, %\{b2} ]")
      self.i1_to(p, t)
    }
    NCond => {
      let c = self.cond(n.cond.unwrap())
      let lt = self.fresh_label("cond.true")
      let lf = self.fresh_label("cond.false")
      let end = self.fresh_label("cond.end")
      self.emit_term("br i1 \{c}, label %\{lt}, label %\{lf}")
      self.label(lt)
      let agg = t.kind == TStruct || t.kind == TUnion
      let t = if t.kind == TArray { pointer_to(t.elem()) } else { t }
      let v1 = if t.kind == TVoid {
        let _ = self.expr(n.then_.unwrap())
        ""
      } else if agg {
        self.addr_or_val(n.then_.unwrap())
      } else {
        self.cast_val(self.expr(n.then_.unwrap()), n.then_.unwrap().t(), t)
      }
      let b1 = self.cur_block
      let t1 = self.terminated
      self.br(end)
      self.label(lf)
      let v2 = if t.kind == TVoid {
        let _ = self.expr(n.els.unwrap())
        ""
      } else if agg {
        self.addr_or_val(n.els.unwrap())
      } else {
        self.cast_val(self.expr(n.els.unwrap()), n.els.unwrap().t(), t)
      }
      let b2 = self.cur_block
      let t2 = self.terminated
      self.br(end)
      self.label(end)
      if t.kind == TVoid {
        return ""
      }
      let ty = if agg { "ptr" } else { t.llty() }
      let incoming = []
      if !t1 {
        incoming.push("[ \{v1}, %\{b1} ]")
      }
      if !t2 {
        incoming.push("[ \{v2}, %\{b2} ]")
      }
      if incoming.length() == 0 {
        return if agg { "null" } else { "poison" }
      }
      let p = self.fresh()
      self.emit("\{p} = phi \{ty} \{incoming.join(", ")}")
      p
    }
    NAdd
    | NSub
    | NMul
    | NDiv
    | NMod
    | NBitAnd
    | NBitOr
    | NBitXor
    | NShl
    | NShr => self.binary(n)
    NFuncall => self.funcall(n)
    NStmtExpr => {
      let body = n.body
      for i, s in body {
        if i == body.length() - 1 && s.kind == NExprStmt {
          return self.expr(s.l())
        }
        self.stmt(s)
      }
      ""
    }
    NBuiltin => self.builtin(n)
    NLabelVal => {
      self.label_addr_taken.push(n.unique_label)
      let f = self.cur_fn.unwrap()
      "blockaddress(@\{quote_name(f.llname)}, %\{n.unique_label})"
    }
    _ => {
      error_tok(n.tok, "irgen: unsupported expression")
      "poison"
    }
  }
}

///|
fn IRGen::addr_or_val(self : IRGen, n : Node) -> String {
  // aggregate-valued expression -> its address
  self.expr(n)
}

///|
fn IRGen::binary(self : IRGen, n : Node) -> String {
  let t = n.t()
  let lt = n.l().t()
  // pointer arithmetic (rhs already scaled to bytes)
  if (n.kind == NAdd || n.kind == NSub) &&
    (t.kind == TPtr || t.kind == TFunc) &&
    (lt.is_ptr_like() || lt.kind == TFunc) {
    let p = self.expr(n.l())
    let off0 = self.expr(n.r())
    let off = self.cast_val(off0, n.r().t(), ty_long())
    if n.kind == NSub {
      let neg = self.fresh()
      self.emit("\{neg} = sub i64 0, \{off}")
      return self.gep_raw(p, neg)
    }
    return self.gep_raw(p, off)
  }
  if n.kind == NSub && (lt.is_ptr_like() || lt.kind == TFunc) {
    let a = self.expr(n.l())
    let b = self.expr(n.r())
    let ai = self.fresh()
    self.emit("\{ai} = ptrtoint ptr \{a} to i64")
    let bi = self.fresh()
    self.emit("\{bi} = ptrtoint ptr \{b} to i64")
    let r = self.fresh()
    self.emit("\{r} = sub i64 \{ai}, \{bi}")
    return self.cast_val(r, ty_long(), t)
  }
  let a = self.cast_val(self.expr(n.l()), lt, t)
  let b = self.cast_val(self.expr(n.r()), n.r().t(), t)
  let ty = t.llty()
  let r = self.fresh()
  if t.is_flonum() {
    let op = match n.kind {
      NAdd => "fadd"
      NSub => "fsub"
      NMul => "fmul"
      NDiv => "fdiv"
      _ => "frem"
    }
    let fl = if self.opts.fp_flags != "" {
      self.opts.fp_flags + " "
    } else {
      ""
    }
    self.emit("\{r} = \{op} \{fl}\{ty} \{a}, \{b}")
    return r
  }
  let u = t.is_unsigned || t.kind == TBool
  let nsw = if !u && !self.opts.wrapv && (t.kind == TInt || t.kind == TLong) {
    " nsw"
  } else {
    ""
  }
  if self.opts.ubsan && t.is_integer() {
    match n.kind {
      NAdd | NSub | NMul if nsw != "" => {
        let o = match n.kind {
          NAdd => "add"
          NSub => "sub"
          _ => "mul"
        }
        return self.ub_arith(n, o, t, a, b)
      }
      NDiv | NMod => self.ub_divrem(n, t, a, b, !u)
      NShl | NShr => self.ub_shift(n, t, a, b)
      _ => ()
    }
  }
  let op = match n.kind {
    NAdd => "add" + nsw
    NSub => "sub" + nsw
    NMul => "mul" + nsw
    NDiv => if u { "udiv" } else { "sdiv" }
    NMod => if u { "urem" } else { "srem" }
    NBitAnd => "and"
    NBitOr => "or"
    NBitXor => "xor"
    NShl => "shl"
    _ => if u { "lshr" } else { "ashr" }
  }
  self.emit("\{r} = \{op} \{ty} \{a}, \{b}")
  r
}
