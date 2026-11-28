// Sanitizers, PGO (instrumented + sample/AutoFDO), linker selection, BOLT.
// Decisions are made here in MoonBit; LLVM passes run in-process through the
// C API. External programs used: the system linker driver (cc), llvm-profdata
// (merging .profraw), llvm-bolt/perf2bolt (post-link, no C API exists).

///|
pub(all) struct Ext {
  mut debug : Bool
  sanitize : Array[String] // address thread memory undefined
  mut san_abort : Bool
  mut prof_gen : Bool
  mut prof_gen_dir : String
  mut prof_use : String
  mut sample_use : String
  mut fuse_ld : String
  mut bolt : String // "" | "instrument" | "<fdata path>"
  mut bolt_train : String // command line run against the instrumented binary
  mut hot_cold : Bool
  mut split_machine_fns : Bool
  mut regalloc_ml : Bool
  mut polly : Bool
  mut fast_math : Bool
  mut fp_contract : Bool
  mut cl : Array[String]
  mut bb_addr_map : Bool // -fbasic-block-address-map (Propeller profiling build)
  mut bb_sections : String // "" | "all" | cluster profile path (Propeller cc_profile)
  mut symbol_order : String // Propeller ld_profile / symbol ordering file
}

///|
fn Ext::new() -> Ext {
  {
    debug: false,
    sanitize: [],
    san_abort: false,
    prof_gen: false,
    prof_gen_dir: "",
    prof_use: "",
    sample_use: "",
    fuse_ld: "",
    bolt: "",
    bolt_train: "",
    hot_cold: false,
    split_machine_fns: false,
    regalloc_ml: false,
    polly: false,
    fast_math: false,
    fp_contract: false,
    cl: [],
    bb_addr_map: false,
    bb_sections: "",
    symbol_order: "",
  }
}

///|
/// Returns true when `a` was a toolchain flag.
fn Ext::parse(x : Ext, a : String) -> Bool {
  if a == "-g" ||
    a == "-g1" ||
    a == "-g2" ||
    a == "-g3" ||
    a == "-gline-tables-only" {
    x.debug = true
  } else if a.has_prefix("-fsanitize=") {
    for s in a.view(start_offset=11).to_string().split(",") {
      let s = s.to_string()
      let s = if s == "ub" { "undefined" } else { s }
      if !["address", "thread", "memory", "undefined"].contains(s) {
        @cfront.die(
          "unsupported sanitizer '\{s}' (address, thread, memory, undefined)",
        )
      }
      if !x.sanitize.contains(s) {
        x.sanitize.push(s)
      }
    }
  } else if a == "-fno-sanitize-recover" || a == "-fno-sanitize-recover=all" {
    x.san_abort = true
  } else if a == "-fprofile-generate" || a == "-fprofile-instr-generate" {
    x.prof_gen = true
  } else if a.has_prefix("-fprofile-generate=") ||
    a.has_prefix("-fprofile-instr-generate=") {
    x.prof_gen = true
    x.prof_gen_dir = a.view(start_offset=a.find("=").unwrap() + 1).to_string()
  } else if a.has_prefix("-fprofile-use=") ||
    a.has_prefix("-fprofile-instr-use=") {
    x.prof_use = a.view(start_offset=a.find("=").unwrap() + 1).to_string()
  } else if a == "-fprofile-use" {
    x.prof_use = "default.profdata"
  } else if a.has_prefix("-fprofile-sample-use=") ||
    a.has_prefix("-fauto-profile=") {
    x.sample_use = a.view(start_offset=a.find("=").unwrap() + 1).to_string()
    x.debug = true
  } else if a.has_prefix("-fuse-ld=") {
    x.fuse_ld = a.view(start_offset=9).to_string()
  } else if a == "--bolt-instrument" {
    x.bolt = "instrument"
  } else if a.has_prefix("--bolt-profile=") {
    x.bolt = a.view(start_offset=15).to_string()
  } else if a.has_prefix("--bolt-train=") {
    x.bolt = "train"
    x.bolt_train = a.view(start_offset=13).to_string()
  } else if a == "--hot-cold-split" {
    x.hot_cold = true
  } else if a == "-fsplit-machine-functions" {
    x.split_machine_fns = true
  } else if a == "--mlgo-regalloc" {
    // The regalloc eviction advisor lives inside LLVM's register allocator;
    // it only exists in an LLVM built with the AOT model (or TFLite). With the
    // stock libLLVM, LLVM itself warns and keeps the default advisor. See
    // README "MLGO register allocation".
    x.regalloc_ml = true
  } else if a == "-fbasic-block-address-map" || a == "--propeller-labels" {
    x.bb_addr_map = true
  } else if a == "-fno-basic-block-address-map" {
    x.bb_addr_map = false
  } else if a.has_prefix("-fbasic-block-sections=") {
    let v = a.view(start_offset=23).to_string()
    if v == "none" {
      x.bb_sections = ""
    } else if v == "all" {
      x.bb_sections = "all"
    } else if v == "labels" {
      x.bb_addr_map = true
    } else if v.has_prefix("list=") {
      x.bb_sections = v.view(start_offset=5).to_string()
    } else {
      @cfront.die("-fbasic-block-sections: expected none|all|labels|list=FILE")
    }
  } else if a.has_prefix("--propeller-profile=") {
    // create_llvm_prof --format=propeller --out=DIR/cc_profile.txt
    //   --propeller_symorder=DIR/ld_profile.txt
    let v = a.view(start_offset=20).to_string()
    let (cc, ld) = if @fs.path_exists(v + "/cc_profile.txt") {
      (v + "/cc_profile.txt", v + "/ld_profile.txt")
    } else {
      (v, "")
    }
    x.bb_sections = cc
    if ld != "" && @fs.path_exists(ld) {
      x.symbol_order = ld
    }
  } else if a.has_prefix("--symbol-ordering-file=") {
    x.symbol_order = a.view(start_offset=23).to_string()
  } else if a == "--polly" {
    x.polly = true
  } else if a == "-ffast-math" {
    x.fast_math = true
  } else if a == "-ffp-contract=fast" || a == "-ffp-contract=on" {
    x.fp_contract = true
  } else if a.has_prefix("-mllvm=") {
    x.cl.push(a.view(start_offset=7).to_string())
  } else {
    return false
  }
  true
}

