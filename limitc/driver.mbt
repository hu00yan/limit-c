// limitc: pure-MoonBit compiler driver.
//   C      -> cfront (MoonBit) -> LLVM IR text -> libLLVM (in-process FFI)
//   C++    -> clang++ -emit-llvm (frontend only, no LLVM passes) -> .bc -> libLLVM
//   Rust   -> rustc/cargo staticlib with bitcode members -> libLLVM (foreign.mbt)
// All modules go through one MoonBit-driven optimise + emit path.

///|
struct Driver {
  mut mode : String // "link" | "c" | "S" | "E"
  mut emit_llvm : Bool
  mut output : String
  mut opt : Int32
  inputs : Array[String]
  includes : Array[String]
  defines : Array[String]
  undefs : Array[String]
  link_args : Array[String]
  cxx_args : Array[String]
  mut profile_path : String
  mut verbose : Bool
  mut lto : Bool
  mut pipeline : String
  mut lang : String
  mut common : Bool
  mut wrapv : Bool
  mut superopt : Bool
  mut mlgo : Bool
  mut closed_world : Bool
  mut osuper : Bool
  mut field_split : Bool
  mut stoke : Bool
  mut pic : Bool
  mut cpu : String
  x : Ext
  mut strict_aliasing : Bool
  mut target : String // "" = host; else e.g. aarch64-linux-gnu
  mut char_unsigned : Bool? // -funsigned-char / -fsigned-char
  lang_args : Map[String, Array[String]] // -Xrustc/-Xzig/-Xflang/-Xldc ARG
}

///|
fn usage() -> Unit {
  println(
    (
      #|usage: limitc [options] files...
      #|  -E / -S / -c         preprocess / assembly (or .ll) / object
      #|  --emit-llvm          with -S: .ll, with -c: .bc
      #|  -o FILE  -I DIR  -D X[=V]  -U X  -O0..3  -Os
      #|  -l LIB  -L DIR  -Wl,...  -pthread   passed to the linker
      #|  --profile FILE       limitc.toml language/optimisation profile
      #|  --passes PIPELINE    override the LLVM pass pipeline
      #|  --no-lto             per-file optimisation when linking
      #|  -march=CPU           default: native (AArch64: also armv8.2-a+ext...; -mcpu=CPU)
      #|  --target=TRIPLE      x86_64-linux-gnu or aarch64-linux-gnu (default: host);
      #|                       cross-links with TRIPLE-gcc
      #|  --mlgo               MLGO inlining policy (official model, MoonBit TFLite)
      #|  --superopt           z3-verified integer superoptimizer (MoonBit + z3 FFI)
      #|  --stoke              STOKE-style search over each function's XMM code (report only)
      #|  --closed-world       internalize everything but main (whole-program)
      #|  -Osuper, --superopt-all  every slow/extra-dependency optimisation that keeps
      #|                       semantics: O3+LTO, MLGO, Polly, superopt, closed-world
      #|                       when safe, PGO/BOLT when a profile exists
      #|  -v                   timings
      #|  inputs: .c .cpp/.cc .rs (crate root) Cargo.toml .zig .f90/.f .d .swift .ll .bc .o .a
      #|  Rust, Zig, Fortran (flang), D (LDC), Swift and archives with LLVM bitcode
      #|  join the one LTO module; -Xrustc/-Xzig/-Xflang/-Xldc/-Xswiftc ARG pass ARG
      #|  to that compiler
    ),
  )
}

///|
fn has_ext(f : String, exts : Array[String]) -> Bool {
  for e in exts {
    if f.has_suffix(e) {
      return true
    }
  }
  false
}

///|
fn is_cxx(f : String) -> Bool {
  has_ext(f, [".cc", ".cpp", ".cxx", ".C", ".c++"])
}

///|
fn base_noext(f : String) -> String {
  let mut s = f
  match s.rev_find("/") {
    Some(i) => s = s.view(start_offset=i + 1).to_string()
    None => ()
  }
  match s.rev_find(".") {
    Some(i) => s.view(end_offset=i).to_string()
    None => s
  }
}

///|
fn shell_quote(s : String) -> String {
  "'" + s.replace_all(old="'", new="'\\''") + "'"
}

