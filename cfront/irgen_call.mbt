// Calls, builtins, va_arg and inline asm.

///|
fn is_returns_twice(name : String) -> Bool {
  name == "setjmp" ||
  name == "_setjmp" ||
  name == "sigsetjmp" ||
  name == "__sigsetjmp" ||
  name == "vfork" ||
  name == "savectx" ||
  name == "getcontext"
}

///|
fn IRGen::load_parts(
  self : IRGen,
  addr : String,
  parts : Array[String],
  size : Int32,
  align : Int32,
) -> Array[String] {
  let vals = []
  for k, p in parts {
    let pa = self.gep(addr, (k * 8).to_string())
    let v = self.fresh()
    let al = if k == 0 { align } else { align.min(8) }
    self.emit("\{v} = load \{p}, ptr \{pa}, align \{al.max(1)}")
    ignore(size)
    vals.push(v)
  }
  vals
}

///|
fn IRGen::store_parts(
  self : IRGen,
  addr : String,
  parts : Array[String],
  vals : Array[String],
) -> Unit {
  for k, p in parts {
    let pa = self.gep(addr, (k * 8).to_string())
    self.emit("store \{p} \{vals[k]}, ptr \{pa}, align 1")
  }
}

///|
/// Load an aggregate at `addr` as the IR value `lt` that stores `irsz` bytes
/// (AAPCS64 coercion); goes through a temporary when `lt` is wider than the
/// object, so no load reads past it.
fn IRGen::load_agg(
  self : IRGen,
  addr : String,
  t : CType,
  lt : String,
  irsz : Int32,
) -> String {
  let src = if irsz > t.size {
    let tmp = self.alloca_tmp(t)
    self.memcpy(tmp, addr, t.size, t.align)
    tmp
  } else {
    addr
  }
  let v = self.fresh()
  self.emit("\{v} = load \{lt}, ptr \{src}, align \{t.align.max(1)}")
  v
}

///|
fn coerce_struct_ty(parts : Array[String]) -> String {
  if parts.length() == 1 {
    parts[0]
  } else {
    "{ " + parts.join(", ") + " }"
  }
}

