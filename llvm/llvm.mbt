// MoonBit bindings to libLLVM (LLVM-C API) through native FFI.
// The C stub in llvm_stub.c only marshals strings and out-params.

///|
#external
pub type Context

///|
#external
pub type Module

///|
#external
pub type TargetMachine

///|
fn cstr(s : String) -> Bytes {
  let b = @utf8.encode(s)
  b + Bytes::make(1, b'\x00')
}

///|
extern "C" fn lc_last_error() -> Bytes = "lc_last_error"

///|
extern "C" fn lc_init() = "lc_init"

///|
extern "C" fn lc_context_create() -> Context = "lc_context_create"

///|
extern "C" fn lc_is_null_m(p : Module) -> Int32 = "lc_is_null"

///|
extern "C" fn lc_is_null_tm(p : TargetMachine) -> Int32 = "lc_is_null"

///|
#borrow(text, name)
extern "C" fn lc_parse_ir(
  ctx : Context,
  text : Bytes,
  len : Int32,
  name : Bytes,
) -> Module = "lc_parse_ir"

///|
#borrow(path)
extern "C" fn lc_parse_file(ctx : Context, path : Bytes) -> Module = "lc_parse_file"

///|
extern "C" fn lc_link(dst : Module, src : Module) -> Int32 = "lc_link"

///|
extern "C" fn lc_verify(m : Module) -> Int32 = "lc_verify"

///|
#borrow(triple, cpu, features)
extern "C" fn lc_target_machine(
  triple : Bytes,
  cpu : Bytes,
  features : Bytes,
  opt : Int32,
  pic : Int32,
) -> TargetMachine = "lc_target_machine"

///|
extern "C" fn lc_set_target(m : Module, tm : TargetMachine) = "lc_set_target"

///|
#borrow(pipeline)
extern "C" fn lc_run_passes(
  m : Module,
  pipeline : Bytes,
  tm : TargetMachine,
) -> Int32 = "lc_run_passes"

///|
#borrow(path)
extern "C" fn lc_emit(
  tm : TargetMachine,
  m : Module,
  path : Bytes,
  kind : Int32,
) -> Int32 = "lc_emit"

///|
#borrow(path)
extern "C" fn lc_write_ir(m : Module, path : Bytes) -> Int32 = "lc_write_ir"

///|
#borrow(path)
extern "C" fn lc_write_bc(m : Module, path : Bytes) -> Int32 = "lc_write_bc"

///|
#borrow(cmd)
extern "C" fn lc_system(cmd : Bytes) -> Int32 = "lc_system"

///|
extern "C" fn lc_now_ns() -> Int64 = "lc_now_ns"

///|
#derive(Debug)
pub(all) suberror LLVMError {
  LLVMError(String)
}

///|
fn last_error() -> String {
  @utf8.decode_lossy(lc_last_error())
}

///|
let initialized : Ref[Bool] = { val: false, }

///|
pub fn initialize() -> Unit {
  if !initialized.val {
    lc_init()
    initialized.val = true
  }
}

///|
pub fn Context::new() -> Context {
  initialize()
  lc_context_create()
}

///|
/// Parse textual LLVM IR produced by the MoonBit C frontend.
pub fn Context::parse_ir(
  self : Context,
  text : String,
  name : String,
) -> Module raise LLVMError {
  let b = @utf8.encode(text)
  let m = lc_parse_ir(self, b, b.length(), cstr(name))
  if lc_is_null_m(m) != 0 {
    raise LLVMError("parse IR \{name}: \{last_error()}")
  }
  m
}

///|
/// Parse a .bc or .ll file (e.g. clang++ -emit-llvm output for C++ units).
pub fn Context::parse_file(
  self : Context,
  path : String,
) -> Module raise LLVMError {
  let m = lc_parse_file(self, cstr(path))
  if lc_is_null_m(m) != 0 {
    raise LLVMError("parse \{path}: \{last_error()}")
  }
  m
}

///|
/// Link `src` into `self`; `src` is consumed.
pub fn Module::link(self : Module, src : Module) -> Unit raise LLVMError {
  if lc_link(self, src) != 0 {
    raise LLVMError("link modules failed")
  }
}