///|
/// LLVM 19 tools (llvm-bolt, llvm-symbolizer): $LIMITC_LLVM_BIN, else the
/// bin/ next to the loaded libLLVM, else the usual system locations.
fn llvm_bindir() -> String {
  match @env.get_env_var("LIMITC_LLVM_BIN") {
    Some(p) => return p
    None => ()
  }
  let lib = @llvm.llvm_libdir()
  let cands = [
    dirname(lib) + "/bin",
    "/usr/lib/llvm-19/bin",
    "/usr/lib64/llvm19/bin",
    "/home/linuxbrew/.linuxbrew/opt/llvm@19/bin",
    "/opt/homebrew/opt/llvm@19/bin",
    "/usr/local/opt/llvm@19/bin",
    "/usr/bin",
  ]
  for c in cands {
    if @fs.path_exists(c + "/llvm-symbolizer") ||
      @fs.path_exists(c + "/llvm-bolt") {
      return c
    }
  }
  "/usr/lib/llvm-19/bin"
}

///|
fn limitc_root() -> String {
  data_root()
}

///|
/// compiler-rt runtime directory of the system LLVM 19 (libclang-rt-19-dev,
/// brew llvm@19, compiler-rt19, ...). Not bundled with limitc.
fn rt_dir() -> String {
  match @env.get_env_var("LIMITC_RT") {
    Some(p) => return p
    None => ()
  }
  let lib = @llvm.llvm_libdir()
  let a = arch_name(@cfront.current_arch())
  let cands = [
    limitc_root() + "/rt",
    lib + "/clang/19/lib/linux",
    lib + "/clang/19/lib/\{a}-unknown-linux-gnu",
    "/usr/lib/llvm-19/lib/clang/19/lib/\{a}-unknown-linux-gnu",
    "/usr/lib/llvm-19/lib/clang/19/lib/linux",
    "/usr/lib/llvm-19/lib/clang/19/lib/\{a}-pc-linux-gnu",
    "/usr/lib/clang/19/lib/linux",
    "/usr/lib/clang/19/lib/\{a}-redhat-linux-gnu",
    "/usr/lib64/clang/19/lib/\{a}-redhat-linux-gnu",
    "/usr/lib/clang/19/lib/\{a}-unknown-linux-gnu",
    "/home/linuxbrew/.linuxbrew/opt/llvm@19/lib/clang/19/lib/\{a}-unknown-linux-gnu",
  ]
  for c in cands {
    if rt_file(c, "builtins") != "" {
      return c
    }
  }
  "/usr/lib/llvm-19/lib/clang/19/lib/linux"
}

