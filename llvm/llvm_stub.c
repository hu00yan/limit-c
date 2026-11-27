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

MOONBIT_FFI_EXPORT void lc_init(void) {
  LLVMInitializeX86TargetInfo();
  LLVMInitializeX86Target();
  LLVMInitializeX86TargetMC();
  LLVMInitializeX86AsmPrinter();
  LLVMInitializeX86AsmParser();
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

MOONBIT_FFI_EXPORT void *lc_target_machine(moonbit_bytes_t cpu, moonbit_bytes_t features, int opt, int pic) {
  char *triple = LLVMGetDefaultTargetTriple();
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