///|
pub fn Module::verify(self : Module) -> Unit raise LLVMError {
  if lc_verify(self) != 0 {
    raise LLVMError("verify: \{last_error()}")
  }
}

///|
pub fn TargetMachine::host(
  triple~ : String = "",
  opt~ : Int32 = 2,
  cpu~ : String = "native",
  features~ : String = "native",
  pic~ : Bool = true,
) -> TargetMachine raise LLVMError {
  initialize()
  let tm = lc_target_machine(
    cstr(triple),
    cstr(cpu),
    cstr(features),
    opt,
    if pic {
      1
    } else {
      0
    },
  )
  if lc_is_null_tm(tm) != 0 {
    raise LLVMError("target machine: \{last_error()}")
  }
  tm
}

///|
pub fn Module::set_target(self : Module, tm : TargetMachine) -> Unit {
  lc_set_target(self, tm)
}

///|
/// Run a new-pass-manager pipeline, e.g. "default<O2>" or "function(sroa,instcombine)".
pub fn Module::run_passes(
  self : Module,
  pipeline : String,
  tm : TargetMachine,
) -> Unit raise LLVMError {
  if lc_run_passes(self, cstr(pipeline), tm) != 0 {
    raise LLVMError("passes \{pipeline}: \{last_error()}")
  }
}

///|
pub fn Module::emit_object(
  self : Module,
  tm : TargetMachine,
  path : String,
) -> Unit raise LLVMError {
  if lc_emit(tm, self, cstr(path), 0) != 0 {
    raise LLVMError("emit \{path}: \{last_error()}")
  }
}

///|
pub fn Module::emit_asm(
  self : Module,
  tm : TargetMachine,
  path : String,
) -> Unit raise LLVMError {
  if lc_emit(tm, self, cstr(path), 1) != 0 {
    raise LLVMError("emit \{path}: \{last_error()}")
  }
}

///|
pub fn Module::write_ir(self : Module, path : String) -> Unit raise LLVMError {
  if lc_write_ir(self, cstr(path)) != 0 {
    raise LLVMError("write \{path}: \{last_error()}")
  }
}

///|
pub fn Module::write_bitcode(
  self : Module,
  path : String,
) -> Unit raise LLVMError {
  if lc_write_bc(self, cstr(path)) != 0 {
    raise LLVMError("write \{path}")
  }
}

///|
/// Run an external program (linker, clang++ as C++ frontend). Returns exit code.
pub fn system(cmd : String) -> Int32 {
  lc_system(cstr(cmd))
}

///|
pub fn now_ns() -> Int64 {
  lc_now_ns()
}

///|
pub impl Show for LLVMError with fn output(self, logger) {
  match self {
    LLVMError(s) => logger.write_string(s)
  }
}

///|
extern "C" fn lc_print_module(m : Module) -> Int32 = "lc_print_module"

///|
#borrow(out)
extern "C" fn lc_text_copy(out : Bytes, len : Int32) = "lc_text_copy"

///|
#borrow(keep)
extern "C" fn lc_internalize(m : Module, keep : Bytes) -> Int32 = "lc_internalize"

///|
/// Textual IR of the module (for MoonBit-side IR passes).
pub fn Module::to_text(self : Module) -> String {
  let n = lc_print_module(self)
  let b = Bytes::make(n, b'\x00')
  lc_text_copy(b, n)
  let sb = StringBuilder()
  for x in b {
    sb.write_char(Int32::unsafe_to_char(x.to_int()))
  }
  sb.to_string()
}

///|
/// Closed-world assumption: give every defined symbol not in `keep`
/// internal linkage. Returns the number of symbols internalized.
pub fn Module::internalize(self : Module, keep : Array[String]) -> Int32 {
  lc_internalize(self, cstr("," + keep.join(",") + ","))
}

///|
#borrow(m, key, value)
extern "C" fn lc_fn_attr_all(m : Module, key : Bytes, value : Bytes) -> Int32 = "lc_fn_attr_all"

///|
#borrow(m, key)
extern "C" fn lc_fn_attr_remove_all(m : Module, key : Bytes) = "lc_fn_attr_remove_all"

///|
#borrow(joined)
extern "C" fn lc_cl_options(joined : Bytes) = "lc_cl_options"