///|
fn parse_args(args : Array[String]) -> Driver {
  let d : Driver = {
    mode: "link",
    emit_llvm: false,
    output: "",
    opt: 2,
    inputs: [],
    includes: [],
    defines: [],
    undefs: [],
    link_args: [],
    cxx_args: [],
    profile_path: "",
    verbose: false,
    lto: true,
    pipeline: "",
    lang: "",
    common: true,
    wrapv: false,
    superopt: false,
    mlgo: false,
    closed_world: false,
    osuper: false,
    field_split: false,
    stoke: false,
    pic: true,
    cpu: "native",
    x: Ext::new(),
    strict_aliasing: true,
    target: "",
    char_unsigned: None,
    lang_args: {},
  }
  let mut i = 1
  let n = args.length()
  fn take(i : Int32) -> String {
    if i + 1 < n {
      args[i + 1]
    } else {
      @cfront.die("missing argument after \{args[i]}")
      ""
    }
  }

  while i < n {
    let a = args[i]
    if d.x.parse(a) {
      if a.has_prefix("-fsanitize") ||
        a.has_prefix("-g") ||
        a.has_prefix("-fprofile") {
        d.cxx_args.push(a)
      }
      i += 1
      continue
    }
    match a {
      "-h" | "--help" => {
        usage()
        @cfront.exit_process(0)
      }
      "-E" => d.mode = "E"
      "-S" => d.mode = "S"
      "-c" => d.mode = "c"
      "--emit-llvm" | "-emit-llvm" => d.emit_llvm = true
      "-v" => d.verbose = true
      "--version" => {
        println(
          "limitc \{version} (MoonBit; system LLVM 19: \{@llvm.llvm_libdir()}) data: \{data_root()}; compiler-rt: \{rt_dir()}",
        )
        @cfront.exit_process(0)
      }
      "--no-lto" => d.lto = false
      "--superopt" => d.superopt = true
      "--mlgo" => d.mlgo = true
      "--closed-world" => d.closed_world = true
      "--field-split" => d.field_split = true
      "--stoke" => d.stoke = true
      "-o" => {
        d.output = take(i)
        i += 1
      }
      "-Xrustc" | "-Xzig" | "-Xflang" | "-Xldc" | "-Xswiftc" => {
        let k = a.view(start_offset=2).to_string()
        match d.lang_args.get(k) {
          Some(v) => v.push(take(i))
          None => d.lang_args[k] = [take(i)]
        }
        i += 1
      }
      "-I" => {
        d.includes.push(take(i))
        i += 1
      }
      "-D" => {
        d.defines.push(take(i))
        i += 1
      }
      "-U" => {
        d.undefs.push(take(i))
        i += 1
      }
      "-x" => {
        d.lang = take(i)
        i += 1
      }
      "--profile" => {
        d.profile_path = take(i)
        i += 1
      }
      "--passes" => {
        d.pipeline = take(i)
        i += 1
      }
      "-l" | "-L" => {
        d.link_args.push(a + take(i))
        i += 1
      }
      "-O0" => d.opt = 0
      "-O1" => d.opt = 1
      "-O" | "-O2" => d.opt = 2
      "-O3" => d.opt = 3
      "-Osuper" | "--superopt-all" => {
        d.opt = 3
        d.osuper = true
      }
      "-Ofast" => {
        d.opt = 3
        d.x.fast_math = true
      }
      "-Os" => d.opt = 4
      "-Oz" => d.opt = 5
      "-fwrapv" | "-fno-strict-overflow" => {
        d.wrapv = true
        d.cxx_args.push(a)
      }
      "-fno-common" => d.common = false
      "-fno-strict-aliasing" => {
        d.strict_aliasing = false
        d.cxx_args.push(a)
      }
      "-fstrict-aliasing" => d.strict_aliasing = true
      "-fcommon" => d.common = true
      "-fno-pic" | "-fno-PIC" | "-fno-pie" | "-no-pie" => {
        d.pic = false
        if a == "-no-pie" {
          d.link_args.push(a)
        }
      }
      "-pthread" | "-lpthread" | "-rdynamic" | "-static" => d.link_args.push(a)
      "-target" | "--target" => {
        d.target = take(i)
        i += 1
      }
      "-funsigned-char" | "-fno-signed-char" => {
        d.char_unsigned = Some(true)
        d.cxx_args.push(a)
      }
      "-fsigned-char" | "-fno-unsigned-char" => {
        d.char_unsigned = Some(false)
        d.cxx_args.push(a)
      }
      _ =>
        if a.has_prefix("-I") {
          d.includes.push(a.view(start_offset=2).to_string())
        } else if a.has_prefix("-D") {
          d.defines.push(a.view(start_offset=2).to_string())
        } else if a.has_prefix("-U") {
          d.undefs.push(a.view(start_offset=2).to_string())
        } else if a.has_prefix("-l") ||
          a.has_prefix("-L") ||
          a.has_prefix("-Wl,") {
          d.link_args.push(a)
        } else if a.has_prefix("-march=") {
          d.cpu = a.view(start_offset=7).to_string()
        } else if a.has_prefix("-mcpu=") {
          d.cpu = a.view(start_offset=6).to_string()
        } else if a.has_prefix("--target=") {
          d.target = a.view(start_offset=9).to_string()
        } else if a.has_prefix("--profile=") {
          d.profile_path = a.view(start_offset=10).to_string()
        } else if a.has_prefix("-std=") && is_cxx_std(a) {
          d.cxx_args.push(a)
        } else if a.has_prefix("-f") || a.has_prefix("-g") {
          // C++ frontend gets codegen-relevant flags; cfront ignores them
          d.cxx_args.push(a)
        } else if a.has_prefix("-") {
          // -W*, -std=c*, -M*, -m* ... accepted and ignored
          ()
        } else {
          d.inputs.push(a)
        }
    }
    i += 1
  }
  d
}