///|
/// compiler-rt archive path: old layout `lib/linux/libclang_rt.X-x86_64.a`
/// or per-target layout `lib/<triple>/libclang_rt.X.a`.
fn rt_file(dir : String, name : String) -> String {
  let arch = arch_name(@cfront.current_arch())
  let a = dir + "/libclang_rt.\{name}-\{arch}.a"
  if @fs.path_exists(a) {
    return a
  }
  let b = dir + "/libclang_rt.\{name}.a"
  if @fs.path_exists(b) {
    return b
  }
  ""
}

///|
fn rt_path(name : String) -> String {
  let d = rt_dir()
  let f = rt_file(d, name)
  if f == "" {
    @cfront.die(
      "compiler-rt runtime '\{name}' not found in \{d}. Install LLVM 19's compiler-rt " +
      "(Debian/Ubuntu: apt install libclang-rt-19-dev; Fedora: compiler-rt; brew: llvm@19) or set LIMITC_RT=DIR",
    )
  }
  f
}

///|
/// LLVM cl::opt settings derived from the flags (applied once, before passes).
fn Ext::cl_options(x : Ext) -> Array[String] {
  let o = x.cl.copy()
  if x.prof_use != "" {
    o.push("-pgo-test-profile-file=" + x.prof_use)
  }
  if x.sample_use != "" {
    o.push("-sample-profile-file=" + x.sample_use)
  }
  if x.hot_cold {
    o.push("-hot-cold-split=true")
  }
  // MFS and Propeller's block sections both cut functions; clusters win
  if x.split_machine_fns && x.bb_sections == "" {
    o.push("-split-machine-functions")
  }
  if x.regalloc_ml {
    o.push("-regalloc-enable-advisor=release")
  }
  if x.polly {
    o.push("-polly")
    o.push("-polly-vectorizer=stripmine")
  }
  o
}

///|
/// PGO mode for the PassBuilder: (kind, file). Kinds as in lc_pb_run.
fn Ext::pgo(x : Ext) -> (Int32, String) {
  if x.prof_gen {
    let p = if x.prof_gen_dir == "" {
      "default_%m.profraw"
    } else {
      x.prof_gen_dir + "/default_%m.profraw"
    }
    (1, p)
  } else if x.prof_use != "" {
    (2, x.prof_use)
  } else if x.sample_use != "" {
    (3, x.sample_use)
  } else {
    (0, "")
  }
}

///|
/// Append sanitizer instrumentation after the optimisation pipeline
/// (clang's OptimizerLast position). PGO passes are placed by PGOOptions.
fn Ext::pipeline(x : Ext, base : String, opt : Int32) -> String {
  let post = []
  if x.sanitize.contains("address") {
    post.push("asan")
  }
  if x.sanitize.contains("thread") {
    post.push("tsan-module,function(tsan)")
  }
  if x.sanitize.contains("memory") {
    post.push("msan<eager-checks>")
  }
  if post.length() > 0 && opt > 0 {
    post.push("function(instcombine<no-verify-fixpoint>,simplifycfg)")
  }
  let all = [base]
  for p in post {
    all.push(p)
  }
  all.join(",")
}

///|
fn Ext::instrument_attrs(x : Ext, m : @llvm.Module) -> Unit {
  if x.sanitize.contains("address") {
    m.add_fn_attr("sanitize_address") |> ignore
  }
  if x.sanitize.contains("thread") {
    m.add_fn_attr("sanitize_thread") |> ignore
  }
  if x.sanitize.contains("memory") {
    m.add_fn_attr("sanitize_memory") |> ignore
  }
  if x.sanitize.length() > 0 || x.debug {
    m.remove_fn_attr("frame-pointer")
    m.add_fn_attr("frame-pointer", value="all") |> ignore
  }
  if x.sample_use != "" {
    m.add_fn_attr("use-sample-profile") |> ignore
  }
  if x.fast_math {
    for
      k in [
        "unsafe-fp-math", "no-signed-zeros-fp-math", "no-nans-fp-math", "no-infs-fp-math",
      ] {
      m.add_fn_attr(k, value="true") |> ignore
    }
  }
}

///|
fn first_existing(cands : Array[String]) -> String? {
  for c in cands {
    if @fs.path_exists(c) {
      return Some(c)
    }
  }
  None
}

