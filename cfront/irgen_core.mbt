// LLVM IR (textual) generation from the typed AST. The output is parsed by
// libLLVM in-process (see ../llvm) and then optimised/emitted.

///|
pub(all) struct GenOptions {
  mut implicit_restrict : Bool // profile: no-pointer-aliasing => noalias params
  mut common_symbols : Bool // -fcommon semantics for tentative definitions
  mut module_name : String
  mut soa_structs : Array[String] // profile: forced AoS->SoA for these struct tags
  mut const_globals : Bool // profile: never-written globals become constant
  mut wrapv : Bool // -fwrapv / -fno-strict-overflow: no nsw on signed arithmetic
  soa_disabled_fns : Map[String, Bool] // functions where the linter refused SoA
  mut debug_lines : Bool // -g / sanitizers / AutoFDO: DWARF line tables
  mut field_reorder : Bool // profile opt.field-reorder
  mut fp_flags : String // "" | "contract" (-ffp-contract=fast, opt.stoke-apply) | "fast" (-ffast-math)
  mut strict_aliasing : Bool // C type-based aliasing rules => !tbaa (off: -fno-strict-aliasing)
  mut ubsan : Bool // -fsanitize=undefined: overflow / div / shift checks
  mut ubsan_abort : Bool // -fno-sanitize-recover
  mut comp_dir : String
  mut restricted_file : Bool // profile [restricted].files matched this file
  mut restricted_fns : Array[String] // profile [restricted].functions
  mut restricted_soa : Bool // SoA for internal arrays used only by restricted code
  mut field_split : Bool // opt.field-split: hot/cold split of internal struct arrays (any code)
}

///|
pub fn GenOptions::default() -> GenOptions {
  {
    implicit_restrict: false,
    common_symbols: true,
    module_name: "m",
    soa_structs: [],
    const_globals: false,
    wrapv: false,
    soa_disabled_fns: {},
    debug_lines: false,
    field_reorder: false,
    fp_flags: "",
    strict_aliasing: true,
    ubsan: false,
    ubsan_abort: false,
    comp_dir: ".",
    restricted_file: false,
    restricted_fns: [],
    restricted_soa: true,
    field_split: false,
  }
}

///|
struct IRGen {
  opts : GenOptions
  out : StringBuilder
  mutable_refs : Map[String, Obj] // llname -> obj referenced
  defined : Map[String, Bool]
  by_llname : Map[String, Obj]
  intrinsics : Map[String, String]
  ctors : Array[String]
  dtors : Array[String]
  // per function
  mut fb : StringBuilder
  mut allocas : StringBuilder
  mut tmp : Int32
  mut terminated : Bool
  mut cur_fn : Obj?
  mut sret : String
  mut cur_block : String
  mut label_addr_taken : Array[String]
  local_names : Map[String, String]
  soa_params : Map[String, Obj]
  soa_slots : Map[String, String] // "param.llname/field" -> alloca
  const_set : Map[String, Bool]
  mut gsoa : Map[String, GSoa] // restricted-mode SoA arrays
  mut any_restricted : Bool
  // debug line info
  mut cur_line : Int32
  mut cur_col : Int32
  mut cur_sp : Int32
  mut cur_fn_file : Int32
  md : StringBuilder
  mut md_next : Int32
  loc_cache : Map[String, Int32]
  dfiles : Map[String, Int32]
  ub_globals : StringBuilder
  mut ub_next : Int32
  ub_types : Map[String, String]
}

///|
fn IRGen::new(opts : GenOptions) -> IRGen {
  {
    opts,
    out: StringBuilder(),
    mutable_refs: {},
    defined: {},
    by_llname: {},
    intrinsics: {},
    ctors: [],
    dtors: [],
    fb: StringBuilder(),
    allocas: StringBuilder(),
    tmp: 0,
    terminated: false,
    cur_fn: None,
    sret: "",
    cur_block: "entry",
    label_addr_taken: [],
    local_names: {},
    soa_params: {},
    soa_slots: {},
    const_set: {},
    gsoa: {},
    any_restricted: false,
    cur_line: 0,
    cur_col: 0,
    cur_sp: -1,
    cur_fn_file: -1,
    md: StringBuilder(),
    md_next: 40,
    loc_cache: {},
    dfiles: {},
    ub_globals: StringBuilder(),
    ub_next: 0,
    ub_types: {},
  }
}