///|
fn is_cxx_std(a : String) -> Bool {
  a.contains("++")
}

///|
fn opt_pipeline(d : Driver) -> String {
  if d.pipeline != "" {
    return d.pipeline
  }
  match d.opt {
    0 => "default<O0>"
    1 => "default<O1>"
    3 => "default<O3>"
    4 => "default<Os>"
    5 => "default<Oz>"
    _ => "default<O2>"
  }
}

///|
fn write_text(path : String, s : String) -> Unit {
  @fs.write_bytes_to_file(path, @cfront.latin1_bytes(s)) catch {
    _ => @cfront.die("cannot write \{path}")
  }
}

///|
fn timed(d : Driver, what : String, t0 : Int64) -> Unit {
  if d.verbose {
    let ms = (@llvm.now_ns() - t0).to_double() / 1.0e6
    @cfront.eprint("[limitc] \{what}: \{ms} ms\n")
  }
}

///|
let tmp_counter : Ref[Int32] = { val: 0, }

///|
fn tmp_path(ext : String) -> String {
  tmp_counter.val += 1
  "/tmp/limitc-\{@llvm.now_ns()}-\{tmp_counter.val}\{ext}"
}

///|
fn Driver::frontend_opts(
  d : Driver,
  prof : @profile.Profile,
) -> @cfront.FrontendOptions {
  let incs = d.includes.copy()
  for s in d.sys_includes() {
    incs.push(s)
  }
  let g = @cfront.GenOptions::default()
  g.debug_lines = d.x.debug || d.x.sanitize.length() > 0 || d.x.sample_use != ""
  g.ubsan = d.x.sanitize.contains("undefined")
  g.strict_aliasing = d.strict_aliasing
  g.ubsan_abort = d.x.san_abort
  g.comp_dir = @env.current_dir().unwrap_or(".")
  g.common_symbols = d.common
  g.wrapv = d.wrapv
  prof.apply_gen(g)
  g.field_reorder = prof.opt_flag("field-reorder")
  g.field_split = prof.opt_flag("field-split") || d.field_split
  g.fp_flags = if d.x.fast_math {
    "fast"
  } else if d.x.fp_contract || prof.opt_flag("stoke-apply") {
    "contract"
  } else {
    ""
  }
  let defs = d.defines.copy()
  defs.push("__limitc__=1")
  @cfront.FrontendOptions::new(
    include_paths=incs,
    defines=defs,
    undefs=d.undefs,
    gen=g,
  )
}

