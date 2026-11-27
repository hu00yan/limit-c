// C++ glue for what the LLVM-C API does not expose: a PassBuilder with
// PGOOptions (instrumented / sample PGO wired into the pipeline the way
// clang does it) and the Polly pass plugin (statically linked into
// libLLVM-19 on Debian/Ubuntu; looked up with dlsym so builds against an
// LLVM without Polly still work). Pipeline choice stays in MoonBit.
#include <dlfcn.h>
#include <string>
#include <optional>
#include <llvm-c/Core.h>
#include <llvm-c/TargetMachine.h>
#include <llvm/IR/Module.h>
#include <llvm/IR/PassManager.h>
#include <llvm/Passes/PassBuilder.h>
#include <llvm/Passes/PassPlugin.h>
#include <llvm/Support/VirtualFileSystem.h>
#include <llvm/Support/Error.h>
#include <llvm/Target/TargetMachine.h>

using namespace llvm;

static std::string lc_pb_err;

extern "C" const char *lc_pb_last_error(void) { return lc_pb_err.c_str(); }

// pgo: 0 none, 1 IR instrumentation (prof = raw profile path pattern or ""),
//      2 IR use (prof = .profdata), 3 sample use (prof = sample profile)
// flags: 1 = register Polly
extern "C" int lc_pb_run(LLVMModuleRef M, const char *pipeline, LLVMTargetMachineRef TMR,
                         int pgo, const char *prof, int flags) {
  Module *mod = unwrap(M);
  TargetMachine *TM = reinterpret_cast<TargetMachine *>(TMR);
  PipelineTuningOptions PTO;
  PTO.LoopVectorization = true;
  PTO.SLPVectorization = true;
  PTO.LoopUnrolling = true;
  PTO.LoopInterleaving = true;
  std::optional<PGOOptions> P;
  auto FS = vfs::getRealFileSystem();
  if (pgo == 1)
    P = PGOOptions(prof, "", "", "", FS, PGOOptions::IRInstr);
  else if (pgo == 2)
    P = PGOOptions(prof, "", "", "", FS, PGOOptions::IRUse);
  else if (pgo == 3)
    P = PGOOptions(prof, "", "", "", FS, PGOOptions::SampleUse, PGOOptions::NoCSAction,
                   PGOOptions::ColdFuncOpt::Default, true);
  PassBuilder PB(TM, PTO, P);
  if (flags & 1) {
    typedef PassPluginLibraryInfo (*InfoFn)();
    InfoFn f = (InfoFn)dlsym(RTLD_DEFAULT, "_Z18getPollyPluginInfov");
    if (!f) {
      lc_pb_err = "Polly is not available in this libLLVM";
      return 1;
    }
    f().RegisterPassBuilderCallbacks(PB);
  }
  LoopAnalysisManager LAM;
  FunctionAnalysisManager FAM;
  CGSCCAnalysisManager CGAM;
  ModuleAnalysisManager MAM;
  PB.registerModuleAnalyses(MAM);
  PB.registerCGSCCAnalyses(CGAM);
  PB.registerFunctionAnalyses(FAM);
  PB.registerLoopAnalyses(LAM);
  PB.crossRegisterProxies(LAM, FAM, CGAM, MAM);
  ModulePassManager MPM;
  if (Error E = PB.parsePassPipeline(MPM, pipeline)) {
    lc_pb_err = toString(std::move(E));
    return 1;
  }
  MPM.run(*mod, MAM);
  return 0;
}

// ---- in-process `llvm-profdata merge` (instrumentation profiles) ----------
#include <llvm/ProfileData/InstrProfReader.h>
#include <llvm/ProfileData/InstrProfWriter.h>
#include <llvm/Support/raw_ostream.h>
#include <llvm/Support/FileSystem.h>

// inputs: '\n'-separated .profraw/.profdata paths. Returns 0 on success.
extern "C" int lc_profdata_merge_cpp(const char *inputs, const char *out) {
  llvm::InstrProfWriter W;
  std::string all(inputs);
  size_t pos = 0;
  int n = 0;
  auto vfs = llvm::vfs::getRealFileSystem();
  while (pos <= all.size()) {
    size_t e = all.find('\n', pos);
    if (e == std::string::npos) e = all.size();
    std::string p = all.substr(pos, e - pos);
    pos = e + 1;
    if (p.empty()) continue;
    auto RO = llvm::InstrProfReader::create(p, *vfs);
    if (!RO) { lc_pb_err = "cannot read " + p + ": " + llvm::toString(RO.takeError()); return 1; }
    auto R = std::move(*RO);
    if (auto E = W.mergeProfileKind(R->getProfileKind())) {
      lc_pb_err = llvm::toString(std::move(E)); return 1;
    }
    for (auto &I : *R) {
      W.addRecord(std::move(I), 1, [&](llvm::Error E) { llvm::consumeError(std::move(E)); });
    }
    if (R->hasError()) {
      llvm::Error E = R->getError();
      if (E) { lc_pb_err = p + ": " + llvm::toString(std::move(E)); return 1; }
    }
    n++;
  }
  if (n == 0) { lc_pb_err = "no profiles"; return 1; }
  std::error_code EC;
  llvm::raw_fd_ostream OS(out, EC, llvm::sys::fs::OF_None);
  if (EC) { lc_pb_err = EC.message(); return 1; }
  if (auto E = W.write(OS)) { lc_pb_err = llvm::toString(std::move(E)); return 1; }
  return 0;
}

// ---- Propeller: basic block sections / address map ------------------------
#include <llvm/Support/MemoryBuffer.h>
// mode: 0 none, 1 all, 2 list (path = cluster profile, create_llvm_prof's
// cc_profile.txt). addrmap: emit SHT_LLVM_BB_ADDR_MAP (what a profile
// converter needs to map LBR samples back to machine basic blocks).
extern "C" int lc_tm_bbsections_cpp(LLVMTargetMachineRef TMR, int addrmap, int mode, const char *path) {
  TargetMachine *TM = reinterpret_cast<TargetMachine *>(TMR);
  TM->Options.BBAddrMap = addrmap ? 1 : 0;
  if (mode == 0) {
    TM->Options.BBSections = BasicBlockSection::None;
    return 0;
  }
  TM->Options.FunctionSections = 1;
  TM->Options.UniqueBasicBlockSectionNames = 1;
  if (mode == 1) {
    TM->Options.BBSections = BasicBlockSection::All;
    return 0;
  }
  auto B = MemoryBuffer::getFile(path);
  if (!B) {
    lc_pb_err = std::string("cannot read ") + path + ": " + B.getError().message();
    return 1;
  }
  TM->Options.BBSections = BasicBlockSection::List;
  TM->Options.BBSectionsFuncListBuf = std::shared_ptr<MemoryBuffer>(std::move(*B));
  return 0;
}