///|
fn IRGen::fresh(self : IRGen) -> String {
  self.tmp += 1
  "%t\{self.tmp}"
}

///|
fn IRGen::fresh_label(self : IRGen, hint : String) -> String {
  self.tmp += 1
  "\{hint}\{self.tmp}"
}

///|
fn IRGen::emit(self : IRGen, s : String) -> Unit {
  if self.terminated {
    let l = self.fresh_label("dead")
    self.fb.write_string("\{l}:\n")
    self.cur_block = l
    self.terminated = false
  }
  self.fb.write_string("  ")
  self.fb.write_string(s)
  if self.cur_sp >= 0 {
    self.fb.write_string(", !dbg !\{self.dbg_loc()}")
  }
  self.fb.write_char('\n')
}

///|
fn IRGen::new_md(self : IRGen, body : String) -> Int32 {
  let id = self.md_next
  self.md_next += 1
  self.md.write_string("!\{id} = \{body}\n")
  id
}

///|
fn IRGen::dbg_file(self : IRGen, name : String) -> Int32 {
  match self.dfiles.get(name) {
    Some(i) => i
    None => {
      let i = self.new_md(
        "!DIFile(filename: \"\{llvm_string_escape(name)}\", directory: \"\{llvm_string_escape(self.opts.comp_dir)}\")",
      )
      self.dfiles[name] = i
      i
    }
  }
}

///|
fn IRGen::dbg_loc(self : IRGen) -> Int32 {
  let key = "\{self.cur_sp}:\{self.cur_line}"
  match self.loc_cache.get(key) {
    Some(i) => i
    None => {
      let i = self.new_md(
        "!DILocation(line: \{self.cur_line}, column: 1, scope: !\{self.cur_sp})",
      )
      self.loc_cache[key] = i
      i
    }
  }
}

///|
fn IRGen::at(self : IRGen, t : Token) -> Unit {
  if self.cur_sp >= 0 {
    let tk = match t.origin {
      Some(o) => o
      None => t
    }
    if tk.line > 0 && tk.file.idx == self.cur_fn_file {
      self.cur_line = tk.line
    }
  }
}

///|
fn IRGen::emit_term(self : IRGen, s : String) -> Unit {
  self.emit(s)
  self.terminated = true
}

///|
fn IRGen::label(self : IRGen, l : String) -> Unit {
  if !self.terminated {
    self.fb.write_string("  br label %\{l}\n")
  }
  self.fb.write_string("\{l}:\n")
  self.cur_block = l
  self.terminated = false
}

///|
fn IRGen::br(self : IRGen, l : String) -> Unit {
  self.emit_term("br label %\{l}")
}

///|
fn quote_name(s : String) -> String {
  let mut ok = s.length() > 0
  for i in 0..<s.length() {
    let c = s.at(i).to_int()
    if !((is_ident2(c) && c < 128) || c == '.' || c == '-') {
      ok = false
    }
  }
  if ok && is_digit(s.at(0).to_int()) {
    ok = false
  }
  if ok {
    s
  } else {
    let sb = StringBuilder()
    sb.write_char('"')
    for i in 0..<s.length() {
      let c = s.at(i).to_int()
      if c == '"' || c == '\\' || c < 32 || c >= 127 {
        sb.write_string("\\" + hex2(c))
      } else {
        sb.write_char(Int32::unsafe_to_char(c))
      }
    }
    sb.write_char('"')
    sb.to_string()
  }
}

///|
fn hex2(c : Int32) -> String {
  let d = "0123456789ABCDEF"
  d.view(start_offset=(c >> 4) & 15, end_offset=((c >> 4) & 15) + 1).to_string() +
  d.view(start_offset=c & 15, end_offset=(c & 15) + 1).to_string()
}

///|
fn IRGen::gname(self : IRGen, o : Obj) -> String {
  if !o.is_local {
    self.mutable_refs[o.llname] = o
  }
  "@" + quote_name(o.llname)
}

///|
fn IRGen::lname(self : IRGen, o : Obj) -> String {
  ignore(self)
  "%" + quote_name(o.llname)
}