///|
fn IRGen::funcall(self : IRGen, n : Node) -> String {
  let fty = n.func_ty.unwrap()
  let cn = n.l()
  let mut direct_name = ""
  let callee = match cn.kind {
    NVar =>
      match cn.obj {
        Some(o) =>
          if o.ty.kind == TFunc {
            direct_name = o.llname
            self.gname(o)
          } else {
            self.expr(cn)
          }
        None => self.expr(cn)
      }
    _ => self.expr(cn)
  }
  if direct_name == "alloca" && n.args.length() == 1 {
    let sz = self.cast_val(self.expr(n.args[0]), n.args[0].t(), ty_long())
    let p = self.fresh()
    self.emit("\{p} = alloca i8, i64 \{sz}, align 16")
    return self.cast_val(p, ty_ulong_ptr(), fty.ret())
  }
  let arg_types = n.args.map(a => a.t())
  let lw = lower_sig(fty, arg_types)
  let args = []
  let types = []
  let mut nfixed = 0
  let tmp = if lw.sret ||
    lw.ret_class is ACoerce(_) ||
    lw.ret_class is AAgg(_, _, _) {
    self.alloca_tmp(fty.ret())
  } else {
    ""
  }
  if lw.sret {
    args.push(
      "ptr sret([\{fty.ret().size} x i8]) align \{fty.ret().align.max(8)} \{tmp}",
    )
    types.push("ptr")
    nfixed += 1
  }
  let nproto = if fty.has_proto { fty.params.length() } else { 0 }
  for i, a in n.args {
    let (t, c) = lw.params[i]
    let before = types.length()
    match c {
      ADirect => {
        let v = self.expr(a)
        let noal = ""
        args.push("\{t.llty()}\{ext_attr(t)}\{noal} \{v}")
        types.push(t.llty())
      }
      ACoerce(parts) => {
        let addr = self.expr(a)
        let vals = self.load_parts(addr, parts, t.size, t.align)
        for k, p in parts {
          args.push("\{p} \{vals[k]}")
          types.push(p)
        }
      }
      AMemory => {
        let addr = self.expr(a)
        args.push("ptr byval([\{t.size} x i8]) align \{t.align.max(8)} \{addr}")
        types.push("ptr")
      }
      AAgg(lt, irsz, attr) => {
        let addr = self.expr(a)
        let v = self.load_agg(addr, t, lt, irsz)
        args.push("\{lt}\{attr} \{v}")
        types.push(lt)
      }
      AIndirect => {
        // the callee owns (and may modify) the copy
        let addr = self.expr(a)
        let cp = self.alloca_tmp(t)
        self.memcpy(cp, addr, t.size, t.align)
        args.push("ptr \{cp}")
        types.push("ptr")
      }
      AIgnore => {
        let _ = self.expr(a)
        ()
      }
    }
    if i < nproto {
      nfixed += types.length() - before
    }
  }
  let variadic = fty.is_variadic || !fty.has_proto
  let fixed_tys = types[0:nfixed].to_array()
  let fsig = if variadic {
    let ps = fixed_tys.copy()
    ps.push("...")
    lw.ret_ty + " (" + ps.join(", ") + ")"
  } else {
    lw.ret_ty
  }
  let rattr = if lw.ret_class == ADirect { ext_attr(fty.ret()) } else { "" }
  let fnattrs = if is_returns_twice(direct_name) { " #1" } else { "" }
  let call = "call\{rattr} \{fsig} \{callee}(\{args.join(", ")})\{fnattrs}"
  match lw.ret_class {
    AIgnore => {
      self.emit(call)
      ""
    }
    AMemory => {
      self.emit(call)
      tmp
    }
    ADirect =>
      if lw.ret_ty == "void" {
        self.emit(call)
        ""
      } else {
        let r = self.fresh()
        self.emit("\{r} = \{call}")
        r
      }
    AAgg(lt, _, _) => {
      let r = self.fresh()
      self.emit("\{r} = \{call}")
      self.emit("store \{lt} \{r}, ptr \{tmp}, align 1")
      tmp
    }
    AIndirect => {
      self.emit(call)
      ""
    }
    ACoerce(parts) => {
      let r = self.fresh()
      self.emit("\{r} = \{call}")
      if parts.length() == 1 {
        self.store_parts(tmp, parts, [r])
      } else {
        let vals = []
        for k in 0..<parts.length() {
          let e = self.fresh()
          self.emit("\{e} = extractvalue \{coerce_struct_ty(parts)} \{r}, \{k}")
          vals.push(e)
        }
        self.store_parts(tmp, parts, vals)
      }
      tmp
    }
  }
}

///|
fn IRGen::call_intr(
  self : IRGen,
  ret : String,
  name : String,
  args : Array[String],
  argtys : Array[String],
) -> String {
  self.intrinsic(name, "declare \{ret} @\{name}(\{argtys.join(", ")})")
  let a = []
  for i, x in args {
    a.push(argtys[i] + " " + x)
  }
  if ret == "void" {
    self.emit("call void @\{name}(\{a.join(", ")})")
    ""
  } else {
    let r = self.fresh()
    self.emit("\{r} = call \{ret} @\{name}(\{a.join(", ")})")
    r
  }
}