///|
/// lld as a driver flag if it is installed: `ld.lld` on PATH (Debian `lld`
/// package) or only the versioned binaries of apt.llvm.org's `lld-19`; for
/// the latter `link_args` adds `-B/usr/lib/llvm-19/bin` so gcc finds it.
fn lld_flag() -> String {
  match first_existing(["/usr/bin/ld.lld", "/usr/lib/llvm-19/bin/ld.lld"]) {
    Some(_) => "-fuse-ld=lld"
    None => ""
  }
}

///|
/// Pick the linker: explicit -fuse-ld, else the fastest available
/// (mold > lld > gold > bfd).
fn Ext::linker_flag(x : Ext) -> String {
  if x.fuse_ld == "bfd" || x.fuse_ld == "default" {
    return ""
  }
  if x.fuse_ld != "" {
    return "-fuse-ld=" + x.fuse_ld
  }
  // BOLT cannot disassemble mold's PLT layout; fall back to lld/bfd there.
  // Propeller's symbol ordering needs lld (--symbol-ordering-file).
  if x.bolt != "" || x.symbol_order != "" || x.bb_sections != "" {
    return lld_flag()
  }
  if first_existing([
      "/usr/bin/mold",
      "/usr/local/bin/mold",
      limitc_root() + "/libexec/mold",
    ])
    is Some(p) {
    return if p.has_prefix("/usr/bin") {
      "-fuse-ld=mold"
    } else {
      "--ld-path=" + p
    }
  }
  let lld = lld_flag()
  if lld != "" {
    return lld
  }
  if first_existing(["/usr/bin/ld.gold"]) is Some(_) {
    return "-fuse-ld=gold"
  }
  ""
}

///|
fn rt_archive(name : String, syms : Bool) -> Array[String] {
  let a = rt_path(name)
  let r = ["-Wl,--whole-archive", a, "-Wl,--no-whole-archive"]
  if syms && @fs.path_exists(a + ".syms") {
    r.push("-Wl,--dynamic-list=" + a + ".syms")
  }
  r
}

///|
fn Ext::link_args(x : Ext, any_cxx : Bool) -> Array[String] {
  let r = []
  let lf = x.linker_flag()
  if lf != "" {
    r.push(lf)
  }
  if lf == "-fuse-ld=lld" &&
    !@fs.path_exists("/usr/bin/ld.lld") &&
    @fs.path_exists("/usr/lib/llvm-19/bin/ld.lld") {
    r.push("-B/usr/lib/llvm-19/bin")
  }
  if x.symbol_order != "" {
    if lf != "-fuse-ld=lld" {
      @cfront.die(
        "--propeller-profile/--symbol-ordering-file needs lld (install lld-19)",
      )
    }
    r.push("-Wl,--symbol-ordering-file=" + x.symbol_order)
    r.push("-Wl,--no-warn-symbol-ordering")
  }

  let mut san = false
  if x.sanitize.contains("address") {
    for s in rt_archive("asan_static", false) {
      r.push(s)
    }
    for s in rt_archive("asan", true) {
      r.push(s)
    }
    if any_cxx {
      for s in rt_archive("asan_cxx", true) {
        r.push(s)
      }
    }
    san = true
  } else if x.sanitize.contains("thread") {
    for s in rt_archive("tsan", true) {
      r.push(s)
    }
    if any_cxx {
      for s in rt_archive("tsan_cxx", true) {
        r.push(s)
      }
    }
    san = true
  } else if x.sanitize.contains("memory") {
    for s in rt_archive("msan", true) {
      r.push(s)
    }
    if any_cxx {
      for s in rt_archive("msan_cxx", true) {
        r.push(s)
      }
    }
    san = true
  }
  // asan/tsan/msan runtimes contain the UBSan handlers already
  if x.sanitize.contains("undefined") && !san {
    for s in rt_archive("ubsan_standalone", true) {
      r.push(s)
    }
    if any_cxx {
      for s in rt_archive("ubsan_standalone_cxx", true) {
        r.push(s)
      }
    }
    san = true
  }
  if san {
    for
      l in [
        "-Wl,--no-as-needed", "-lpthread", "-lrt", "-lm", "-ldl", "-lresolv",
      ] {
      r.push(l)
    }
  }
  if x.prof_gen {
    r.push(rt_path("profile"))
    r.push("-Wl,-u,__llvm_profile_runtime")
  }
  if x.bolt != "" {
    r.push("-Wl,--emit-relocs")
  }
  r
}