///|
/// Produce an LLVM module for one input file.
fn Driver::module_for(
  d : Driver,
  ctx : @llvm.Context,
  f : String,
  prof : @profile.Profile,
) -> @llvm.Module raise @llvm.LLVMError {
  let t0 = @llvm.now_ns()
  if f.has_suffix(".ll") || f.has_suffix(".bc") {
    return ctx.parse_file(f)
  }
  if is_cxx(f) || d.lang == "c++" {
    // clang++ as the C++ frontend only: no LLVM passes, our pipeline optimises.
    // Prefer clang++-19: a random clang++ earlier on PATH (Swift's toolchain
    // ships one that reports LLVM 17) emits bitcode LLVM 19 cannot parse.
    let cxx = find_tool("LIMITC_CLANGXX", ["clang++-19", "clang++"])
    if cxx == "" {
      @cfront.die("C++ input \{f} needs clang++-19 (or set LIMITC_CLANGXX)")
    }
    let bc = tmp_path(".bc")
    let parts = [
      cxx,
      "-std=gnu++17",
      "-O2",
      "-Xclang",
      "-disable-llvm-passes",
      "-emit-llvm",
      "-c",
      shell_quote(f),
      "-o",
      bc,
    ]
    if d.pic {
      parts.push("-fPIC")
    }
    if d.cross() {
      parts.push("--target=" + gnu_triple(d.arch()))
    }
    for x in d.cxx_args {
      parts.push(x)
    }
    for x in d.includes {
      parts.push("-I" + shell_quote(x))
    }
    for x in d.defines {
      parts.push("-D" + shell_quote(x))
    }
    for x in d.undefs {
      parts.push("-U" + shell_quote(x))
    }
    let rc = @llvm.system(parts.join(" "))
    if rc != 0 {
      raise @llvm.LLVMError("clang++ failed on \{f}")
    }
    let m = ctx.parse_file(bc)
    let _ = @llvm.system("rm -f " + bc)
    timed(d, "c++ frontend \{f}", t0)
    return m
  }
  let fo = d.frontend_opts(prof)
  prof.apply_restricted(fo.gen, f)
  let (globals, asm) = @cfront.parse_file(f, fo)
  timed(d, "parse \{f}", t0)
  let rdiags = @cfront.lint_restricted(globals)
  for rd in rdiags {
    @cfront.eprint(rd.render("error") + "\n")
  }
  if rdiags.length() > 0 {
    raise @llvm.LLVMError(
      "\{f}: \{rdiags.length()} restricted-mode violation(s)",
    )
  }
  if d.verbose {
    let nr = globals.filter(g => g.is_function && g.is_restricted).length()
    if nr > 0 {
      @cfront.eprint("[limitc] restricted: \{nr} function(s) in \{f}\n")
    }
  }
  let nerr = prof.lint(globals, fo.gen)
  if nerr > 0 {
    raise @llvm.LLVMError(
      "\{f}: \{nerr} profile error(s) (profile '\{prof.name}')",
    )
  }
  let t1 = @llvm.now_ns()
  fo.gen.module_name = f
  let ir = @cfront.gen_module(globals, asm, fo.gen)
  timed(d, "irgen \{f}", t1)
  let t2 = @llvm.now_ns()
  if @env.get_env_var("LIMITC_DUMP_IR") is Some(p) {
    write_text(p, ir)
  }
  let m = ctx.parse_ir(ir, f)
  timed(d, "llvm parse \{f}", t2)
  m
}

///|
fn mlgo_model_path() -> String {
  match @env.get_env_var("LIMITC_MLGO_MODEL") {
    Some(p) => p
    None => data_root() + "/third_party/mlgo/inlining-Oz-v1.2/model.tflite"
  }
}