///|
fn IRGen::builtin(self : IRGen, n : Node) -> String {
  let b = n.builtin
  let t = n.t()
  if b.has_prefix("rmw:") {
    let parts = b.split(":").map(x => x.to_string()).collect()
    let op = parts[1]
    let p = self.expr(n.args[0])
    let v = self.expr(n.args[1])
    let ty = t.llty()
    let o = self.fresh()
    self.emit(
      "\{o} = atomicrmw \{op} ptr \{p}, \{ty} \{v} seq_cst, align \{t.size.max(1)}",
    )
    if parts[2] == "old" {
      return o
    }
    let r = self.fresh()
    match op {
      "nand" => {
        let a = self.fresh()
        self.emit("\{a} = and \{ty} \{o}, \{v}")
        self.emit("\{r} = xor \{ty} \{a}, -1")
      }
      "xchg" => return v
      _ => self.emit("\{r} = \{op} \{ty} \{o}, \{v}")
    }
    return r
  }
  match b {
    "va_start" => {
      let ap = self.expr(n.args[0])
      self.call_intr("void", "llvm.va_start.p0", [ap], ["ptr"])
    }
    "va_end" => {
      let ap = self.expr(n.args[0])
      self.call_intr("void", "llvm.va_end.p0", [ap], ["ptr"])
    }
    "va_copy" => {
      let d = self.expr(n.args[0])
      let s = self.expr(n.args[1])
      self.call_intr("void", "llvm.va_copy.p0", [d, s], ["ptr", "ptr"])
    }
    "va_arg" => self.va_arg(n)
    "unreachable" => {
      self.emit_term("unreachable")
      ""
    }
    "trap" => {
      let _ = self.call_intr("void", "llvm.trap", [], [])
      self.emit_term("unreachable")
      ""
    }
    "abort" => {
      self.intrinsic("abort", "declare void @abort() noreturn nounwind")
      self.emit("call void @abort()")
      self.emit_term("unreachable")
      ""
    }
    "bswap" => {
      let v = self.expr(n.args[0])
      let ty = t.llty()
      self.call_intr(ty, "llvm.bswap.\{ty}", [v], [ty])
    }
    "clz" | "ctz" | "popcount" | "parity" | "ffs" | "clrsb" => {
      let a = n.args[0]
      let v = self.expr(a)
      let ty = a.t().llty()
      let r = match b {
        "clz" => self.call_intr(ty, "llvm.ctlz.\{ty}", [v, "true"], [ty, "i1"])
        "ctz" => self.call_intr(ty, "llvm.cttz.\{ty}", [v, "true"], [ty, "i1"])
        "popcount" => self.call_intr(ty, "llvm.ctpop.\{ty}", [v], [ty])
        "parity" => {
          let c = self.call_intr(ty, "llvm.ctpop.\{ty}", [v], [ty])
          let r = self.fresh()
          self.emit("\{r} = and \{ty} \{c}, 1")
          r
        }
        "ffs" => {
          let c = self.call_intr(ty, "llvm.cttz.\{ty}", [v, "false"], [ty, "i1"])
          let c1 = self.fresh()
          self.emit("\{c1} = add \{ty} \{c}, 1")
          let z = self.fresh()
          self.emit("\{z} = icmp eq \{ty} \{v}, 0")
          let r = self.fresh()
          self.emit("\{r} = select i1 \{z}, \{ty} 0, \{ty} \{c1}")
          r
        }
        _ => {
          // clrsb(x) = clz(x ^ (x >> (bits-1))) - 1
          let bits = a.t().bits()
          let s = self.fresh()
          self.emit("\{s} = ashr \{ty} \{v}, \{bits - 1}")
          let x = self.fresh()
          self.emit("\{x} = xor \{ty} \{v}, \{s}")
          let c = self.call_intr(ty, "llvm.ctlz.\{ty}", [x, "false"], [ty, "i1"])
          let r = self.fresh()
          self.emit("\{r} = sub \{ty} \{c}, 1")
          r
        }
      }
      self.cast_val(r, a.t(), ty_int())
    }
    "alloca" => {
      let sz = self.expr(n.args[0])
      let p = self.fresh()
      self.emit("\{p} = alloca i8, i64 \{sz}, align 16")
      p
    }
    "__lc_vla_alloc" => {
      let o = n.l().obj.unwrap()
      let sz = self.expr(n.r())
      let p = self.fresh()
      self.emit("\{p} = alloca i8, i64 \{sz}, align 16")
      self.emit("store ptr \{p}, ptr \{self.local_addr(o)}, align 8")
      ""
    }
    "frame_address" | "return_address" => {
      let lvl = match ev(n.args[0], false) {
        Some((v, None)) => v.to_int()
        _ => 0
      }
      if b == "frame_address" {
        self.call_intr("ptr", "llvm.frameaddress.p0", [lvl.to_string()], ["i32"])
      } else {
        self.call_intr("ptr", "llvm.returnaddress", [lvl.to_string()], ["i32"])
      }
    }
    "prefetch" => {
      let _ = self.expr(n.args[0])
      ""
    }
    "fence" => {
      self.emit("fence seq_cst")
      ""
    }
    "bool_compare_and_swap" | "val_compare_and_swap" => {
      let p = self.expr(n.args[0])
      let et = n.args[1].t()
      let o = self.expr(n.args[1])
      let nv = self.expr(n.args[2])
      let ty = et.llty()
      let r = self.fresh()
      self.emit(
        "\{r} = cmpxchg ptr \{p}, \{ty} \{o}, \{ty} \{nv} seq_cst seq_cst, align \{et.size}",
      )
      if b == "bool_compare_and_swap" {
        let s = self.fresh()
        self.emit("\{s} = extractvalue { \{ty}, i1 } \{r}, 1")
        self.i1_to(s, ty_int())
      } else {
        let s = self.fresh()
        self.emit("\{s} = extractvalue { \{ty}, i1 } \{r}, 0")
        s
      }
    }
    "overflow:add" | "overflow:sub" | "overflow:mul" => self.overflow_builtin(n)
    "unwind_init" => self.call_intr("void", "llvm.eh.unwind.init", [], [])
    "atomic_cmpxchg_n" => {
      let p = self.expr(n.args[0])
      let ep = self.expr(n.args[1])
      let et = n.args[2].t()
      let ty = et.llty()
      let e = self.load(ep, et, et.align)
      let nv = self.expr(n.args[2])
      let r = self.fresh()
      self.emit(
        "\{r} = cmpxchg ptr \{p}, \{ty} \{e}, \{ty} \{nv} seq_cst seq_cst, align \{et.size}",
      )
      let old = self.fresh()
      self.emit("\{old} = extractvalue { \{ty}, i1 } \{r}, 0")
      self.store(old, ep, et, et.align)
      let s = self.fresh()
      self.emit("\{s} = extractvalue { \{ty}, i1 } \{r}, 1")
      self.i1_to(s, ty_bool())
    }
    "atomic_load" => {
      let p = self.expr(n.args[0])
      let r = self.fresh()
      self.emit(
        "\{r} = load atomic \{t.llty()}, ptr \{p} seq_cst, align \{t.size.max(1)}",
      )
      r
    }
    "atomic_store" => {
      let p = self.expr(n.args[0])
      let et = n.args[1].t()
      let v = self.expr(n.args[1])
      self.emit(
        "store atomic \{et.llty()} \{v}, ptr \{p} seq_cst, align \{et.size.max(1)}",
      )
      ""
    }
    _ => {
      error_tok(n.tok, "irgen: unsupported builtin '\{b}'")
      "poison"
    }
  }
}