///|
fn hex64(v : Int64) -> String {
  let d = "0123456789ABCDEF"
  let sb = StringBuilder()
  for i in 0..<16 {
    let nib = ((v >> ((15 - i) * 4)) & 15L).to_int()
    sb.write_string(d.view(start_offset=nib, end_offset=nib + 1).to_string())
  }
  sb.to_string()
}

///|
fn hex16(v : Int64) -> String {
  hex64(v).view(start_offset=12).to_string()
}

///|
fn float_const(ty : CType, v : Double) -> String {
  match ty.kind {
    TFloat => {
      let f = Float::from_double(v).to_double()
      "0x" + hex64(f.reinterpret_as_int64())
    }
    TLDouble =>
      if is_a64() {
        let (lo, hi) = double_to_quad(v)
        "0xL" + hex64(lo) + hex64(hi)
      } else {
        let (lo, hi) = double_to_x87(v)
        "0xK" + hex16(hi) + hex64(lo)
      }
    _ => "0x" + hex64(v.reinterpret_as_int64())
  }
}

///|
fn zero_of(ty : CType) -> String {
  if ty.is_flonum() {
    float_const(ty, 0.0)
  } else if ty.kind == TPtr || ty.kind == TFunc {
    "null"
  } else {
    "0"
  }
}

///|
fn IRGen::intrinsic(self : IRGen, name : String, decl : String) -> Unit {
  self.intrinsics[name] = decl
}

///|
fn IRGen::memcpy(
  self : IRGen,
  dst : String,
  src : String,
  size : Int32,
  align : Int32,
) -> Unit {
  self.intrinsic(
    "llvm.memcpy.p0.p0.i64", "declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)",
  )
  ignore(align)
  self.emit(
    "call void @llvm.memcpy.p0.p0.i64(ptr \{dst}, ptr \{src}, i64 \{size}, i1 false)",
  )
}

///|
fn IRGen::memset0(self : IRGen, dst : String, size : String) -> Unit {
  self.intrinsic(
    "llvm.memset.p0.i64", "declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)",
  )
  self.emit(
    "call void @llvm.memset.p0.i64(ptr \{dst}, i8 0, i64 \{size}, i1 false)",
  )
}

///|
fn IRGen::alloca_tmp(self : IRGen, ty : CType) -> String {
  let n = self.fresh()
  let sz = ty.size.max(16)
  self.allocas.write_string(
    "  \{n} = alloca [\{sz} x i8], align \{ty.align.max(8)}\n",
  )
  n
}

// ---------------------------------------------------------------------------
// x86-64 SysV argument classification

///|
#derive(Eq)
enum ArgClass {
  AIgnore
  ADirect // scalar passed directly
  ACoerce(Array[String]) // struct split into eightbytes (llvm types)
  AMemory // byval / sret
  AAgg(String, Int32, String) // AAPCS64: one IR value (type, bytes it stores, attributes)
  AIndirect // AAPCS64: pointer to a caller-made copy
}

///|
fn flatten_fields(
  ty : CType,
  base : Int32,
  out : Array[(Int32, CType)],
) -> Bool {
  // returns false if an unaligned field is found
  match ty.kind {
    TStruct | TUnion => {
      for m in ty.members {
        if m.is_bitfield {
          out.push((base + m.offset, m.ty))
          continue
        }
        if m.ty.align > 0 && (base + m.offset) % m.ty.align != 0 {
          return false
        }
        if !flatten_fields(m.ty, base + m.offset, out) {
          return false
        }
      }
      true
    }
    TArray => {
      for i in 0..<ty.array_len.max(0) {
        if !flatten_fields(ty.elem(), base + i * ty.elem().size, out) {
          return false
        }
      }
      true
    }
    _ => {
      out.push((base, ty))
      true
    }
  }
}