///|
/// IR for -fprofile-generate=DIR: default raw-profile path.
fn Ext::profile_name_ir(x : Ext) -> String {
  if !x.prof_gen || x.prof_gen_dir == "" {
    return ""
  }
  let p = x.prof_gen_dir + "/default_%m.profraw"
  let n = @utf8.encode(p).length() + 1
  "target datalayout = \"\{@cfront.target_datalayout()}\"\ntarget triple = \"\{@cfront.target_triple()}\"\n@__llvm_profile_filename = weak hidden constant [\{n} x i8] c\"\{p}\\00\"\n"
}

///|
fn run_cmd(d : Driver, cmd : String) -> Int32 {
  if d.verbose {
    @cfront.eprint("[limitc] $ \{cmd}\n")
  }
  @llvm.system(cmd)
}

///|
/// Run llvm-bolt; when BOLT rejects a function (e.g. computed-goto tables
/// referenced from data), add it to -skip-funcs and retry.
fn bolt_run(d : Driver, args : String) -> Bool {
  bolt_run_v(d.verbose, args)
}

///|
fn bolt_run_v(verbose : Bool, args : String) -> Bool {
  let bolt = llvm_bindir() + "/llvm-bolt"
  let skip : Array[String] = []
  for _ in 0..<8 {
    let log = "/tmp/limitc-bolt-\{@llvm.now_ns()}.log"
    let sk = if skip.length() > 0 {
      " -skip-funcs=" + skip.join(",")
    } else {
      ""
    }
    let cmd = "\{bolt} \{args}\{sk} > \{log} 2>&1"
    if verbose {
      @cfront.eprint("[limitc] $ \{cmd}\n")
    }
    let rc = @llvm.system(cmd)
    let text = @fs.read_file_to_string(log) catch { _ => "" }
    let _ = @llvm.system("rm -f " + log)
    if rc == 0 {
      if verbose && skip.length() > 0 {
        @cfront.eprint("[limitc] bolt: skipped \{skip.join(",")}\n")
      }
      return true
    }
    // "BOLT-ERROR: ... in function luaV_execute/1(*2). Consider adding this function to --skip-funcs"
    let etext = match text.find("BOLT-ERROR") {
      Some(e) => text.view(start_offset=e).to_string()
      None => ""
    }
    match etext.find("in function ") {
      Some(i) => {
        let rest = etext.view(start_offset=i + 12).to_string()
        let mut end = 0
        for c in rest {
          if c == '(' ||
            c == ' ' ||
            c == '\n' ||
            (c == '.' && rest.view(start_offset=end).has_prefix(". ")) {
            break
          }
          end += 1
        }
        let f = rest.view(end_offset=end).to_string()
        if f == "" || skip.contains(f) {
          @cfront.eprint(text)
          return false
        }
        skip.push(f)
      }
      None => {
        @cfront.eprint(text)
        return false
      }
    }
  }
  false
}

///|
/// Post-link BOLT stage.
fn Ext::post_link(
  x : Ext,
  d : Driver,
  out : String,
) -> Unit raise @llvm.LLVMError {
  if x.bolt == "" {
    return
  }
  let q = shell_quote(out)
  let opts = "-reorder-blocks=ext-tsp -reorder-functions=cdsort -split-functions -split-all-cold -split-eh -dyno-stats -icf=1 -use-gnu-stack"
  let t0 = @llvm.now_ns()
  if x.bolt == "instrument" {
    let fd = out + ".fdata"
    if !bolt_run(
        d,
        "\{q} -instrument -instrumentation-file=\{shell_quote(fd)} -o \{q}.inst",
      ) ||
      run_cmd(d, "mv \{q}.inst \{q}") != 0 {
      raise @llvm.LLVMError("llvm-bolt -instrument failed")
    }
    @cfront.eprint(
      "[limitc] bolt: instrumented \{out}; run it, then relink with --bolt-profile=\{fd}\n",
    )
  } else {
    let fd = if x.bolt == "train" {
      // instrument a copy, run the training command against it, then optimise
      // absolute paths: the training command may cd elsewhere
      let abs = if out.has_prefix("/") {
        out
      } else {
        @env.current_dir().unwrap_or(".") + "/" + out
      }
      let inst = abs + ".bolt-inst"
      let fd = abs + ".fdata"
      let _ = run_cmd(d, "rm -f \{shell_quote(fd)}")
      if !bolt_run(
          d,
          "\{q} -instrument -instrumentation-file=\{shell_quote(fd)} -o \{shell_quote(inst)}",
        ) {
        raise @llvm.LLVMError("llvm-bolt -instrument failed")
      }
      let cmd = x.bolt_train.replace_all(old="{}", new=shell_quote(inst))
      if run_cmd(d, "(" + cmd + ") >/dev/null 2>&1") != 0 &&
        !@fs.path_exists(fd) {
        raise @llvm.LLVMError("bolt training command failed: \{cmd}")
      }
      let _ = run_cmd(d, "rm -f \{shell_quote(inst)}")
      fd
    } else {
      x.bolt
    }
    if !bolt_run(d, "\{q} -data=\{shell_quote(fd)} \{opts} -o \{q}.bolt") ||
      run_cmd(d, "mv \{q}.bolt \{q}") != 0 {
      raise @llvm.LLVMError("llvm-bolt optimisation failed")
    }
  }
  timed(d, "bolt", t0)
}