///|
fn IRGen::va_arg(self : IRGen, n : Node) -> String {
  if is_a64() {
    return self.va_arg_a64(n)
  }
  let ap = self.expr(n.l())
  let ty = n.t()
  let c = classify(ty)
  let mut ng = 0
  let mut ns = 0
  let mut parts : Array[String] = []
  let mut mem_only = false
  match c {
    ADirect =>
      if ty.kind == TLDouble {
        mem_only = true
      } else if ty.is_flonum() {
        ns = 1
        parts = ["double"]
      } else if ty.kind == TInt128 {
        ng = 2
        parts = ["i64", "i64"]
      } else {
        ng = 1
        parts = [ty.llty()]
      }
    ACoerce(ps) => {
      parts = ps
      for p in ps {
        if is_sse_part(p) {
          ns += 1
        } else {
          ng += 1
        }
      }
    }
    _ => mem_only = true
  }
  let ovp = self.gep(ap, "8")
  let lmem = self.fresh_label("va.mem")
  let lend = self.fresh_label("va.end")
  let mut reg_val = ""
  let mut reg_block = ""
  if !mem_only {
    let gpp = ap
    let fpp = self.gep(ap, "4")
    let gp = self.fresh()
    self.emit("\{gp} = load i32, ptr \{gpp}, align 4")
    let fp = self.fresh()
    self.emit("\{fp} = load i32, ptr \{fpp}, align 4")
    let c1 = self.fresh()
    self.emit("\{c1} = icmp ule i32 \{gp}, \{48 - ng * 8}")
    let c2 = self.fresh()
    self.emit("\{c2} = icmp ule i32 \{fp}, \{176 - ns * 16}")
    let fits = self.fresh()
    self.emit("\{fits} = and i1 \{c1}, \{c2}")
    let lreg = self.fresh_label("va.reg")
    self.emit_term("br i1 \{fits}, label %\{lreg}, label %\{lmem}")
    self.label(lreg)
    let rsp = self.gep(ap, "16")
    let rs = self.fresh()
    self.emit("\{rs} = load ptr, ptr \{rsp}, align 8")
    let gp64 = self.fresh()
    self.emit("\{gp64} = zext i32 \{gp} to i64")
    let fp64 = self.fresh()
    self.emit("\{fp64} = zext i32 \{fp} to i64")
    if !ty.is_aggregate() && parts.length() == 1 {
      reg_val = if ns == 1 {
        self.gep_raw(rs, fp64)
      } else {
        self.gep_raw(rs, gp64)
      }
    } else {
      let tmp = self.alloca_tmp(ty)
      let mut gi = 0
      let mut si = 0
      for k, p in parts {
        let src = if is_sse_part(p) {
          let a = self.gep_raw(rs, fp64)
          let r = self.gep(a, (si * 16).to_string())
          si += 1
          r
        } else {
          let a = self.gep_raw(rs, gp64)
          let r = self.gep(a, (gi * 8).to_string())
          gi += 1
          r
        }
        let nbytes = if ty.size > 0 { (ty.size - k * 8).min(8) } else { 8 }
        self.memcpy(self.gep(tmp, (k * 8).to_string()), src, nbytes, 1)
      }
      reg_val = tmp
    }
    if ng > 0 {
      let g2 = self.fresh()
      self.emit("\{g2} = add i32 \{gp}, \{ng * 8}")
      self.emit("store i32 \{g2}, ptr \{gpp}, align 4")
    }
    if ns > 0 {
      let f2 = self.fresh()
      self.emit("\{f2} = add i32 \{fp}, \{ns * 16}")
      self.emit("store i32 \{f2}, ptr \{fpp}, align 4")
    }
    reg_block = self.cur_block
    self.br(lend)
    self.label(lmem)
  }
  let ov = self.fresh()
  self.emit("\{ov} = load ptr, ptr \{ovp}, align 8")
  let al = ty.align.max(8)
  let ova = if al > 8 {
    let i = self.fresh()
    self.emit("\{i} = ptrtoint ptr \{ov} to i64")
    let j = self.fresh()
    self.emit("\{j} = add i64 \{i}, \{al - 1}")
    let k = self.fresh()
    self.emit("\{k} = and i64 \{j}, \{-al}")
    let p = self.fresh()
    self.emit("\{p} = inttoptr i64 \{k} to ptr")
    p
  } else {
    ov
  }
  let next = self.gep_raw(ova, align_to(ty.size.max(1), 8).to_string())
  self.emit("store ptr \{next}, ptr \{ovp}, align 8")
  let addr = if mem_only {
    ova
  } else {
    let mb = self.cur_block
    self.br(lend)
    self.label(lend)
    let p = self.fresh()
    self.emit(
      "\{p} = phi ptr [ \{reg_val}, %\{reg_block} ], [ \{ova}, %\{mb} ]",
    )
    p
  }
  if ty.is_aggregate() {
    addr
  } else {
    self.load(addr, ty, ty.align.min(4).max(1))
  }
}