///|
fn classify(ty : CType) -> ArgClass {
  match ty.kind {
    TVoid => AIgnore
    TStruct | TUnion | TArray => {
      if ty.size == 0 {
        return AIgnore
      }
      if ty.size > 16 {
        return AMemory
      }
      let fields = []
      if !flatten_fields(ty, 0, fields) {
        return AMemory
      }
      for f in fields {
        if f.1.kind == TLDouble {
          return AMemory
        }
      }
      let parts = []
      let mut off = 0
      while off < ty.size {
        let n = (ty.size - off).min(8)
        let mut all_sse = true
        let mut has_any = false
        let mut nfloat = 0
        for f in fields {
          let (fo, ft) = f
          if fo >= off && fo < off + 8 {
            has_any = true
            if !ft.is_flonum() {
              all_sse = false
            }
            if ft.kind == TFloat {
              nfloat += 1
            }
          }
        }
        if has_any && all_sse {
          if n <= 4 || (nfloat == 1 && n <= 4) {
            parts.push("float")
          } else if nfloat >= 2 {
            parts.push("<2 x float>")
          } else if nfloat == 1 {
            // float followed by padding up to 8 bytes
            parts.push(if n > 4 { "<2 x float>" } else { "float" })
          } else {
            parts.push("double")
          }
        } else {
          parts.push(
            match n {
              8 => "i64"
              _ => "i\{n * 8}"
            },
          )
        }
        off += 8
      }
      ACoerce(parts)
    }
    _ => ADirect
  }
}

///|
fn is_sse_part(t : String) -> Bool {
  t == "float" || t == "double" || t == "<2 x float>"
}

///|
fn ext_attr(ty : CType) -> String {
  // AAPCS64 leaves the upper bits of small integers unspecified (callee
  // extends), and clang/GCC emit no extension attribute there
  if is_a64() {
    return ""
  }
  match ty.kind {
    TBool => " zeroext"
    TChar | TShort => if ty.is_unsigned { " zeroext" } else { " signext" }
    _ => ""
  }
}

///|
/// Lowered signature: (return llvm type, ret class, param descriptors)
struct Lowered {
  ret_ty : String
  ret_class : ArgClass
  sret : Bool
  params : Array[(CType, ArgClass)] // per C param
}

///|
fn lower_sig(fty : CType, arg_types : Array[CType]) -> Lowered {
  if is_a64() {
    return a64_lower_sig(fty, arg_types)
  }
  let rt = fty.ret()
  let rc = classify(rt)
  let mut gpr = 6
  let mut sse = 8
  let mut sret = false
  let ret_ty = match rc {
    AIgnore => "void"
    ADirect => rt.llty()
    ACoerce(parts) =>
      if parts.length() == 1 {
        parts[0]
      } else {
        "{ " + parts[0] + ", " + parts[1] + " }"
      }
    AMemory => {
      sret = true
      gpr -= 1
      "void"
    }
    AAgg(_, _, _) | AIndirect => "void"
  }
  let params = []
  for t in arg_types {
    let c = classify(t)
    match c {
      ADirect =>
        if t.is_flonum() && t.kind != TLDouble {
          sse -= 1
        } else if t.kind != TLDouble {
          gpr -= if t.kind == TInt128 { 2 } else { 1 }
        }
      ACoerce(parts) => {
        let mut ng = 0
        let mut ns = 0
        for p in parts {
          if is_sse_part(p) {
            ns += 1
          } else {
            ng += 1
          }
        }
        if ng <= gpr && ns <= sse {
          gpr -= ng
          sse -= ns
        } else {
          params.push((t, AMemory))
          continue
        }
      }
      _ => ()
    }
    params.push((t, c))
  }
  { ret_ty, ret_class: rc, sret, params, }
}

///|
fn IRGen::fn_decl_sig(self : IRGen, o : Obj) -> String {
  ignore(self)
  let fty = o.ty
  if !fty.has_proto && fty.params.length() == 0 {
    let lw = lower_sig(fty, [])
    let ra = if lw.ret_class == ADirect { ext_attr(fty.ret()) } else { "" }
    return "\{ra} \{lw.ret_ty} @\{quote_name(o.llname)}(...)"
  }
  let lw = lower_sig(fty, fty.params)
  let ps = []
  if lw.sret {
    ps.push(
      "ptr sret([\{fty.ret().size} x i8]) align \{fty.ret().align.max(8)}",
    )
  }
  for p in lw.params {
    let (t, c) = p
    match c {
      ADirect => ps.push(t.llty() + ext_attr(t))
      ACoerce(parts) =>
        for x in parts {
          ps.push(x)
        }
      AMemory => ps.push("ptr byval([\{t.size} x i8]) align \{t.align.max(8)}")
      AAgg(lt, _, attr) => ps.push(lt + attr)
      AIndirect => ps.push("ptr")
      AIgnore => ()
    }
  }
  if fty.is_variadic || !fty.has_proto {
    ps.push("...")
  }
  let ra = if lw.ret_class == ADirect { ext_attr(fty.ret()) } else { "" }
  "\{ra} \{lw.ret_ty} @\{quote_name(o.llname)}(\{ps.join(", ")})"
}

