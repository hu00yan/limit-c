// Thin C glue between MoonBit and the LLVM-C API (libLLVM-19).
// Only marshalling lives here: strings, out-params and error messages.
// All pipeline decisions are made in MoonBit.
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include "moonbit.h"
#include <llvm-c/Core.h>
#include <llvm-c/IRReader.h>
#include <llvm-c/BitReader.h>
#include <llvm-c/BitWriter.h>
#include <llvm-c/Linker.h>
#include <llvm-c/Analysis.h>
#include <llvm-c/Target.h>
#include <llvm-c/TargetMachine.h>
#include <llvm-c/Transforms/PassBuilder.h>

static char *lc_err = NULL;
static void set_err(char *m) { if (lc_err) LLVMDisposeMessage(lc_err); lc_err = m; }

MOONBIT_FFI_EXPORT moonbit_bytes_t lc_last_error(void) {
  const char *e = lc_err ? lc_err : "";
  size_t n = strlen(e);
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, e, n);
  return b;
}

// Targets are referenced weakly: a libLLVM built without one of them (e.g. a
// custom X86-only build for --mlgo-regalloc) still loads; using the missing
// target then fails with LLVM's "No available targets" error.
#define LC_TARGETS(X) X(X86) X(AArch64)
#define LC_WEAK(T) _Pragma(LC_STR(weak LLVMInitialize##T##TargetInfo)) _Pragma(LC_STR(weak LLVMInitialize##T##Target)) \
  _Pragma(LC_STR(weak LLVMInitialize##T##TargetMC)) _Pragma(LC_STR(weak LLVMInitialize##T##AsmPrinter)) \
  _Pragma(LC_STR(weak LLVMInitialize##T##AsmParser))
#define LC_STR(x) #x
LC_TARGETS(LC_WEAK)
#define LC_INIT(T) if (LLVMInitialize##T##Target && LLVMInitialize##T##TargetInfo && LLVMInitialize##T##TargetMC && \
                       LLVMInitialize##T##AsmPrinter && LLVMInitialize##T##AsmParser) { \
    LLVMInitialize##T##TargetInfo(); LLVMInitialize##T##Target(); LLVMInitialize##T##TargetMC(); \
    LLVMInitialize##T##AsmPrinter(); LLVMInitialize##T##AsmParser(); }
MOONBIT_FFI_EXPORT void lc_init(void) {
  LC_TARGETS(LC_INIT)
}

// Default target triple of the loaded libLLVM (the host's).
MOONBIT_FFI_EXPORT moonbit_bytes_t lc_default_triple(void) {
  char *t = LLVMGetDefaultTargetTriple();
  size_t n = strlen(t);
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, t, n);
  LLVMDisposeMessage(t);
  return b;
}

MOONBIT_FFI_EXPORT void *lc_context_create(void) { return LLVMContextCreate(); }

static int is_null(void *p) { return p == NULL; }
MOONBIT_FFI_EXPORT int lc_is_null(void *p) { return is_null(p); }

// Parse textual IR held in a MoonBit Bytes (not NUL-terminated).
MOONBIT_FFI_EXPORT void *lc_parse_ir(void *ctx, moonbit_bytes_t text, int len, moonbit_bytes_t name) {
  LLVMMemoryBufferRef buf = LLVMCreateMemoryBufferWithMemoryRangeCopy((const char *)text, (size_t)len, (const char *)name);
  LLVMModuleRef m = NULL; char *msg = NULL;
  if (LLVMParseIRInContext((LLVMContextRef)ctx, buf, &m, &msg)) { set_err(msg); return NULL; }
  return m;
}

// Parse a bitcode or textual IR file from disk (clang++ -emit-llvm output).
MOONBIT_FFI_EXPORT void *lc_parse_file(void *ctx, moonbit_bytes_t path) {
  LLVMMemoryBufferRef buf = NULL; char *msg = NULL;
  if (LLVMCreateMemoryBufferWithContentsOfFile((const char *)path, &buf, &msg)) { set_err(msg); return NULL; }
  LLVMModuleRef m = NULL;
  if (LLVMParseIRInContext((LLVMContextRef)ctx, buf, &m, &msg)) { set_err(msg); return NULL; }
  return m;
}

MOONBIT_FFI_EXPORT int lc_link(void *dst, void *src) { return LLVMLinkModules2((LLVMModuleRef)dst, (LLVMModuleRef)src); }

MOONBIT_FFI_EXPORT int lc_verify(void *m) {
  char *msg = NULL;
  int bad = LLVMVerifyModule((LLVMModuleRef)m, LLVMReturnStatusAction, &msg);
  if (bad) set_err(msg); else LLVMDisposeMessage(msg);
  return bad;
}

// triple "" = the host's; cpu/features "native" = the host CPU's.
MOONBIT_FFI_EXPORT void *lc_target_machine(moonbit_bytes_t triple_in, moonbit_bytes_t cpu, moonbit_bytes_t features, int opt, int pic) {
  char *triple = ((const char *)triple_in)[0] ? LLVMCreateMessage((const char *)triple_in) : LLVMGetDefaultTargetTriple();
  LLVMTargetRef t; char *msg = NULL;
  if (LLVMGetTargetFromTriple(triple, &t, &msg)) { set_err(msg); return NULL; }
  LLVMCodeGenOptLevel ol = opt <= 0 ? LLVMCodeGenLevelNone : opt == 1 ? LLVMCodeGenLevelLess : opt == 2 ? LLVMCodeGenLevelDefault : LLVMCodeGenLevelAggressive;
  const char *c = (const char *)cpu;
  if (strcmp(c, "native") == 0) c = LLVMGetHostCPUName();
  const char *f = (const char *)features;
  if (strcmp(f, "native") == 0) f = LLVMGetHostCPUFeatures();
  LLVMTargetMachineRef tm = LLVMCreateTargetMachine(t, triple, c, f, ol, pic ? LLVMRelocPIC : LLVMRelocDefault, LLVMCodeModelDefault);
  return tm;
}

MOONBIT_FFI_EXPORT void lc_set_target(void *m, void *tm) {
  LLVMTargetMachineRef t = (LLVMTargetMachineRef)tm;
  char *triple = LLVMGetTargetMachineTriple(t);
  LLVMSetTarget((LLVMModuleRef)m, triple);
  LLVMTargetDataRef dl = LLVMCreateTargetDataLayout(t);
  char *s = LLVMCopyStringRepOfTargetData(dl);
  LLVMSetDataLayout((LLVMModuleRef)m, s);
  LLVMDisposeMessage(s); LLVMDisposeMessage(triple); LLVMDisposeTargetData(dl);
}

// Run a new-pass-manager pipeline string, e.g. "default<O2>".
MOONBIT_FFI_EXPORT int lc_run_passes(void *m, moonbit_bytes_t pipeline, void *tm) {
  LLVMPassBuilderOptionsRef o = LLVMCreatePassBuilderOptions();
  LLVMPassBuilderOptionsSetLoopVectorization(o, 1);
  LLVMPassBuilderOptionsSetSLPVectorization(o, 1);
  LLVMPassBuilderOptionsSetLoopUnrolling(o, 1);
  LLVMErrorRef e = LLVMRunPasses((LLVMModuleRef)m, (const char *)pipeline, (LLVMTargetMachineRef)tm, o);
  LLVMDisposePassBuilderOptions(o);
  if (e) { set_err(LLVMGetErrorMessage(e)); return 1; }
  return 0;
}

// kind: 0 = object, 1 = assembly
MOONBIT_FFI_EXPORT int lc_emit(void *tm, void *m, moonbit_bytes_t path, int kind) {
  char *msg = NULL;
  if (LLVMTargetMachineEmitToFile((LLVMTargetMachineRef)tm, (LLVMModuleRef)m, (const char *)path, kind ? LLVMAssemblyFile : LLVMObjectFile, &msg)) { set_err(msg); return 1; }
  return 0;
}

MOONBIT_FFI_EXPORT int lc_write_ir(void *m, moonbit_bytes_t path) {
  char *msg = NULL;
  if (LLVMPrintModuleToFile((LLVMModuleRef)m, (const char *)path, &msg)) { set_err(msg); return 1; }
  return 0;
}

MOONBIT_FFI_EXPORT int lc_write_bc(void *m, moonbit_bytes_t path) { return LLVMWriteBitcodeToFile((LLVMModuleRef)m, (const char *)path); }

MOONBIT_FFI_EXPORT void lc_dispose_module(void *m) { LLVMDisposeModule((LLVMModuleRef)m); }

// --- process helpers (linker invocation, clang++ frontend for C++) ---
MOONBIT_FFI_EXPORT int lc_system(moonbit_bytes_t cmd) { int r = system((const char *)cmd); return r == -1 ? -1 : (r >> 8) & 0xff; }

MOONBIT_FFI_EXPORT int64_t lc_now_ns(void) {
  struct timespec { long tv_sec; long tv_nsec; } ts;
  extern int clock_gettime(int, void *);
  clock_gettime(1, &ts);
  return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

/* ---- module <-> text, for MoonBit-side IR passes (superopt, MLGO features) ---- */
static char *lc_text_buf = NULL;
MOONBIT_FFI_EXPORT int lc_print_module(LLVMModuleRef m) {
  if (lc_text_buf) LLVMDisposeMessage(lc_text_buf);
  lc_text_buf = LLVMPrintModuleToString(m);
  return (int)strlen(lc_text_buf);
}
MOONBIT_FFI_EXPORT void lc_text_copy(moonbit_bytes_t out, int len) {
  memcpy(out, lc_text_buf, (size_t)len);
}
/* Names of all defined functions (for symbol-preserving internalize) */
MOONBIT_FFI_EXPORT int lc_internalize(LLVMModuleRef m, moonbit_bytes_t keep_csv) {
  int n = 0;
  const char *keep = (const char *)keep_csv;
  for (LLVMValueRef f = LLVMGetFirstFunction(m); f; f = LLVMGetNextFunction(f)) {
    if (LLVMIsDeclaration(f)) continue;
    size_t len; const char *name = LLVMGetValueName2(f, &len);
    char pat[1024]; snprintf(pat, sizeof pat, ",%.*s,", (int)len, name);
    if (strstr(keep, pat)) continue;
    LLVMLinkage l = LLVMGetLinkage(f);
    if (l == LLVMExternalLinkage) { LLVMSetLinkage(f, LLVMInternalLinkage); n++; }
  }
  for (LLVMValueRef g = LLVMGetFirstGlobal(m); g; g = LLVMGetNextGlobal(g)) {
    if (LLVMIsDeclaration(g)) continue;
    size_t len; const char *name = LLVMGetValueName2(g, &len);
    if (len >= 5 && strncmp(name, "llvm.", 5) == 0) continue;
    char pat[1024]; snprintf(pat, sizeof pat, ",%.*s,", (int)len, name);
    if (strstr(keep, pat)) continue;
    LLVMLinkage l = LLVMGetLinkage(g);
    if (l == LLVMExternalLinkage || l == LLVMCommonLinkage) {
      if (l == LLVMCommonLinkage) LLVMSetInitializer(g, LLVMConstNull(LLVMGlobalGetValueType(g)));
      LLVMSetLinkage(g, LLVMInternalLinkage); n++;
    }
  }
  return n;
}

/* ---- function attributes on every defined function (sanitizers, frame pointers) ---- */
MOONBIT_FFI_EXPORT int lc_fn_attr_all(LLVMModuleRef m, moonbit_bytes_t key, moonbit_bytes_t val) {
  LLVMContextRef c = LLVMGetModuleContext(m);
  const char *k = (const char *)key, *v = (const char *)val;
  int n = 0;
  for (LLVMValueRef f = LLVMGetFirstFunction(m); f; f = LLVMGetNextFunction(f)) {
    if (LLVMIsDeclaration(f)) continue;
    LLVMAttributeRef a;
    if (v[0]) a = LLVMCreateStringAttribute(c, k, strlen(k), v, strlen(v));
    else {
      unsigned kind = LLVMGetEnumAttributeKindForName(k, strlen(k));
      if (!kind) return -1;
      a = LLVMCreateEnumAttribute(c, kind, 0);
    }
    LLVMAddAttributeAtIndex(f, LLVMAttributeFunctionIndex, a);
    n++;
  }
  return n;
}
MOONBIT_FFI_EXPORT void lc_fn_attr_remove_all(LLVMModuleRef m, moonbit_bytes_t key) {
  const char *k = (const char *)key;
  for (LLVMValueRef f = LLVMGetFirstFunction(m); f; f = LLVMGetNextFunction(f))
    LLVMRemoveStringAttributeAtIndex(f, LLVMAttributeFunctionIndex, k, strlen(k));
}

/* ---- LLVM cl::opt settings (pgo profile file, sample profile, regalloc advisor ...)
   Arguments are separated by '\n'. Must be called before the first pass run. ---- */
#include <llvm-c/Support.h>
MOONBIT_FFI_EXPORT void lc_cl_options(moonbit_bytes_t joined) {
  static int done = 0;
  if (done) return;
  done = 1;
  char *s = strdup((const char *)joined);
  const char *argv[64]; int argc = 0;
  argv[argc++] = "limitc";
  for (char *p = strtok(s, "\n"); p && argc < 63; p = strtok(NULL, "\n")) argv[argc++] = p;
  LLVMParseCommandLineOptions(argc, argv, "limitc");
}

/* ---- PassBuilder with PGOOptions / Polly (C++ glue in llvm_pb.cpp) ---- */
extern int lc_pb_run(LLVMModuleRef, const char *, LLVMTargetMachineRef, int, const char *, int);
extern const char *lc_pb_last_error(void);
MOONBIT_FFI_EXPORT int lc_run_passes_ex(LLVMModuleRef m, moonbit_bytes_t pipeline, LLVMTargetMachineRef tm,
                                        int pgo, moonbit_bytes_t prof, int flags) {
  int r = lc_pb_run(m, (const char *)pipeline, tm, pgo, (const char *)prof, flags);
  if (r) set_err(LLVMCreateMessage(lc_pb_last_error()));
  return r;
}

extern int lc_profdata_merge_cpp(const char *, const char *);
MOONBIT_FFI_EXPORT int lc_profdata_merge(moonbit_bytes_t inputs, moonbit_bytes_t out) {
  int r = lc_profdata_merge_cpp((const char *)inputs, (const char *)out);
  if (r) set_err(LLVMCreateMessage(lc_pb_last_error()));
  return r;
}

extern int lc_tm_bbsections_cpp(LLVMTargetMachineRef, int, int, const char *);
MOONBIT_FFI_EXPORT int lc_tm_bbsections(LLVMTargetMachineRef tm, int addrmap, int mode, moonbit_bytes_t path) {
  int r = lc_tm_bbsections_cpp(tm, addrmap, mode, (const char *)path);
  if (r) set_err(LLVMCreateMessage(lc_pb_last_error()));
  return r;
}

/* Directory of the libLLVM that is actually loaded (for finding the matching
   llvm tools and compiler-rt of the system LLVM install). */
#include <dlfcn.h>
MOONBIT_FFI_EXPORT moonbit_bytes_t lc_llvm_libdir(void) {
  Dl_info info;
  const char *p = "";
  if (dladdr((void *)&LLVMContextCreate, &info) && info.dli_fname) p = info.dli_fname;
  const char *slash = strrchr(p, '/');
  size_t n = slash ? (size_t)(slash - p) : 0;
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, p, n);
  return b;
}

/* ---- foreign IR: archives with LLVM bitcode members (rustc/clang
   -flto / linker-plugin-lto), selective attribute removal, internalizing
   Rust-mangled symbols ---- */
static int lc_is_bc(const unsigned char *p, size_t n) {
  return n >= 4 && ((p[0] == 'B' && p[1] == 'C' && p[2] == 0xC0 && p[3] == 0xDE) ||
                    (p[0] == 0xDE && p[1] == 0xC0 && p[2] == 0x17 && p[3] == 0x0B));
}
/* Split archive `path` into outdir/NNNNN.bc (bitcode) and outdir/NNNNN.o
   (everything else that looks like ELF). Returns the number of bitcode
   members, or -1 on error. Handles GNU long names ("//") and skips the
   symbol tables ("/", "/SYM64/") and Rust metadata (lib.rmeta). */
static uint64_t lc_hash_bytes(uint64_t h, const unsigned char *p, size_t n) {
  size_t i = 0;
  for (; i + 8 <= n; i += 8) { uint64_t w; memcpy(&w, p + i, 8); h ^= w; h *= 0x9E3779B97F4A7C15ULL; h ^= h >> 29; }
  for (; i < n; i++) { h ^= p[i]; h *= 0x100000001B3ULL; }
  return h;
}
/* split with natives = 0 writes only the bitcode members. *sig receives a
   hash of the names and contents of the ELF members (cache key for the
   native part). */
static int lc_ar_split_impl(const char *path, const char *outdir, int natives, uint64_t *sig);
MOONBIT_FFI_EXPORT int lc_ar_split(moonbit_bytes_t path, moonbit_bytes_t outdir) {
  uint64_t sig; return lc_ar_split_impl((const char *)path, (const char *)outdir, 1, &sig);
}
MOONBIT_FFI_EXPORT int lc_ar_split_bc(moonbit_bytes_t path, moonbit_bytes_t outdir) {
  uint64_t sig; return lc_ar_split_impl((const char *)path, (const char *)outdir, 0, &sig);
}
/* hex signature of the native members ("" if not an archive) */
MOONBIT_FFI_EXPORT moonbit_bytes_t lc_ar_native_sig(moonbit_bytes_t path) {
  uint64_t sig = 0; char hex[17] = "";
  if (lc_ar_split_impl((const char *)path, NULL, 0, &sig) >= 0) snprintf(hex, sizeof hex, "%016llx", (unsigned long long)sig);
  size_t n = strlen(hex);
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, hex, n);
  return b;
}
static int lc_ar_split_impl(const char *path, const char *outdir, int natives, uint64_t *sig) {
  FILE *f = fopen(path, "rb");
  if (!f) return -1;
  *sig = 0xcbf29ce484222325ULL;
  fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
  unsigned char *buf = malloc(sz > 0 ? sz : 1);
  if (fread(buf, 1, sz, f) != (size_t)sz) { fclose(f); free(buf); return -1; }
  fclose(f);
  if (sz < 8 || memcmp(buf, "!<arch>\n", 8) != 0) { free(buf); return -1; }
  long off = 8; int nbc = 0, idx = 0;
  while (off + 60 <= sz) {
    unsigned char *h = buf + off;
    char name[17]; memcpy(name, h, 16); name[16] = 0;
    char szs[11]; memcpy(szs, h + 48, 10); szs[10] = 0;
    long msz = atol(szs);
    unsigned char *data = h + 60;
    if (off + 60 + msz > sz) break;
    int skip = (name[0] == '/' && (name[1] == ' ' || name[1] == '/' || strncmp(name, "/SYM64/", 7) == 0));
    if (!skip && strncmp(name, "lib.rmeta", 9) == 0) skip = 1;
    if (!skip) {
      int bc = lc_is_bc(data, msz);
      int elf = msz >= 4 && data[0] == 0x7f && data[1] == 'E' && data[2] == 'L' && data[3] == 'F';
      if (elf) { *sig = lc_hash_bytes(*sig, (const unsigned char *)name, 16); *sig = lc_hash_bytes(*sig, data, msz); }
      if ((bc || elf) && outdir && (bc || natives)) {
        char out[4096];
        snprintf(out, sizeof out, "%s/%05d.%s", outdir, idx, bc ? "bc" : "o");
        FILE *o = fopen(out, "wb");
        if (!o) { free(buf); return -1; }
        fwrite(data, 1, msz, o); fclose(o);
      }
      if (bc || elf) idx++;
      if (bc) nbc++;
    }
    off += 60 + msz + (msz & 1);
  }
  free(buf);
  return nbc;
}
/* 1 if the file starts with LLVM bitcode (raw or wrapper). */
MOONBIT_FFI_EXPORT int lc_file_is_bc(moonbit_bytes_t path) {
  FILE *f = fopen((const char *)path, "rb");
  if (!f) return 0;
  unsigned char b[4]; size_t n = fread(b, 1, 4, f); fclose(f);
  return lc_is_bc(b, n);
}
/* Remove string attribute key from every function where its value is one
   of the comma-separated `vals`. Returns the number of functions changed. */
MOONBIT_FFI_EXPORT int lc_fn_attr_remove_if(LLVMModuleRef m, moonbit_bytes_t key, moonbit_bytes_t vals) {
  const char *k = (const char *)key; int n = 0;
  for (LLVMValueRef f = LLVMGetFirstFunction(m); f; f = LLVMGetNextFunction(f)) {
    LLVMAttributeRef a = LLVMGetStringAttributeAtIndex(f, LLVMAttributeFunctionIndex, k, strlen(k));
    if (!a) continue;
    unsigned vl; const char *v = LLVMGetStringAttributeValue(a, &vl);
    char pat[256]; snprintf(pat, sizeof pat, ",%.*s,", (int)vl, v);
    if (strstr((const char *)vals, pat)) {
      LLVMRemoveStringAttributeAtIndex(f, LLVMAttributeFunctionIndex, k, strlen(k)); n++;
    }
  }
  return n;
}
static int lc_rust_mangled(const char *s, size_t n) {
  if (n > 2 && s[0] == '_' && s[1] == 'R') return 1;
  /* legacy: _ZN...17h<16 hex>E */
  if (n > 24 && strncmp(s, "_ZN", 3) == 0 && s[n - 1] == 'E' && s[n - 18] == 'h' && s[n - 19] == '7' && s[n - 20] == '1') return 1;
  return 0;
}
/* Internalize defined Rust-mangled functions/globals not named in keep_csv
   (symbols that native objects reference). C cannot name them, so once all
   Rust bitcode is in the module nothing else can. */
MOONBIT_FFI_EXPORT int lc_internalize_rust(LLVMModuleRef m, moonbit_bytes_t keep_csv) {
  const char *keep = (const char *)keep_csv; int n = 0;
  for (int pass = 0; pass < 2; pass++) {
    LLVMValueRef v = pass == 0 ? LLVMGetFirstFunction(m) : LLVMGetFirstGlobal(m);
    for (; v; v = pass == 0 ? LLVMGetNextFunction(v) : LLVMGetNextGlobal(v)) {
      if (LLVMIsDeclaration(v)) continue;
      size_t len; const char *name = LLVMGetValueName2(v, &len);
      if (!lc_rust_mangled(name, len)) continue;
      LLVMLinkage l = LLVMGetLinkage(v);
      if (l != LLVMExternalLinkage) continue;
      char pat[2048]; snprintf(pat, sizeof pat, ",%.*s,", (int)len, name);
      if (strstr(keep, pat)) continue;
      LLVMSetLinkage(v, LLVMInternalLinkage); LLVMSetVisibility(v, LLVMDefaultVisibility); n++;
    }
  }
  return n;
}
/* Remove "target-features" from functions whose features are all "+x" with x
   in allowed_csv (",a,b,"): such a function then uses the TargetMachine's
   features, which include them. Returns the number of functions changed. */
MOONBIT_FFI_EXPORT int lc_strip_features_subset(LLVMModuleRef m, moonbit_bytes_t allowed_csv) {
  const char *allowed = (const char *)allowed_csv; int n = 0;
  const char *k = "target-features";
  for (LLVMValueRef f = LLVMGetFirstFunction(m); f; f = LLVMGetNextFunction(f)) {
    LLVMAttributeRef a = LLVMGetStringAttributeAtIndex(f, LLVMAttributeFunctionIndex, k, strlen(k));
    if (!a) continue;
    unsigned vl; const char *v = LLVMGetStringAttributeValue(a, &vl);
    int ok = 1; unsigned i = 0;
    while (i < vl && ok) {
      unsigned j = i; while (j < vl && v[j] != ',') j++;
      if (j == i || v[i] != '+') ok = 0;
      else { char pat[128]; snprintf(pat, sizeof pat, ",%.*s,", (int)(j - i - 1), v + i + 1); if (!strstr(allowed, pat)) ok = 0; }
      i = j + 1;
    }
    if (ok) { LLVMRemoveStringAttributeAtIndex(f, LLVMAttributeFunctionIndex, k, strlen(k)); n++; }
  }
  return n;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t lc_host_features(void) {
  char *t = LLVMGetHostCPUFeatures();
  size_t n = strlen(t);
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, t, n);
  LLVMDisposeMessage(t);
  return b;
}
/* LLVM 19's inliner constant-folds calls without TargetLibraryInfo, and
   ConstantFoldScalarCall1 dereferences that null TLI for most fp128 math
   intrinsics (llvm.sqrt.f128, llvm.floor.f128, llvm.pow.f128, ...) with a
   constant argument: opt -O2 segfaults. Zig's f128 and Fortran's real(16)
   emit them. Route each such call through a noinline internal wrapper; f128
   arithmetic is a library call anyway, so the extra call costs nothing that
   matters. Returns the number of intrinsics wrapped. */
MOONBIT_FFI_EXPORT int lc_wrap_fp128_intrinsics(LLVMModuleRef m) {
  int n = 0;
  LLVMContextRef c = LLVMGetModuleContext(m);
  for (LLVMValueRef f = LLVMGetFirstFunction(m), nx; f; f = nx) {
    nx = LLVMGetNextFunction(f);
    if (!LLVMGetIntrinsicID(f) || !LLVMGetFirstUse(f)) continue;
    LLVMTypeRef ft = LLVMGlobalGetValueType(f);
    if (LLVMGetTypeKind(LLVMGetReturnType(ft)) != LLVMFP128TypeKind || LLVMCountParamTypes(ft) > 8) continue;
    size_t nl; const char *name = LLVMGetValueName2(f, &nl);
    if (!strncmp(name, "llvm.fabs.", 10) || !strncmp(name, "llvm.copysign.", 14) ||
        !strncmp(name, "llvm.canonicalize.", 18)) continue;
    char wn[256]; snprintf(wn, sizeof wn, "__lc_wrap.%.*s", (int)nl, name);
    LLVMValueRef w = LLVMAddFunction(m, wn, ft);
    LLVMSetLinkage(w, LLVMInternalLinkage);
    unsigned k = LLVMGetEnumAttributeKindForName("noinline", 8);
    LLVMAddAttributeAtIndex(w, LLVMAttributeFunctionIndex, LLVMCreateEnumAttribute(c, k, 0));
    k = LLVMGetEnumAttributeKindForName("nounwind", 8);
    LLVMAddAttributeAtIndex(w, LLVMAttributeFunctionIndex, LLVMCreateEnumAttribute(c, k, 0));
    LLVMReplaceAllUsesWith(f, w);
    LLVMBasicBlockRef bb = LLVMAppendBasicBlockInContext(c, w, "e");
    LLVMBuilderRef b = LLVMCreateBuilderInContext(c);
    LLVMPositionBuilderAtEnd(b, bb);
    unsigned np = LLVMCountParams(w);
    LLVMValueRef args[8];
    for (unsigned i = 0; i < np; i++) args[i] = LLVMGetParam(w, i);
    LLVMBuildRet(b, LLVMBuildCall2(b, ft, f, args, np, ""));
    LLVMDisposeBuilder(b);
    n++;
  }
  return n;
}
/* Swift's autolink entries (".swift1_autolink_entries" globals: NUL-separated
   linker flags such as -lswiftCore), concatenated, NUL-separated. */
MOONBIT_FFI_EXPORT moonbit_bytes_t lc_section_strings(LLVMModuleRef m, moonbit_bytes_t sec) {
  char buf[8192]; size_t len = 0;
  for (LLVMValueRef g = LLVMGetFirstGlobal(m); g; g = LLVMGetNextGlobal(g)) {
    const char *s = LLVMGetSection(g);
    if (!s || strcmp(s, (const char *)sec)) continue;
    LLVMValueRef init = LLVMGetInitializer(g);
    if (!init || !LLVMIsAConstantDataSequential(init)) continue;
    size_t n; const char *d = LLVMGetAsString(init, &n);
    if (len + n + 1 >= sizeof buf) break;
    memcpy(buf + len, d, n); len += n; buf[len++] = 0;
  }
  moonbit_bytes_t b = moonbit_make_bytes(len, 0);
  memcpy(b, buf, len);
  return b;
}
/* swiftc marks the call in each @_cdecl thunk `noinline` at the call site
   (and the mark survives onto calls into C after Swift's own inlining), which
   stops LTO from inlining C into Swift and Swift into C. Inlining never changes
   meaning: drop call-site noinline where the callee itself is not noinline. */
MOONBIT_FFI_EXPORT int lc_drop_callsite_noinline(LLVMModuleRef m) {
  unsigned k = LLVMGetEnumAttributeKindForName("noinline", 8); int n = 0;
  for (LLVMValueRef f = LLVMGetFirstFunction(m); f; f = LLVMGetNextFunction(f))
    for (LLVMBasicBlockRef b = LLVMGetFirstBasicBlock(f); b; b = LLVMGetNextBasicBlock(b))
      for (LLVMValueRef i = LLVMGetFirstInstruction(b); i; i = LLVMGetNextInstruction(i)) {
        if (!LLVMIsACallInst(i)) continue;
        if (!LLVMGetCallSiteEnumAttribute(i, LLVMAttributeFunctionIndex, k)) continue;
        LLVMValueRef callee = LLVMGetCalledValue(i);
        if (LLVMIsAFunction(callee) && LLVMGetEnumAttributeAtIndex(callee, LLVMAttributeFunctionIndex, k)) continue;
        LLVMRemoveCallSiteEnumAttribute(i, LLVMAttributeFunctionIndex, k); n++;
      }
  return n;
}