///|
/// Add an enum attribute (value = "") or a string attribute to every defined function.
pub fn Module::add_fn_attr(
  self : Module,
  key : String,
  value~ : String = "",
) -> Int32 {
  lc_fn_attr_all(self, cstr(key), cstr(value))
}

///|
pub fn Module::remove_fn_attr(self : Module, key : String) -> Unit {
  lc_fn_attr_remove_all(self, cstr(key))
}

///|
#borrow(inputs, out)
extern "C" fn lc_profdata_merge(inputs : Bytes, out : Bytes) -> Int32 = "lc_profdata_merge"

///|
/// Merge instrumentation profiles (.profraw/.profdata) into an indexed
/// .profdata in process (what `llvm-profdata merge` does).
pub fn profdata_merge(
  inputs : Array[String],
  out : String,
) -> Unit raise LLVMError {
  if lc_profdata_merge(cstr(inputs.join("\n")), cstr(out)) != 0 {
    raise LLVMError("profile merge: " + last_error())
  }
}

///|
extern "C" fn lc_llvm_libdir() -> Bytes = "lc_llvm_libdir"

///|
extern "C" fn lc_default_triple() -> Bytes = "lc_default_triple"

///|
/// The host's target triple (libLLVM's default), e.g. "aarch64-unknown-linux-gnu".
pub fn default_triple() -> String {
  @utf8.decode_lossy(lc_default_triple())
}

///|
/// Directory containing the loaded libLLVM shared library ("" if unknown).
pub fn llvm_libdir() -> String {
  @utf8.decode_lossy(lc_llvm_libdir())
}

///|
/// Set LLVM command-line options (once per process), e.g. "-pgo-test-profile-file=x".
pub fn set_cl_options(opts : Array[String]) -> Unit {
  if opts.length() > 0 {
    lc_cl_options(cstr(opts.join("\n")))
  }
}

///|
#borrow(m, pipeline, tm, prof)
extern "C" fn lc_run_passes_ex(
  m : Module,
  pipeline : Bytes,
  tm : TargetMachine,
  pgo : Int32,
  prof : Bytes,
  flags : Int32,
) -> Int32 = "lc_run_passes_ex"

///|
/// PassBuilder with PGO options (pgo: 0 none, 1 instr-gen, 2 instr-use,
/// 3 sample-use) and optional Polly registration (flags & 1).
pub fn Module::run_passes_ex(
  self : Module,
  pipeline : String,
  tm : TargetMachine,
  pgo~ : Int32 = 0,
  prof~ : String = "",
  polly~ : Bool = false,
) -> Unit raise LLVMError {
  let flags = if polly { 1 } else { 0 }
  if lc_run_passes_ex(self, cstr(pipeline), tm, pgo, cstr(prof), flags) != 0 {
    raise LLVMError("passes '\{pipeline}': \{last_error()}")
  }
}

///|
#borrow(path)
extern "C" fn lc_tm_bbsections(
  tm : TargetMachine,
  addrmap : Int32,
  mode : Int32,
  path : Bytes,
) -> Int32 = "lc_tm_bbsections"

///|
/// Propeller codegen options. `sections`: "" (none), "all", or a cluster
/// profile path (basic-block sections list). `addr_map` emits
/// SHT_LLVM_BB_ADDR_MAP for profile conversion.
pub fn TargetMachine::set_bb_sections(
  self : TargetMachine,
  addr_map~ : Bool,
  sections~ : String,
) -> Unit raise LLVMError {
  let mode = if sections == "" { 0 } else if sections == "all" { 1 } else { 2 }
  if lc_tm_bbsections(self, if addr_map { 1 } else { 0 }, mode, cstr(sections)) !=
    0 {
    raise LLVMError("basic block sections: \{last_error()}")
  }
}

///|
#borrow(path, outdir)
extern "C" fn lc_ar_split(path : Bytes, outdir : Bytes) -> Int32 = "lc_ar_split"

///|
#borrow(path)
extern "C" fn lc_file_is_bc(path : Bytes) -> Int32 = "lc_file_is_bc"

///|
#borrow(path, outdir)
extern "C" fn lc_ar_split_bc(path : Bytes, outdir : Bytes) -> Int32 = "lc_ar_split_bc"

///|
#borrow(path)
extern "C" fn lc_ar_native_sig(path : Bytes) -> Bytes = "lc_ar_native_sig"