///|
fn Driver::optimize(
  d : Driver,
  ctx : @llvm.Context,
  m0 : @llvm.Module,
  tm : @llvm.TargetMachine,
  whole_program : Bool,
) -> @llvm.Module raise @llvm.LLVMError {
  let mut m = m0
  m.set_target(tm)
  m.verify()
  if d.closed_world && whole_program {
    let n = m.internalize(["main"])
    if d.verbose {
      @cfront.eprint("[limitc] closed-world: internalized \{n} symbols\n")
    }
  }
  if d.mlgo && d.opt > 0 {
    let t0 = @llvm.now_ns()
    // simplify without inlining, let the policy decide every call site
    m.run_passes(
      "function(sroa,early-cse,instcombine<no-verify-fixpoint>,simplifycfg)", tm,
    )
    let model = @mlgo.load_model(mlgo_model_path()) catch {
      @mlgo.TFLiteError(e) => raise @llvm.LLVMError("mlgo: " + e)
    }
    let (text, ds) = @mlgo.apply(m.to_text(), model) catch {
      @mlgo.TFLiteError(e) => raise @llvm.LLVMError("mlgo: " + e)
    }
    m = ctx.parse_ir(text, "mlgo")
    m.set_target(tm)
    if d.verbose {
      let yes = ds.filter(x => x.decision == 1).length()
      @cfront.eprint(
        "[limitc] mlgo: \{ds.length()} call sites, inline=\{yes} no=\{ds.length() - yes}\n",
      )
      for x in ds {
        @cfront.eprint(
          "[limitc]   \{x.caller} -> \{x.callee}: \{x.decision} (cost \{x.cost_estimate})\n",
        )
      }
    }
    timed(d, "mlgo advisor", t0)
  }
  let t0 = @llvm.now_ns()
  d.x.instrument_attrs(m)
  let pipe = d.x.pipeline(opt_pipeline(d), d.opt)
  let (pk, pf) = d.x.pgo()
  m.run_passes_ex(pipe, tm, pgo=pk, prof=pf, polly=d.x.polly)
  timed(d, "optimize (\{pipe})", t0)
  if d.superopt {
    let t1 = @llvm.now_ns()
    let (text, st) = @superopt.run(m.to_text())
    if st.rewrites > 0 {
      m = ctx.parse_ir(text, "superopt")
      m.set_target(tm)
      m.run_passes(
        "function(instcombine<no-verify-fixpoint>,adce,simplifycfg)", tm,
      )
    }
    if d.verbose {
      @cfront.eprint(
        "[limitc] superopt: roots=\{st.roots} candidates=\{st.candidates} z3=\{st.z3_calls} rewrites=\{st.rewrites}\n",
      )
      for l in st.log {
        @cfront.eprint("[limitc]   \{l}\n")
      }
    }
    timed(d, "superopt", t1)
  }
  if d.stoke {
    stoke_report(d, m, tm)
  }
  m
}

///|
fn stoke_report(
  d : Driver,
  m : @llvm.Module,
  tm : @llvm.TargetMachine,
) -> Unit raise @llvm.LLVMError {
  let t0 = @llvm.now_ns()
  let path = "/tmp/limitc-stoke-\{@llvm.now_ns()}.s"
  m.emit_asm(tm, path)
  let asm = @fs.read_file_to_string(path) catch { _ => "" }
  @fs.remove_file(path) catch {
    _ => ()
  }
  let mut nf = 0
  let mut improved = 0
  // XMM return registers per function, from the IR return type
  let rets : Map[String, Array[Int32]] = {}
  for l in m.to_text().split("\n") {
    if l.has_prefix("define ") {
      match l.find("@") {
        Some(at) => {
          let head = l.view(end_offset=at).to_string()
          let rest = l.view(start_offset=at + 1).to_string()
          let name = match rest.find("(") {
            Some(k) => rest.view(end_offset=k).to_string()
            None => rest
          }
          rets[name] = if head.has_suffix(" void ") {
            []
          } else if head.has_suffix(" float ") || head.has_suffix(" double ") {
            [0]
          } else if head.contains("{") || head.contains("<") {
            [0, 1]
          } else {
            [] // integer / pointer return: no XMM register is live-out
          }
        }
        None => ()
      }
    }
  }
  for f in @stoke.functions_of_asm(asm) {
    let r = @stoke.harvest_and_search(
      f.0,
      f.1,
      ret_regs=rets.get(f.0).unwrap_or([0, 1]),
    )
    if r.harvested.length() < 2 {
      continue
    }
    nf += 1
    match r.found {
      Some(p) => {
        improved += 1
        @cfront.eprint(
          "[limitc] stoke: \{r.function}: \{r.harvested.length()} -> \{p.length()} XMM ops (\{r.method})\n",
        )
        for i in r.harvested {
          @cfront.eprint("[limitc]     - \{@stoke.fmt_ins(i)}\n")
        }
        for i in p {
          @cfront.eprint("[limitc]     + \{@stoke.fmt_ins(i)}\n")
        }
        if r.note != "" {
          @cfront.eprint("[limitc]     note: \{r.note}\n")
        }
      }
      None =>
        if d.verbose {
          @cfront.eprint(
            "[limitc] stoke: \{r.function}: \{r.harvested.length()} XMM ops, no shorter sequence\n",
          )
        }
    }
  }
  @cfront.eprint(
    "[limitc] stoke: searched \{nf} functions, \{improved} shorter fragments found (report only, not applied)\n",
  )
  timed(d, "stoke", t0)
}