///|
/// -fprofile-use=DIR (or a .profraw): merge raw profiles with llvm-profdata.
fn Ext::prepare_profiles(x : Ext, d : Driver) -> Unit raise @llvm.LLVMError {
  let p = x.prof_use
  if p == "" {
    return
  }
  let is_dir = @fs.is_dir(p) catch { _ => false }
  if is_dir || p.has_suffix(".profraw") {
    let out = if is_dir { p + "/default.profdata" } else { p + ".profdata" }
    let srcs = if is_dir {
      let fs = @fs.read_dir(p) catch { _ => [] }
      fs.filter(f => f.has_suffix(".profraw")).map(f => p + "/" + f)
    } else {
      [p]
    }
    if d.verbose {
      println("[limitc] merging \{srcs.length()} profile(s) -> \{out}")
    }
    @llvm.profdata_merge(srcs, out)
    x.prof_use = out
  }
  if !@fs.path_exists(x.prof_use) {
    raise @llvm.LLVMError("profile \{x.prof_use} not found")
  }
}

///|
fn read_text(p : String) -> String {
  @fs.read_file_to_string(p) catch {
    _ => {
      @cfront.die("cannot read \{p}")
      ""
    }
  }
}

///|
/// limitc --perf2prof BINARY PERF.DATA -o OUT.prof
/// IP-sample AutoFDO: perf script + nm + llvm-symbolizer -> LLVM sample profile.
fn perf2prof(args : Array[String]) -> Unit {
  if args.length() < 4 {
    @cfront.die("usage: limitc --perf2prof BINARY PERF.DATA [-o OUT.prof]")
  }
  let bin = args[2]
  let data = args[3]
  let out = if args.length() >= 6 && args[4] == "-o" {
    args[5]
  } else {
    "limitc.prof"
  }
  let t = "/tmp/limitc-p2p-\{@llvm.now_ns()}"
  let q = shell_quote
  if @llvm.system(
      "perf script -i \{q(data)} -F ip,sym,symoff,dso > \{t}.script 2>/dev/null",
    ) !=
    0 {
    @cfront.die("perf script failed")
  }
  if @llvm.system("nm \{q(bin)} > \{t}.nm") != 0 {
    @cfront.die("nm failed")
  }
  let samples = @autofdo.parse_perf_script(read_text(t + ".script"), bin)
  let counts = @autofdo.addresses(
    samples,
    @autofdo.parse_nm(read_text(t + ".nm")),
  )
  let sb = StringBuilder()
  for a, _ in counts {
    sb.write_string("0x\{a.to_string(radix=16)}\n")
  }
  write_text(t + ".addrs", sb.to_string())
  if @llvm.system(
      "\{llvm_bindir()}/llvm-symbolizer --obj=\{q(bin)} --output-style=JSON --inlining < \{t}.addrs > \{t}.json",
    ) !=
    0 {
    @cfront.die("llvm-symbolizer failed")
  }
  let prof = @autofdo.to_text(@autofdo.build(read_text(t + ".json"), counts))
  write_text(out, prof)
  let _ = @llvm.system("rm -f \{t}.script \{t}.nm \{t}.addrs \{t}.json")
  @cfront.eprint(
    "[limitc] perf2prof: \{samples.length()} samples, \{counts.length()} addresses -> \{out}\n",
  )
}
