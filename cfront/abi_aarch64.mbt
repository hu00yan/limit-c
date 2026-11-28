// AAPCS64 (Procedure Call Standard for the Arm 64-bit Architecture), as
// implemented by GCC and clang for aarch64-linux-gnu, lowered to the LLVM IR
// shapes clang emits so that LLVM's AArch64 calling convention places every
// value: HFAs as `[N x T]` (consecutive V registers or all on the stack),
// other composites up to 16 bytes as `i64` / `[2 x i64]` / `i128`
// (consecutive X registers, even-aligned for 16-byte alignment), larger
// composites by reference to a caller-made copy, large returns via x8 (sret).
// Variadic arguments are passed exactly like named ones (not Apple's rules).

///|
/// Homogeneous floating-point aggregate: all leaves the same floating type,
/// 1 to 4 of them, no padding. Returns (element type, count).
fn hfa_of(ty : CType) -> (CType, Int32)? {
  match ty.kind {
    TStruct | TUnion | TArray => ()
    _ => return None
  }
  if ty.size <= 0 {
    return None
  }
  let leaves : Array[(Int32, CType)] = []
  if !hfa_leaves(ty, 0, leaves) || leaves.is_empty() {
    return None
  }
  let base = leaves[0].1
  let esz = base.size
  if esz <= 0 || ty.size % esz != 0 {
    return None
  }
  let n = ty.size / esz
  if n < 1 || n > 4 {
    return None
  }
  let seen = Array::make(n, false)
  for l in leaves {
    let (off, t) = l
    if t.kind != base.kind || off % esz != 0 || off / esz >= n {
      return None
    }
    seen[off / esz] = true
  }
  for s in seen {
    if !s {
      return None
    }
  }
  Some((base, n))
}

///|
/// Floating-point leaves of an aggregate with their offsets; false when a
/// leaf is not float/double/long double (or a non-empty bit-field, or an
/// array of unknown or zero length).
fn hfa_leaves(ty : CType, base : Int32, out : Array[(Int32, CType)]) -> Bool {
  match ty.kind {
    TStruct | TUnion => {
      for m in ty.members {
        if m.is_bitfield {
          if m.bit_width == 0 {
            continue
          }
          return false
        }
        if !hfa_leaves(m.ty, base + m.offset, out) {
          return false
        }
      }
      true
    }
    TArray => {
      if ty.array_len <= 0 {
        return false
      }
      for i in 0..<ty.array_len {
        if !hfa_leaves(ty.elem(), base + i * ty.elem().size, out) {
          return false
        }
      }
      true
    }
    TFloat | TDouble | TLDouble => {
      out.push((base, ty))
      true
    }
    _ => false
  }
}

///|
/// Argument classification.
fn a64_classify_arg(ty : CType) -> ArgClass {
  match ty.kind {
    TVoid => AIgnore
    TStruct | TUnion | TArray => {
      if ty.size <= 0 {
        return AIgnore
      }
      match hfa_of(ty) {
        Some((b, n)) => {
          let al = if b.kind == TLDouble { 16 } else { 8 }
          return AAgg("[\{n} x \{b.llty()}]", n * b.size, " alignstack(\{al})")
        }
        None => ()
      }
      if ty.size > 16 {
        AIndirect
      } else if ty.align >= 16 {
        AAgg("i128", 16, "")
      } else if ty.size <= 8 {
        AAgg("i64", 8, "")
      } else {
        AAgg("[2 x i64]", 16, "")
      }
    }
    _ => ADirect
  }
}

///|
/// Return-value classification.
fn a64_classify_ret(ty : CType) -> ArgClass {
  match ty.kind {
    TVoid => AIgnore
    TStruct | TUnion | TArray => {
      if ty.size <= 0 {
        return AIgnore
      }
      match hfa_of(ty) {
        Some((b, n)) => {
          let parts = Array::make(n, b.llty())
          return AAgg("{ " + parts.join(", ") + " }", n * b.size, "")
        }
        None => ()
      }
      if ty.size > 16 {
        AMemory
      } else if ty.size <= 8 {
        AAgg("i\{ty.size * 8}", ty.size, "")
      } else if ty.align >= 16 {
        AAgg("i128", 16, "")
      } else {
        AAgg("[2 x i64]", 16, "")
      }
    }
    _ => ADirect
  }
}

///|
fn a64_lower_sig(fty : CType, arg_types : Array[CType]) -> Lowered {
  let rt = fty.ret()
  let rc = a64_classify_ret(rt)
  let mut sret = false
  let ret_ty = match rc {
    AIgnore => "void"
    ADirect => rt.llty()
    AAgg(t, _, _) => t
    AMemory => {
      sret = true
      "void"
    }
    _ => "void"
  }
  let params = arg_types.map(t => (t, a64_classify_arg(t)))
  { ret_ty, ret_class: rc, sret, params, }
}

