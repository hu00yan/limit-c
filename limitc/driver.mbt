// limitc: pure-MoonBit compiler driver.
//   C      -> cfront (MoonBit) -> LLVM IR text -> libLLVM (in-process FFI)
//   C++    -> clang++ -emit-llvm (frontend only, no LLVM passes) -> .bc -> libLLVM
// All modules go through one MoonBit-driven optimise + emit path.

///|
struct Driver {
  mut mode : String // "link" | "c" | "S" | "E"
  mut emit_llvm : Bool
  mut output : String
  mut opt : Int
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
  mut pic : Bool
  mut cpu : String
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
      #|  -march=CPU           default: native
      #|  -v                   timings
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
    pic: true,
    cpu: "native",
  }
  let mut i = 1
  let n = args.length()
  fn take(i : Int) -> String {
    if i + 1 < n {
      args[i + 1]
    } else {
      @cfront.die("missing argument after \{args[i]}")
      ""
    }
  }

  while i < n {
    let a = args[i]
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
      "--no-lto" => d.lto = false
      "-o" => {
        d.output = take(i)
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
      "-Os" => d.opt = 4
      "-Oz" => d.opt = 5
      "-fwrapv" | "-fno-strict-overflow" => {
        d.wrapv = true
        d.cxx_args.push(a)
      }
      "-fno-common" => d.common = false
      "-fcommon" => d.common = true
      "-fno-pic" | "-fno-PIC" | "-fno-pie" | "-no-pie" => {
        d.pic = false
        if a == "-no-pie" {
          d.link_args.push(a)
        }
      }
      "-pthread" | "-lpthread" | "-rdynamic" | "-static" => d.link_args.push(a)
      _ =>
        if a.has_prefix("-I") {
          d.includes.push(a.view(start_offset=2).to_string())
        } else if a.has_prefix("-D") {
          d.defines.push(a.view(start_offset=2).to_string())
        } else if a.has_prefix("-U") {
          d.undefs.push(a.view(start_offset=2).to_string())
        } else if a.has_prefix("-l") || a.has_prefix("-L") || a.has_prefix("-Wl,") {
          d.link_args.push(a)
        } else if a.has_prefix("-march=") {
          d.cpu = a.view(start_offset=7).to_string()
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
fn sys_includes() -> Array[String] {
  let root = match @env.get_env_var("LIMITC_ROOT") {
    Some(r) => r
    None => "/workspace/limit-c-mbtcc"
  }
  [root + "/include", "/usr/local/include", "/usr/include/x86_64-linux-gnu", "/usr/include"]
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
  try @fs.write_bytes_to_file(path, @cfront.latin1_bytes(s)) catch {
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
let tmp_counter : Ref[Int] = { val: 0 }

///|
fn tmp_path(ext : String) -> String {
  tmp_counter.val += 1
  "/tmp/limitc-\{@llvm.now_ns()}-\{tmp_counter.val}\{ext}"
}

///|
fn Driver::frontend_opts(d : Driver, prof : @profile.Profile) -> @cfront.FrontendOptions {
  let incs = d.includes.copy()
  for s in sys_includes() {
    incs.push(s)
  }
  let g = @cfront.GenOptions::default()
  g.common_symbols = d.common
  g.wrapv = d.wrapv
  prof.apply_gen(g)
  let defs = d.defines.copy()
  defs.push("__limitc__=1")
  @cfront.FrontendOptions::new(include_paths=incs, defines=defs, undefs=d.undefs, gen=g)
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
    let bc = tmp_path(".bc")
    let parts = [
      "clang++", "-std=gnu++17", "-O2", "-Xclang", "-disable-llvm-passes", "-emit-llvm",
      "-c", shell_quote(f), "-o", bc,
    ]
    if d.pic {
      parts.push("-fPIC")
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
  let (globals, asm) = @cfront.parse_file(f, fo)
  timed(d, "parse \{f}", t0)
  let nerr = prof.lint(globals, fo.gen)
  if nerr > 0 {
    raise @llvm.LLVMError("\{f}: \{nerr} profile error(s) (profile '\{prof.name}')")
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
fn Driver::optimize(d : Driver, m : @llvm.Module, tm : @llvm.TargetMachine) -> Unit raise @llvm.LLVMError {
  let t0 = @llvm.now_ns()
  m.set_target(tm)
  m.verify()
  m.run_passes(opt_pipeline(d), tm)
  timed(d, "optimize (\{opt_pipeline(d)})", t0)
}

///|
fn Driver::emit(d : Driver, m : @llvm.Module, tm : @llvm.TargetMachine, out : String) -> Unit raise @llvm.LLVMError {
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
  let tm = @llvm.TargetMachine::host(opt=d.opt.min(3), cpu=d.cpu, features=if d.cpu == "native" { "native" } else { "" }, pic=d.pic)
  let ctx = @llvm.Context::new()
  if d.mode == "c" || d.mode == "S" {
    for f in d.inputs {
      let m = d.module_for(ctx, f, prof)
      d.optimize(m, tm)
      let ext = if d.mode == "S" {
        if d.emit_llvm { ".ll" } else { ".s" }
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
  for f in d.inputs {
    if has_ext(f, [".o", ".a", ".so"]) || f.contains(".so.") {
      objs.push(f)
    } else {
      if is_cxx(f) {
        any_cxx = true
      }
      src.push(f)
    }
  }
  let tmp_objs = []
  if src.length() > 0 {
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
      timed(d, "frontend+link all modules", t0)
      let m = main_m.unwrap()
      d.optimize(m, tm)
      let o = tmp_path(".o")
      m.emit_object(tm, o)
      tmp_objs.push(o)
    } else {
      for f in src {
        let m = d.module_for(ctx, f, prof)
        d.optimize(m, tm)
        let o = tmp_path(".o")
        m.emit_object(tm, o)
        tmp_objs.push(o)
      }
    }
  }
  let out = if d.output == "" { "a.out" } else { d.output }
  let linker = if any_cxx { "c++" } else { "cc" }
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
  for l in d.link_args {
    parts.push(shell_quote(l))
  }
  parts.push("-lm")
  let t1 = @llvm.now_ns()
  let rc = @llvm.system(parts.join(" "))
  timed(d, "system link", t1)
  for o in tmp_objs {
    let _ = @llvm.system("rm -f " + o)
  }
  if rc != 0 {
    raise @llvm.LLVMError("link failed")
  }
}

///|
fn main {
  let d = parse_args(@env.args())
  try run(d) catch {
    e => {
      @cfront.eprint("limitc: \{e}\n")
      @cfront.exit_process(1)
    }
  }
}