// ---------------------------------------------------------------------------
// Globals

///|
fn escape_bytes(b : Bytes, start : Int32, end : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("c\"")
  for i in start..<end {
    let c = b[i].to_int()
    if c >= 32 && c < 127 && c != '"' && c != '\\' {
      sb.write_char(Int32::unsafe_to_char(c))
    } else {
      sb.write_char('\\')
      sb.write_string(hex2(c))
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
fn all_zero(b : Bytes) -> Bool {
  for x in b {
    if x != b'\x00' {
      return false
    }
  }
  true
}

///|
fn IRGen::global_init(self : IRGen, o : Obj) -> (String, String) {
  // returns (llvm type, initializer)
  let size = o.ty.size.max(0)
  if !o.has_init || o.init_data.length() == 0 {
    return ("[\{size} x i8]", "zeroinitializer")
  }
  if o.rels.length() == 0 {
    if all_zero(o.init_data) {
      return ("[\{size} x i8]", "zeroinitializer")
    }
    return (
      "[\{size} x i8]",
      escape_bytes(o.init_data, 0, o.init_data.length()),
    )
  }
  let rels = o.rels.copy()
  rels.sort_by((a, b) => a.offset - b.offset)
  let tys = []
  let vals = []
  let mut pos = 0
  for r in rels {
    if r.offset > pos {
      tys.push("[\{r.offset - pos} x i8]")
      vals.push(
        "[\{r.offset - pos} x i8] " + escape_bytes(o.init_data, pos, r.offset),
      )
    }
    let target = if r.label.has_prefix("\u{1}BA") {
      let (fname, node) = label_vals[try! @string.parse_int(
          r.label.view(start_offset=3),
        )]
      match self.by_llname.get(fname) {
        Some(t) => self.mutable_refs[t.llname] = t
        None => ()
      }
      "blockaddress(@\{quote_name(fname)}, %\{node.unique_label})"
    } else {
      match self.by_llname.get(r.label) {
        Some(t) => self.gname(t)
        None => "@" + quote_name(r.label)
      }
    }
    if r.addend == 0L {
      vals.push("ptr " + target)
    } else {
      vals.push("ptr getelementptr (i8, ptr \{target}, i64 \{r.addend})")
    }
    tys.push("ptr")
    pos = r.offset + 8
  }
  if pos < size {
    tys.push("[\{size - pos} x i8]")
    vals.push("[\{size - pos} x i8] " + escape_bytes(o.init_data, pos, size))
  }
  ("<{ " + tys.join(", ") + " }>", "<{ " + vals.join(", ") + " }>")
}

///|
fn IRGen::emit_global(self : IRGen, o : Obj) -> Unit {
  let name = "@" + quote_name(o.llname)
  if o.alias_of != "" {
    self.out.write_string(
      "\{name} = alias i8, ptr @\{quote_name(o.alias_of)}\n",
    )
    return
  }
  let tls = if o.is_tls { "thread_local " } else { "" }
  let align = o.align.max(o.ty.align).max(1)
  if !o.is_definition || (o.is_extern && !o.has_init) {
    let lk = if o.is_weak { "extern_weak" } else { "external" }
    self.out.write_string("\{name} = \{lk} \{tls}global i8, align \{align}\n")
    return
  }
  let (ty, init) = self.global_init(o)
  let mut linkage = if o.is_static {
    "internal "
  } else if o.is_weak {
    "weak "
  } else if o.is_tentative &&
    !o.has_init &&
    self.opts.common_symbols &&
    !o.is_tls &&
    o.section == "" &&
    !self.const_set.contains(o.llname) {
    "common "
  } else {
    ""
  }
  if o.llname.has_prefix("__lc.anon.") {
    linkage = "private unnamed_addr "
  }
  let kind = if o.is_const_data || self.const_set.contains(o.llname) {
    "constant"
  } else {
    "global"
  }
  let sec = if o.section != "" { ", section \"\{o.section}\"" } else { "" }
  self.out.write_string(
    "\{name} = \{linkage}\{tls}\{kind} \{ty} \{init}\{sec}, align \{align}\n",
  )
}