// ---------------------------------------------------------------------------
// Inline assembly

///|
fn map_reg_name(r0 : String) -> String {
  let r = if r0.has_prefix("%") {
    r0.view(start_offset=1).to_string()
  } else {
    r0
  }
  match r {
    "rax" | "eax" | "ax" | "al" | "ah" => "ax"
    "rbx" | "ebx" | "bx" | "bl" | "bh" => "bx"
    "rcx" | "ecx" | "cx" | "cl" | "ch" => "cx"
    "rdx" | "edx" | "dx" | "dl" | "dh" => "dx"
    "rsi" | "esi" | "si" | "sil" => "si"
    "rdi" | "edi" | "di" | "dil" => "di"
    "rbp" | "ebp" => "bp"
    "rsp" | "esp" => "sp"
    "cc" => "flags"
    _ => r
  }
}

///|
/// Returns (llvm constraint w/o '=', is_memory)
fn map_constraint(c : String, is_const : Bool) -> (String, Bool) {
  let sb = StringBuilder()
  let mut has_reg = false
  let mut has_mem = false
  let mut has_imm = false
  let mut tied = ""
  for i in 0..<c.length() {
    let ch = c.at(i).to_int()
    match Int32::unsafe_to_char(ch) {
      '=' | '+' | '&' | '%' | '*' | '#' | '?' | '!' | ',' => ()
      'r' | 'q' | 'Q' | 'R' | 'l' => has_reg = true
      'g' => {
        has_reg = true
        has_imm = true
      }
      'm' | 'o' | 'V' | '<' | '>' => has_mem = true
      'i'
      | 'n'
      | 'I'
      | 'J'
      | 'K'
      | 'L'
      | 'M'
      | 'N'
      | 'e'
      | 'Z'
      | 'E'
      | 'F'
      | 's' => has_imm = true
      'a' => sb.write_string("{ax}")
      'b' => sb.write_string("{bx}")
      'c' => sb.write_string("{cx}")
      'd' => sb.write_string("{dx}")
      'S' => sb.write_string("{si}")
      'D' => sb.write_string("{di}")
      'A' => sb.write_string("A")
      'x' | 'y' | 'Y' | 'f' | 't' | 'u' | 'X' =>
        sb.write_char(Int32::unsafe_to_char(ch))
      _ =>
        if is_digit(ch) {
          tied = tied + Int32::unsafe_to_char(ch).to_string()
        }
    }
  }
  if tied != "" {
    return (tied, false)
  }
  let explicit = sb.to_string()
  if explicit != "" {
    return (explicit, false)
  }
  if has_reg {
    return (if has_imm && is_const { "i" } else { "r" }, false)
  }
  if has_imm && is_const {
    return ("i", false)
  }
  if has_mem {
    return ("m", true)
  }
  if has_imm {
    return ("r", false)
  }
  ("r", false)
}