///|
/// Like ar_split, but writes only the bitcode members.
pub fn ar_split_bitcode(path : String, outdir : String) -> Int32 {
  lc_ar_split_bc(cstr(path), cstr(outdir))
}

///|
/// Content hash (hex) of an archive's ELF members; "" if not an archive.
pub fn ar_native_sig(path : String) -> String {
  let b = lc_ar_native_sig(cstr(path))
  let sb = StringBuilder::new()
  for x in b {
    sb.write_char(x.to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
#borrow(m, key, vals)
extern "C" fn lc_fn_attr_remove_if(m : Module, key : Bytes, vals : Bytes) -> Int32 = "lc_fn_attr_remove_if"

///|
#borrow(m, keep)
extern "C" fn lc_internalize_rust(m : Module, keep : Bytes) -> Int32 = "lc_internalize_rust"

///|
/// Split an ar archive into `outdir/NNNNN.bc` (LLVM bitcode members) and
/// `outdir/NNNNN.o` (ELF members). Returns the number of bitcode members;
/// -1 if the file is not a readable archive.
pub fn ar_split(path : String, outdir : String) -> Int32 {
  lc_ar_split(cstr(path), cstr(outdir))
}

///|
pub fn file_is_bitcode(path : String) -> Bool {
  lc_file_is_bc(cstr(path)) != 0
}

///|
/// Remove string function attribute `key` where its value is in `vals`.
pub fn Module::remove_fn_attr_if(
  self : Module,
  key : String,
  vals : Array[String],
) -> Int32 {
  lc_fn_attr_remove_if(self, cstr(key), cstr("," + vals.join(",") + ","))
}

///|
/// Internalize defined Rust-mangled symbols except those in `keep`.
pub fn Module::internalize_rust(self : Module, keep : Array[String]) -> Int32 {
  lc_internalize_rust(self, cstr("," + keep.join(",") + ","))
}

///|
#borrow(m, allowed)
extern "C" fn lc_strip_features_subset(m : Module, allowed : Bytes) -> Int32 = "lc_strip_features_subset"

///|
#borrow(m)
extern "C" fn lc_wrap_fp128_intrinsics(m : Module) -> Int32 = "lc_wrap_fp128_intrinsics"

///|
/// Work around LLVM 19 crashing on constant-argument fp128 math intrinsics
/// in the inliner: calls go through noinline wrappers. Returns how many.
pub fn Module::wrap_fp128_intrinsics(self : Module) -> Int32 {
  lc_wrap_fp128_intrinsics(self)
}

///|
#borrow(m, sec)
extern "C" fn lc_section_strings(m : Module, sec : Bytes) -> Bytes = "lc_section_strings"

///|
/// NUL-separated strings in the initializers of globals placed in section
/// `sec` (Swift's ".swift1_autolink_entries" linker flags).
pub fn Module::section_strings(self : Module, sec : String) -> Array[String] {
  let b = lc_section_strings(self, cstr(sec))
  let out = []
  let sb = StringBuilder::new()
  for x in b {
    if x == b'\x00' {
      if sb.to_string() != "" {
        out.push(sb.to_string())
      }
      sb.reset()
    } else {
      sb.write_char(x.to_int().unsafe_to_char())
    }
  }
  out
}

///|
#borrow(m)
extern "C" fn lc_drop_callsite_noinline(m : Module) -> Int32 = "lc_drop_callsite_noinline"

///|
/// Remove call-site `noinline` where the callee is not itself noinline.
pub fn Module::drop_callsite_noinline(self : Module) -> Int32 {
  lc_drop_callsite_noinline(self)
}

///|
extern "C" fn lc_host_features() -> Bytes = "lc_host_features"

///|
/// Drop "target-features" where every feature is enabled one in `allowed`.
pub fn Module::strip_features_subset(
  self : Module,
  allowed : Array[String],
) -> Int32 {
  lc_strip_features_subset(self, cstr("," + allowed.join(",") + ","))
}

///|
/// Host CPU features, e.g. "+sse2,+cx16,-avx512f,...".
pub fn host_features() -> String {
  let b = lc_host_features()
  let sb = StringBuilder::new()
  for x in b {
    sb.write_char(x.to_int().unsafe_to_char())
  }
  sb.to_string()
}
