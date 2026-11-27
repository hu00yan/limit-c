// -fsanitize=undefined: checks emitted by the frontend, reported through the
// compiler-rt UBSan runtime (__ubsan_handle_*), same ABI as clang.

///|
fn ilog2(n : Int32) -> Int32 {
  let mut k = 0
  while 1 << (k + 1) <= n {
    k += 1
  }
  k
}

///|
fn IRGen::ub_typedesc(self : IRGen, t : CType) -> String {
  let signed = !(t.is_unsigned || t.kind == TBool)
  let bits = t.bits()
  let name = (if signed { "" } else { "unsigned " }) +
    (match bits {
      8 => "char"
      16 => "short"
      32 => "int"
      _ => "long"
    })
  let key = name
  match self.ub_types.get(key) {
    Some(g) => g
    None => {
      self.ub_next += 1
      let g = "@__ubsan.ty.\{self.ub_next}"
      let info = (ilog2(bits) << 1) | (if signed { 1 } else { 0 })
      let q = "'" + name + "'"
      self.ub_globals.write_string(
        "\{g} = private unnamed_addr constant { i16, i16, [\{q.length() + 1} x i8] } { i16 0, i16 \{info}, [\{q.length() + 1} x i8] c\"\{q}\\00\" }\n",
      )
      self.ub_types[key] = g
      g
    }
  }
}

///|
/// Static data for one check site: { SourceLocation, TypeDescriptor* [, TypeDescriptor*] }.
fn IRGen::ub_data(self : IRGen, n : Node, tys : Array[CType]) -> String {
  let tk = match n.tok.origin {
    Some(o) => o
    None => n.tok
  }
  let file = tk.file.name
  self.ub_next += 1
  let fname = "@__ubsan.file.\{self.ub_next}"
  let fl = latin1_bytes(file).length() + 1
  self.ub_globals.write_string(
    "\{fname} = private unnamed_addr constant [\{fl} x i8] c\"\{escape_str_utf8(file)}\\00\"\n",
  )
  self.ub_next += 1
  let d = "@__ubsan.data.\{self.ub_next}"
  let ptys = tys.map(_ => "ptr").join(", ")
  let pvals = tys.map(t => "ptr " + self.ub_typedesc(t)).join(", ")
  self.ub_globals.write_string(
    "\{d} = private unnamed_addr global { { ptr, i32, i32 }, \{ptys} } { { ptr, i32, i32 } { ptr \{fname}, i32 \{tk.line}, i32 1 }, \{pvals} }\n",
  )
  d
}

///|
fn escape_str_utf8(s : String) -> String {
  let b = latin1_bytes(s)
  let sb = StringBuilder()
  for c in b {
    let c = c.to_int()
    if c == '"'.to_int() || c == '\\'.to_int() || c < 32 || c >= 127 {
      sb.write_string("\\" + hex2(c))
    } else {
      sb.write_char(Int32::unsafe_to_char(c))
    }
  }
  sb.to_string()
}

///|
fn IRGen::ub_value(self : IRGen, v : String, t : CType) -> String {
  if t.bits() == 64 {
    return v
  }
  let r = self.fresh()
  let ext = if t.is_unsigned || t.kind == TBool { "zext" } else { "sext" }
  self.emit("\{r} = \{ext} \{t.llty()} \{v} to i64")
  r
}

///|
/// Branch to a handler call when `bad` (i1) holds; continue afterwards.
fn IRGen::ub_check(
  self : IRGen,
  bad : String,
  handler : String,
  data : String,
  args : Array[String],
) -> Unit {
  let h = if self.opts.ubsan_abort { handler + "_abort" } else { handler }
  let params = ["ptr"]
  for _ in args {
    params.push("i64")
  }
  let noret = if self.opts.ubsan_abort { " noreturn" } else { "" }
  self.intrinsic(h, "declare void @\{h}(\{params.join(", ")})\{noret}")
  let lbad = self.fresh_label("ubsan.fail")
  let lok = self.fresh_label("ubsan.cont")
  self.emit_term(
    "br i1 \{bad}, label %\{lbad}, label %\{lok}, !prof !{!\"branch_weights\", i32 1, i32 1048575}",
  )
  self.label(lbad)
  let as_ = ["ptr \{data}"]
  for a in args {
    as_.push("i64 \{a}")
  }
  self.emit("call void @\{h}(\{as_.join(", ")})")
  if self.opts.ubsan_abort {
    self.emit_term("unreachable")
  } else {
    self.br(lok)
  }
  self.label(lok)
}

///|
/// Checked signed add/sub/mul. Returns the result value.
fn IRGen::ub_arith(
  self : IRGen,
  n : Node,
  op : String,
  t : CType,
  a : String,
  b : String,
) -> String {
  let ty = t.llty()
  let intr = "llvm.s\{op}.with.overflow.\{ty}"
  self.intrinsic(intr, "declare { \{ty}, i1 } @\{intr}(\{ty}, \{ty})")
  let pair = self.fresh()
  self.emit("\{pair} = call { \{ty}, i1 } @\{intr}(\{ty} \{a}, \{ty} \{b})")
  let r = self.fresh()
  self.emit("\{r} = extractvalue { \{ty}, i1 } \{pair}, 0")
  let o = self.fresh()
  self.emit("\{o} = extractvalue { \{ty}, i1 } \{pair}, 1")
  let data = self.ub_data(n, [t])
  let va = self.ub_value(a, t)
  let vb = self.ub_value(b, t)
  let h = match op {
    "add" => "__ubsan_handle_add_overflow"
    "sub" => "__ubsan_handle_sub_overflow"
    _ => "__ubsan_handle_mul_overflow"
  }
  self.ub_check(o, h, data, [va, vb])
  r
}

///|
fn IRGen::ub_divrem(
  self : IRGen,
  n : Node,
  t : CType,
  a : String,
  b : String,
  signed : Bool,
) -> Unit {
  let ty = t.llty()
  let z = self.fresh()
  self.emit("\{z} = icmp eq \{ty} \{b}, 0")
  let mut bad = z
  if signed {
    let minv = (-1L << (t.bits() - 1)).to_string()
    let c1 = self.fresh()
    self.emit("\{c1} = icmp eq \{ty} \{a}, \{minv}")
    let c2 = self.fresh()
    self.emit("\{c2} = icmp eq \{ty} \{b}, -1")
    let c3 = self.fresh()
    self.emit("\{c3} = and i1 \{c1}, \{c2}")
    let c4 = self.fresh()
    self.emit("\{c4} = or i1 \{z}, \{c3}")
    bad = c4
  }
  let data = self.ub_data(n, [t])
  self.ub_check(bad, "__ubsan_handle_divrem_overflow", data, [
    self.ub_value(a, t),
    self.ub_value(b, t),
  ])
}

///|
fn IRGen::ub_shift(
  self : IRGen,
  n : Node,
  t : CType,
  a : String,
  b : String,
) -> Unit {
  let ty = t.llty()
  let c = self.fresh()
  self.emit("\{c} = icmp uge \{ty} \{b}, \{t.bits()}")
  let data = self.ub_data(n, [t, t])
  self.ub_check(c, "__ubsan_handle_shift_out_of_bounds", data, [
    self.ub_value(a, t),
    self.ub_value(b, t),
  ])
}

///|
fn IRGen::ub_emit_globals(self : IRGen) -> Unit {
  self.out.write_string(self.ub_globals.to_string())
}