///|
fn convert_asm_template(s : String, names : Map[String, Int32]) -> String {
  let sb = StringBuilder()
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = s.at(i).to_int()
    if c == '$' {
      sb.write_string("$$")
      i += 1
      continue
    }
    if c != '%' || i + 1 >= n {
      sb.write_char(Int32::unsafe_to_char(c))
      i += 1
      continue
    }
    let d = s.at(i + 1).to_int()
    if d == '%' {
      sb.write_char('%')
      i += 2
      continue
    }
    if d == '=' {
      sb.write_string("${:uid}")
      i += 2
      continue
    }
    if d == '{' || d == '|' || d == '}' {
      sb.write_string("$" + Int32::unsafe_to_char(d).to_string())
      i += 2
      continue
    }
    let mut j = i + 1
    let mut modifier = ""
    if ((d >= 'a' && d <= 'z') || (d >= 'A' && d <= 'Z')) &&
      j + 1 < n &&
      (is_digit(s.at(j + 1).to_int()) || s.at(j + 1).to_int() == '[') {
      modifier = Int32::unsafe_to_char(d).to_string()
      j += 1
    }
    let mut num = -1
    if s.at(j).to_int() == '[' {
      let mut k = j + 1
      while k < n && s.at(k).to_int() != ']' {
        k += 1
      }
      let nm = s.view(start_offset=j + 1, end_offset=k).to_string()
      num = names.get(nm).unwrap_or(0)
      j = k + 1
    } else if is_digit(s.at(j).to_int()) {
      num = 0
      while j < n && is_digit(s.at(j).to_int()) {
        num = num * 10 + (s.at(j).to_int() - '0')
        j += 1
      }
    }
    if num < 0 {
      sb.write_char('%')
      i += 1
      continue
    }
    if modifier == "" {
      sb.write_string("$\{num}")
    } else {
      sb.write_string("${\{num}:\{modifier}}")
    }
    i = j
  }
  sb.to_string()
}