///|
fn Driver::emit(
  d : Driver,
  m : @llvm.Module,
  tm : @llvm.TargetMachine,
  out : String,
) -> Unit raise @llvm.LLVMError {
  let t0 = @llvm.now_ns()
  if d.emit_llvm && d.mode == "S" {
    m.write_ir(out)
  } else if d.emit_llvm && d.mode == "c" {
    m.write_bitcode(out)
  } else if d.mode == "S" {
    m.emit_asm(tm, out)
  } else {
    m.emit_object(tm, out)
  }
  timed(d, "emit \{out}", t0)
}

///|
fn run(d : Driver) -> Unit raise @llvm.LLVMError {
  @cfront.set_target(d.arch(), char_unsigned?=d.char_unsigned)
  let prof = match d.profile_path {
    "" => @profile.Profile::default()
    p => @profile.Profile::load(p)
  }
  if prof.opt_level >= 0 {
    d.opt = prof.opt_level
  }
  if prof.pipeline != "" && d.pipeline == "" {
    d.pipeline = prof.pipeline
  }
  if prof.superopt != @profile.Off {
    d.superopt = true
  }
  if prof.mlgo_inliner != @profile.Off {
    d.mlgo = true
  }
  if prof.pgo_profile != "" && d.x.prof_use == "" && d.x.sample_use == "" {
    // .profdata from -fprofile-generate runs; .afdo/.prof = sample profile
    if prof.pgo_profile.has_suffix(".profdata") {
      d.x.prof_use = prof.pgo_profile
    } else {
      d.x.sample_use = prof.pgo_profile
      d.x.debug = true
    }
  }
  if prof.opt_flag("polly") {
    d.x.polly = true
  }
  if prof.opt_flag("hot-cold-split") {
    d.x.hot_cold = true
  }
  if prof.opt_flag("split-machine-functions") {
    d.x.split_machine_fns = true
  }
  if prof.opt_flag("fast-math") {
    d.x.fast_math = true
  }
  if prof.level("closed-world") != @profile.Off {
    d.closed_world = true
  }
  if d.inputs.length() == 0 {
    @cfront.die("no input files")
  }
  if d.mode == "E" {
    for f in d.inputs {
      let s = @cfront.preprocess_file(f, d.frontend_opts(prof))
      if d.output == "" || d.output == "-" {
        @cfront.out_print(s)
      } else {
        write_text(d.output, s)
      }
    }
    return
  }
  d.apply_super()
  d.check_target_features()
  d.x.prepare_profiles(d)
  @llvm.set_cl_options(d.x.cl_options())
  let (cpu, features) = d.tm_cpu_features()
  let tm = @llvm.TargetMachine::host(
    triple=d.tm_triple(),
    opt=d.opt.min(3),
    cpu~,
    features~,
    pic=d.pic,
  )
  if d.x.bb_addr_map || d.x.bb_sections != "" {
    if d.x.bolt != "" {
      @cfront.die(
        "Propeller (basic block sections) and BOLT are alternatives; use one",
      )
    }
    tm.set_bb_sections(addr_map=d.x.bb_addr_map, sections=d.x.bb_sections)
  }
  let ctx = @llvm.Context::new()
  if d.mode == "c" || d.mode == "S" {
    for f in d.inputs {
      if is_foreign(f) {
        @cfront.die(
          "\{f}: Rust/Zig/Fortran/D/Swift inputs are compiled in link mode (limitc main.c lib.rs -o app)",
        )
      }
      let m = d.optimize(ctx, d.module_for(ctx, f, prof), tm, false)
      let ext = if d.mode == "S" {
        if d.emit_llvm {
          ".ll"
        } else {
          ".s"
        }
      } else if d.emit_llvm {
        ".bc"
      } else {
        ".o"
      }
      let out = if d.output != "" && d.inputs.length() == 1 {
        d.output
      } else {
        base_noext(f) + ext
      }
      d.emit(m, tm, out)
    }
    return
  }
  // link mode: whole-program (LTO) by default
  let objs = []
  let mut any_cxx = false
  let src = []
  let fr = Foreign::new()
  let swift = []
  for f in d.inputs {
    if f.has_suffix(".swift") {
      swift.push(f) // one Swift module, built after the loop
    } else if is_rust(f) {
      d.build_rust(f, fr)
    } else if is_cargo(f) {
      d.build_cargo(f, fr)
    } else if lang_of_ext(f) != "" {
      d.build_tool(lang_of_ext(f), f, fr)
    } else if f.has_suffix(".a") {
      d.add_archive(f, fr)
    } else if (f.has_suffix(".o") || f.has_suffix(".bc")) &&
      @llvm.file_is_bitcode(f) {
      fr.bcs.push(f)
    } else if has_ext(f, [".o", ".so"]) || f.contains(".so.") {
      objs.push(f)
    } else {
      if is_cxx(f) {
        any_cxx = true
      }
      src.push(f)
    }
  }
  if swift.length() > 0 {
    d.build_swift(swift, fr)
  }
  let tmp_objs = []
  if src.length() > 0 || fr.bcs.length() > 0 {
    if d.lto {
      let mut main_m : @llvm.Module? = None
      let t0 = @llvm.now_ns()
      for f in src {
        let m = d.module_for(ctx, f, prof)
        match main_m {
          None => main_m = Some(m)
          Some(mm) => mm.link(m)
        }
      }
      for f in fr.bcs {
        let m = ctx.parse_file(f)
        m.set_target(tm)
        match main_m {
          None => main_m = Some(m)
          Some(mm) => mm.link(m)
        }
      }
      d.unify(main_m.unwrap(), fr)
      if d.closed_world && fr.natives.length() > 0 {
        // foreign runtimes (Rust std ...) reference symbols of the module
        let keep = fr.native_undefs()
        keep.push("main")
        let n = main_m.unwrap().internalize(keep)
        d.closed_world = false
        if d.verbose {
          @cfront.eprint(
            "[limitc] closed-world: internalized \{n} symbols (kept \{keep.length()} referenced by native runtime objects)\n",
          )
        }
      }
      timed(d, "frontend+link all modules", t0)
      let m = d.optimize(ctx, main_m.unwrap(), tm, true)
      let o = tmp_path(".o")
      m.emit_object(tm, o)
      tmp_objs.push(o)
    } else {
      for f in src {
        let m = d.optimize(ctx, d.module_for(ctx, f, prof), tm, false)
        let o = tmp_path(".o")
        m.emit_object(tm, o)
        tmp_objs.push(o)
      }
      for f in fr.bcs {
        let m0 = ctx.parse_file(f)
        m0.set_target(tm)
        d.unify(m0, Foreign::new())
        let m = d.optimize(ctx, m0, tm, false)
        let o = tmp_path(".o")
        m.emit_object(tm, o)
        tmp_objs.push(o)
      }
    }
  }
  let out = if d.output == "" { "a.out" } else { d.output }
  let linker = d.link_driver(any_cxx)
  let parts = [linker, "-o", shell_quote(out)]
  if !d.pic {
    parts.push("-no-pie")
  }
  for o in tmp_objs {
    parts.push(o)
  }
  for o in objs {
    parts.push(shell_quote(o))
  }
  for o in fr.natives {
    parts.push(shell_quote(o))
  }
  for l in d.link_args {
    parts.push(shell_quote(l))
  }
  for l in fr.flags {
    parts.push(shell_quote(l))
  }
  for l in d.x.link_args(any_cxx) {
    parts.push(l)
  }
  parts.push("-lm")
  let t1 = @llvm.now_ns()
  let rc = @llvm.system(parts.join(" "))
  timed(d, "system link", t1)
  for o in tmp_objs {
    let _ = @llvm.system("rm -f " + o)
  }
  fr.cleanup()
  if rc != 0 {
    raise @llvm.LLVMError("link failed")
  }
  d.x.post_link(d, out)
}

///|
fn main {
  let args = @env.args()
  if args.length() > 1 && args[1] == "--perf2prof" {
    perf2prof(args)
    return
  }
  if args.length() > 1 && args[1] == "--propeller-convert" {
    propeller_convert(args)
    return
  }
  if args.iter().any(a => a.has_prefix("--propeller-train=")) {
    propeller_train(args)
    return
  }
  let d = parse_args(args)
  run(d) catch {
    e => {
      @cfront.eprint("limitc: \{e}\n")
      @cfront.exit_process(1)
    }
  }
}