///|
/// va_arg for the AAPCS64 va_list:
///   struct { void *__stack; void *__gr_top; void *__vr_top;
///            int __gr_offs; int __vr_offs; }
/// (AAPCS64 appendix "Variable argument lists"; same algorithm as GCC and
/// clang). Returns the value, or for aggregates its address.
fn IRGen::va_arg_a64(self : IRGen, n : Node) -> String {
  let ap = self.expr(n.l())
  let ty = n.t()
  let c = a64_classify_arg(ty)
  if c is AIgnore {
    return self.alloca_tmp(ty)
  }
  let indirect = c is AIndirect
  let hfa = if c is AAgg(_, _, _) { hfa_of(ty) } else { None }
  let (fpr, nregs) = match hfa {
    Some((_, k)) => (true, k)
    None => (!indirect && !ty.is_aggregate() && ty.is_flonum(), 1)
  }
  let size = ty.size.max(1)
  let reg_size = if indirect {
    8
  } else if fpr {
    16 * nregs
  } else {
    align_to(size, 8)
  }
  let align16 = !indirect && ty.align > 8
  let offs_p = self.gep(ap, if fpr { "28" } else { "24" })
  let offs = self.fresh()
  self.emit("\{offs} = load i32, ptr \{offs_p}, align 4")
  let on_stack = self.fresh()
  self.emit("\{on_stack} = icmp sge i32 \{offs}, 0")
  let lmaybe = self.fresh_label("va.maybe")
  let lreg = self.fresh_label("va.reg")
  let lstack = self.fresh_label("va.stack")
  let lend = self.fresh_label("va.end")
  self.emit_term("br i1 \{on_stack}, label %\{lstack}, label %\{lmaybe}")
  self.label(lmaybe)
  // a 16-byte aligned integer argument starts at an even register
  let offs2 = if !fpr && align16 {
    let a = self.fresh()
    self.emit("\{a} = add i32 \{offs}, 15")
    let b = self.fresh()
    self.emit("\{b} = and i32 \{a}, -16")
    b
  } else {
    offs
  }
  let newoffs = self.fresh()
  self.emit("\{newoffs} = add i32 \{offs2}, \{reg_size}")
  self.emit("store i32 \{newoffs}, ptr \{offs_p}, align 4")
  let inreg = self.fresh()
  self.emit("\{inreg} = icmp sle i32 \{newoffs}, 0")
  self.emit_term("br i1 \{inreg}, label %\{lreg}, label %\{lstack}")
  self.label(lreg)
  let topp = self.gep(ap, if fpr { "16" } else { "8" })
  let top = self.fresh()
  self.emit("\{top} = load ptr, ptr \{topp}, align 8")
  let o64 = self.fresh()
  self.emit("\{o64} = sext i32 \{offs2} to i64")
  let base = self.gep_raw(top, o64)
  let reg_addr = match hfa {
    Some((b, k)) if k > 1 => {
      // HFA members sit in consecutive 16-byte V register slots
      let tmp = self.alloca_tmp(ty)
      for i in 0..<k {
        let src = self.gep(base, (16 * i).to_string())
        let v = self.fresh()
        self.emit("\{v} = load \{b.llty()}, ptr \{src}, align 1")
        let dst = self.gep(tmp, (i * b.size).to_string())
        self.emit("store \{b.llty()} \{v}, ptr \{dst}, align 1")
      }
      tmp
    }
    _ => base
  }
  let reg_block = self.cur_block
  self.br(lend)
  self.label(lstack)
  let stk = self.fresh()
  self.emit("\{stk} = load ptr, ptr \{ap}, align 8")
  let stk2 = if align16 {
    let i = self.fresh()
    self.emit("\{i} = ptrtoint ptr \{stk} to i64")
    let j = self.fresh()
    self.emit("\{j} = add i64 \{i}, 15")
    let k = self.fresh()
    self.emit("\{k} = and i64 \{j}, -16")
    let p = self.fresh()
    self.emit("\{p} = inttoptr i64 \{k} to ptr")
    p
  } else {
    stk
  }
  let stack_size = if indirect { 8 } else { align_to(size, 8) }
  let next = self.gep_raw(stk2, stack_size.to_string())
  self.emit("store ptr \{next}, ptr \{ap}, align 8")
  let stack_block = self.cur_block
  self.br(lend)
  self.label(lend)
  let p = self.fresh()
  self.emit(
    "\{p} = phi ptr [ \{reg_addr}, %\{reg_block} ], [ \{stk2}, %\{stack_block} ]",
  )
  let addr = if indirect {
    let q = self.fresh()
    self.emit("\{q} = load ptr, ptr \{p}, align 8")
    q
  } else {
    p
  }
  if ty.is_aggregate() {
    addr
  } else {
    self.load(addr, ty, 1)
  }
}