///|
fn llvm_string_escape(s : String) -> String {
  let sb = StringBuilder()
  for i in 0..<s.length() {
    let c = s.at(i).to_int()
    if c == '"' || c == '\\' || c < 32 || c >= 127 {
      sb.write_char('\\')
      sb.write_string(hex2(c & 255))
    } else {
      sb.write_char(Int32::unsafe_to_char(c))
    }
  }
  sb.to_string()
}

///|
fn IRGen::asm_stmt(self : IRGen, n : Node) -> Unit {
  let cons = []
  let args = []
  let names : Map[String, Int32] = {}
  let direct_outs : Array[(Node, CType)] = []
  let tied_inputs : Array[(String, String)] = [] // (constraint, value)
  let mut idx = 0
  for op in n.asm_outputs {
    if op.name != "" {
      names[op.name] = idx
    }
    let (lc, mem) = map_constraint(op.constraint, false)
    let early = if op.constraint.contains("&") { "&" } else { "" }
    let ty = op.expr.t()
    if mem {
      cons.push("=*m")
      let a = self.addr(op.expr)
      args.push("ptr elementtype(\{ty.llmem()}) \{a}")
    } else {
      cons.push("=" + early + lc)
      direct_outs.push((op.expr, ty))
      if op.constraint.contains("+") {
        let v = self.expr(op.expr)
        tied_inputs.push(("\{idx}", "\{ty.llty()} \{v}"))
      }
    }
    idx += 1
  }
  for op in n.asm_inputs {
    if op.name != "" {
      names[op.name] = idx
    }
    let is_const = match ev(op.expr, false) {
      Some((_, None)) => op.expr.t().is_integer()
      _ => false
    }
    let (lc, mem) = map_constraint(op.constraint, is_const)
    let ty = op.expr.t()
    if mem {
      cons.push("*m")
      let a = self.addr(op.expr)
      args.push("ptr elementtype(\{ty.llmem()}) \{a}")
    } else {
      cons.push(lc)
      let v = if lc == "i" {
        match ev(op.expr, false) {
          Some((x, None)) => x.to_string()
          _ => self.expr(op.expr)
        }
      } else {
        self.expr(op.expr)
      }
      let lt = if ty.is_ptr_like() || ty.kind == TFunc {
        "ptr"
      } else {
        ty.llty()
      }
      args.push("\{lt} \{v}")
    }
    idx += 1
  }
  for ti in tied_inputs {
    cons.push(ti.0)
    args.push(ti.1)
  }
  for c in n.asm_clobbers {
    if c == "memory" {
      cons.push("~{memory}")
    } else if c == "cc" {
      cons.push("~{dirflag}")
      cons.push("~{fpsr}")
      cons.push("~{flags}")
    } else {
      cons.push("~{" + map_reg_name(c) + "}")
    }
  }
  let tmpl = convert_asm_template(n.asm_str, names)
  let rt = if direct_outs.length() == 0 {
    "void"
  } else if direct_outs.length() == 1 {
    direct_outs[0].1.llty()
  } else {
    "{ " + direct_outs.map(x => x.1.llty()).join(", ") + " }"
  }
  let se = if n.asm_volatile || direct_outs.length() == 0 {
    "sideeffect "
  } else {
    ""
  }
  let call = "call \{rt} asm \{se}\"\{llvm_string_escape(tmpl)}\", \"\{llvm_string_escape(cons.join(","))}\"(\{args.join(", ")})"
  if rt == "void" {
    self.emit(call)
    return
  }
  let r = self.fresh()
  self.emit("\{r} = \{call}")
  if direct_outs.length() == 1 {
    let (e, ty) = direct_outs[0]
    self.store(r, self.addr(e), ty, lval_align(e))
  } else {
    for k, d in direct_outs {
      let (e, ty) = d
      let v = self.fresh()
      self.emit("\{v} = extractvalue \{rt} \{r}, \{k}")
      self.store(v, self.addr(e), ty, lval_align(e))
    }
  }
}

///|
/// __builtin_{add,sub,mul}_overflow(a, b, &r): r = a op b truncated to r's
/// type; the result is whether the exact value does not fit in r.
fn IRGen::overflow_builtin(self : IRGen, n : Node) -> String {
  let op = n.builtin.view(start_offset=9).to_string()
  let ta = n.args[0].t()
  let tb = n.args[1].t()
  let tr = n.args[2].t().elem()
  let a = self.expr(n.args[0])
  let b = self.expr(n.args[1])
  let p = self.expr(n.args[2])
  let same = fn(x : CType, y : CType) {
    x.size == y.size && x.is_unsigned == y.is_unsigned
  }
  if same(ta, tr) && same(tb, tr) {
    let ty = tr.llty()
    let sign = if tr.is_unsigned { "u" } else { "s" }
    let f = "llvm.\{sign}\{op}.with.overflow.\{ty}"
    let pair = "{ \{ty}, i1 }"
    let r = self.call_intr(pair, f, [a, b], [ty, ty])
    let v = self.fresh()
    self.emit("\{v} = extractvalue \{pair} \{r}, 0")
    self.store(v, p, tr, tr.align)
    let o = self.fresh()
    self.emit("\{o} = extractvalue \{pair} \{r}, 1")
    return self.i1_to(o, ty_bool())
  }
  if ta.size > 8 || tb.size > 8 || tr.size > 8 {
    error_tok(n.tok, "__builtin_\{op}_overflow: mixed operand types wider than 64 bits are not supported")
  }
  // Mixed types, all <= 64 bits: the exact value fits in i128, except an
  // unsigned*unsigned product, which is computed as u64 with an overflow bit.
  let wide = fn(v : String, t : CType) {
    let ty = t.llty()
    let w = self.fresh()
    let ext = if t.is_unsigned { "zext" } else { "sext" }
    self.emit("\{w} = \{ext} \{ty} \{v} to i128")
    w
  }
  let mut ovf = "false"
  let exact = if op == "mul" && ta.is_unsigned && tb.is_unsigned {
    let za = self.fresh()
    self.emit("\{za} = zext \{ta.llty()} \{a} to i64")
    let zb = self.fresh()
    self.emit("\{zb} = zext \{tb.llty()} \{b} to i64")
    let pair = "{ i64, i1 }"
    let r = self.call_intr(pair, "llvm.umul.with.overflow.i64", [za, zb], ["i64", "i64"])
    let v = self.fresh()
    self.emit("\{v} = extractvalue \{pair} \{r}, 0")
    let o = self.fresh()
    self.emit("\{o} = extractvalue \{pair} \{r}, 1")
    ovf = o
    let w = self.fresh()
    self.emit("\{w} = zext i64 \{v} to i128")
    w
  } else {
    let wa = wide(a, ta)
    let wb = wide(b, tb)
    let w = self.fresh()
    self.emit("\{w} = \{op} i128 \{wa}, \{wb}")
    w
  }
  let rty = tr.llty()
  let v = self.fresh()
  self.emit("\{v} = trunc i128 \{exact} to \{rty}")
  self.store(v, p, tr, tr.align)
  let back = wide(v, tr)
  let ne = self.fresh()
  self.emit("\{ne} = icmp ne i128 \{back}, \{exact}")
  let o = self.fresh()
  self.emit("\{o} = or i1 \{ne}, \{ovf}")
  self.i1_to(o, ty_bool())
}
