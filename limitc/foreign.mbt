// Foreign-language inputs merged into the one LTO module.
//
// A language joins the unified pipeline when its compiler can emit LLVM 19
// bitcode. limitc takes that bitcode (directly, or as the bitcode members of
// an archive, the way a linker plugin would), links it with the C/C++
// modules, runs one optimisation pipeline over everything and links the
// language runtime's native objects normally.
//
//   .rs          rustc --crate-type=staticlib -C linker-plugin-lto
//   Cargo.toml   cargo rustc --crate-type staticlib (RUSTFLAGS=-C linker-plugin-lto)
//   .a           members that are bitcode are merged, the rest is linked
//   .o / .bc     merged when the file is bitcode
//
// If the language compiler's LLVM major differs from limitc's (19), its
// bitcode cannot be read safely: the code is compiled to native objects by
// that compiler and linked without cross-language optimisation (warning).

///|
struct Foreign {
  bcs : Array[String] // bitcode files to merge
  natives : Array[String] // native archives/objects to link
  flags : Array[String] // runtime link flags (-lgcc_s ...)
  dirs : Array[String] // temporary directories
  langs : Array[String] // languages seen (for -v and -Osuper decisions)
}

///|
fn Foreign::new() -> Foreign {
  { bcs: [], natives: [], flags: [], dirs: [], langs: [] }
}

///|
fn Foreign::add_flags(fr : Foreign, s : String) -> Unit {
  for t in s.split(" ") {
    let t = t.to_string().trim(chars=" \t\r\n").to_string()
    if t != "" && !fr.flags.contains(t) {
      fr.flags.push(t)
    }
  }
}

///|
fn Foreign::cleanup(fr : Foreign) -> Unit {
  for d in fr.dirs {
    let _ = @llvm.system("rm -rf " + shell_quote(d))
  }
}

///|
fn is_rust(f : String) -> Bool {
  f.has_suffix(".rs")
}

///|
fn is_cargo(f : String) -> Bool {
  f == "Cargo.toml" || f.has_suffix("/Cargo.toml")
}

///|
/// Inputs handled here (not by cfront/clang++) in link mode.
fn is_foreign(f : String) -> Bool {
  is_rust(f) || is_cargo(f) || lang_of_ext(f) != ""
}

///|
/// Languages compiled by an LLVM-based compiler to bitcode (build_tool).
fn lang_of_ext(f : String) -> String {
  if f.has_suffix(".zig") {
    "zig"
  } else if has_ext(f, [".f90", ".f95", ".f03", ".f08", ".f", ".for", ".F90", ".F95", ".F03", ".F08", ".F"]) {
    "fortran"
  } else if f.has_suffix(".d") {
    "d"
  } else if f.has_suffix(".swift") {
    "swift"
  } else {
    ""
  }
}

///|
fn env_or(k : String, dflt : String) -> String {
  match @env.get_env_var(k) {
    Some(v) if v != "" => v
    _ => dflt
  }
}

///|
/// Run a shell command; (exit code, stdout+stderr).
fn capture(cmd : String) -> (Int32, String) {
  let out = tmp_path(".txt")
  let rc = @llvm.system(cmd + " > " + out + " 2>&1")
  let s = @fs.read_file_to_string(out) catch { _ => "" }
  let _ = @llvm.system("rm -f " + out)
  (rc, s)
}

///|
/// LLVM major version a compiler was built with, from `CMD -vV`-style output
/// containing "LLVM version: X.Y.Z"; -1 if unknown.
fn llvm_major_of(text : String) -> Int32 {
  match text.find("LLVM version: ") {
    Some(i) => {
      let rest = text.view(start_offset=i + 14)
      let mut v = 0
      let mut any = false
      for c in rest {
        if c >= '0' && c <= '9' {
          v = v * 10 + (c.to_int() - '0'.to_int())
          any = true
        } else {
          break
        }
      }
      if any {
        v
      } else {
        -1
      }
    }
    None => -1
  }
}

///|
let limitc_llvm_major : Int32 = 19

///|
fn tmp_dir() -> String {
  let p = tmp_path(".d")
  @fs.create_dir(p) catch {
    _ => @cfront.die("cannot create \{p}")
  }
  p
}

///|
/// "native-static-libs: -lgcc_s -lutil ..." note printed by rustc.
fn native_static_libs(text : String) -> String {
  match text.find("native-static-libs: ") {
    Some(i) => {
      let rest = text.view(start_offset=i + 20).to_string()
      let mut end = rest.length()
      for k, c in rest {
        if c == '\n' || c == '"' || c == '\\' {
          end = k
          break
        }
      }
      rest.view(end_offset=end).to_string()
    }
    None => ""
  }
}

///|
fn rust_target(d : Driver) -> String {
  match d.arch() {
    @cfront.AArch64 => "aarch64-unknown-linux-gnu"
    _ => "x86_64-unknown-linux-gnu"
  }
}

///|
fn rust_opt(d : Driver) -> String {
  match d.opt {
    0 => "0"
    1 => "1"
    4 => "s"
    5 => "z"
    2 => "2"
    _ => "3"
  }
}

///|
/// rustc -C flags shared by the .rs and Cargo paths.
fn Driver::rust_codegen_flags(d : Driver, merge : Bool) -> Array[String] {
  let r = []
  if merge {
    r.push("-Clinker-plugin-lto")
  }
  if d.cpu == "native" {
    if !d.cross() {
      r.push("-Ctarget-cpu=native")
    }
  } else if !d.cpu.has_prefix("armv") {
    r.push("-Ctarget-cpu=" + d.cpu)
  }
  if d.x.debug {
    r.push("-Cdebuginfo=2")
  }
  r
}

///|
/// Which rustc, and whether its bitcode can be merged (same LLVM major).
fn Driver::rust_toolchain(d : Driver) -> (String, Bool) {
  let rustc = env_or("LIMITC_RUSTC", "rustc")
  let (rc, vv) = capture(rustc + " -vV")
  if rc != 0 {
    @cfront.die(
      "Rust input needs rustc (\{rustc} -vV failed). Install a rustc built with LLVM \{limitc_llvm_major} (Debian 13: apt install rustc; rustup: 1.82-1.86) or set LIMITC_RUSTC",
    )
  }
  let maj = llvm_major_of(vv)
  let merge = maj == limitc_llvm_major
  if !merge {
    @cfront.eprint(
      "limitc: warning: \{rustc} uses LLVM \{maj}, limitc uses LLVM \{limitc_llvm_major}: Rust code is optimised by rustc and linked without cross-language optimisation (use a rustc with LLVM \{limitc_llvm_major}: 1.82-1.86, or set LIMITC_RUSTC)\n",
    )
  }
  if d.cross() {
    let t = rust_target(d)
    let (_, libdir) = capture(rustc + " --print target-libdir --target " + t)
    let ld = libdir.trim(chars=" \t\r\n").to_string()
    let ok = @fs.read_dir(ld) catch { _ => [][:] }
    if !ok.iter().any(x => x.has_prefix("libstd-")) {
      @cfront.die(
        "Rust standard library for \{t} not found (\{ld}). Install it: Debian/Ubuntu 'apt install libstd-rust-dev:arm64' (multiarch), rustup 'rustup target add \{t}'",
      )
    }
  }
  (rustc, merge)
}

///|
/// rustc a crate root into a staticlib (bitcode crate + native std).
fn Driver::build_rust(d : Driver, f : String, fr : Foreign) -> Unit {
  let t0 = @llvm.now_ns()
  let (rustc, merge) = d.rust_toolchain()
  let dir = tmp_dir()
  fr.dirs.push(dir)
  let crate_name = base_noext(f).replace_all(old="-", new="_")
  let lib = dir + "/lib" + crate_name + ".a"
  let parts = [
    rustc,
    "--crate-type=staticlib",
    "--crate-name",
    crate_name,
    "-Copt-level=" + rust_opt(d),
    "-Ccodegen-units=1",
    "--print",
    "native-static-libs",
    "--target",
    rust_target(d),
  ]
  let rargs = d.lang_args.get("rustc").unwrap_or([])
  if !rargs.iter().any(a => a.has_prefix("--edition")) {
    parts.push("--edition=2021")
  }
  for x in d.rust_codegen_flags(merge) {
    parts.push(x)
  }
  for x in rargs {
    parts.push(shell_quote(x))
  }
  parts.push("-o")
  parts.push(shell_quote(lib))
  parts.push(shell_quote(f))
  let (rc, out) = capture(parts.join(" "))
  if rc != 0 {
    @cfront.eprint(out)
    @cfront.die("rustc failed on \{f}")
  }
  fr.add_flags(native_static_libs(out))
  if !fr.langs.contains("rust") {
    fr.langs.push("rust")
  }
  timed(d, "rustc \{f}", t0)
  d.add_archive(lib, fr)
}

///|
/// Cargo crate (lib target) built as a staticlib with bitcode for every
/// crate of the dependency graph (std stays native).
fn Driver::build_cargo(d : Driver, manifest : String, fr : Foreign) -> Unit {
  let t0 = @llvm.now_ns()
  let (_, merge) = d.rust_toolchain()
  let cargo = env_or("LIMITC_CARGO", "cargo")
  let rf = d.rust_codegen_flags(merge)
  let user_rf = env_or("RUSTFLAGS", "")
  let rustflags = if user_rf == "" {
    rf.join(" ")
  } else {
    user_rf + " " + rf.join(" ")
  }
  let opt = rust_opt(d)
  let envs = [
    "RUSTFLAGS=" + shell_quote(rustflags),
    "CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1",
    "CARGO_PROFILE_RELEASE_LTO=false",
    "CARGO_PROFILE_RELEASE_OPT_LEVEL=" + (if opt == "s" || opt == "z" { "'\"" + opt + "\"'" } else { opt }),
    "CARGO_PROFILE_RELEASE_DEBUG=" + (if d.x.debug { "true" } else { "false" }),
  ]
  match @env.get_env_var("LIMITC_RUSTC") {
    Some(r) if r != "" => envs.push("RUSTC=" + shell_quote(r))
    _ => ()
  }
  let jout = tmp_path(".json")
  let jerr = tmp_path(".err")
  // --target: RUSTFLAGS then apply to the target crates only, not to build
  // scripts and proc macros (which cargo links itself)
  let cmd = "env " +
    envs.join(" ") +
    " " +
    cargo +
    " rustc --release --lib --crate-type staticlib --manifest-path " +
    shell_quote(manifest) +
    " --target " +
    rust_target(d) +
    " --message-format=json-render-diagnostics -- --print native-static-libs > " +
    jout +
    " 2> " +
    jerr
  if d.verbose {
    @cfront.eprint("[limitc] $ \{cmd}\n")
  }
  let rc = @llvm.system(cmd)
  let js = @fs.read_file_to_string(jout) catch { _ => "" }
  let es = @fs.read_file_to_string(jerr) catch { _ => "" }
  let _ = @llvm.system("rm -f " + jout + " " + jerr)
  if rc != 0 {
    @cfront.eprint(es)
    @cfront.die("cargo failed on \{manifest}")
  }
  // the root package's staticlib is the last compiler-artifact with a .a
  let mut lib = ""
  for l in js.split("\n") {
    let l = l.to_string()
    if l.contains("\"compiler-artifact\"") {
      match l.find(".a\"") {
        Some(_) => {
          let mut k = l.length() - 1
          let mut end = -1
          while k > 2 {
            if l.view(start_offset=k - 2, end_offset=k + 1).to_string() == ".a\"" {
              end = k
              break
            }
            k -= 1
          }
          if end > 0 {
            let mut s = end - 1
            while s > 0 && l.view(start_offset=s - 1, end_offset=s).to_string() != "\"" {
              s -= 1
            }
            lib = l.view(start_offset=s, end_offset=end).to_string()
          }
        }
        None => ()
      }
    }
  }
  if lib == "" {
    @cfront.die(
      "cargo built no staticlib for \{manifest} (does it have a [lib] target?)",
    )
  }
  let nsl = native_static_libs(es)
  fr.add_flags(
    if nsl == "" {
      native_static_libs(js)
    } else {
      nsl
    },
  )
  if !fr.langs.contains("rust") {
    fr.langs.push("rust")
  }
  timed(d, "cargo \{manifest}", t0)
  d.add_archive(lib, fr)
}

///|
/// Archive input: bitcode members are merged, the native rest is linked.
fn Driver::add_archive(d : Driver, a : String, fr : Foreign) -> Unit {
  let t0 = @llvm.now_ns()
  // the native part (e.g. Rust's std, 240 objects) is the same build after
  // build: cached by content hash in $XDG_CACHE_HOME/limitc/
  let sig = @llvm.ar_native_sig(a)
  let cdir = env_or("XDG_CACHE_HOME", env_or("HOME", "/tmp") + "/.cache") +
    "/limitc"
  let cached = cdir + "/native-" + sig + ".a"
  let dir = tmp_dir()
  let hit = sig != "" && @fs.path_exists(cached)
  let n = if hit {
    @llvm.ar_split_bitcode(a, dir)
  } else {
    @llvm.ar_split(a, dir)
  }
  if n <= 0 {
    let _ = @llvm.system("rm -rf " + shell_quote(dir))
    fr.natives.push(a)
    return
  }
  fr.dirs.push(dir)
  let files = (@fs.read_dir(dir) catch { _ => [][:] }).to_array()
  files.sort()
  let mut nobj = 0
  for x in files {
    if x.has_suffix(".bc") {
      fr.bcs.push(dir + "/" + x)
    } else if x.has_suffix(".o") {
      nobj += 1
    }
  }
  if hit {
    fr.natives.push(cached)
  } else if nobj > 0 {
    // keep archive semantics for the native part (only what is needed)
    let ar = if d.cross() { gnu_triple(d.arch()) + "-ar" } else { "ar" }
    let rc = @llvm.system(
      "cd " + shell_quote(dir) + " && " + ar + " rcs native.a [0-9]*.o",
    )
    if rc != 0 {
      @cfront.die("ar failed for the native part of \{a}")
    }
    let na = dir + "/native.a"
    // publish atomically; a failure only costs the cache
    let tmpc = cached + ".\{@llvm.now_ns()}.tmp"
    let _ = @llvm.system(
      "mkdir -p " + shell_quote(cdir) + " && cp " + shell_quote(na) + " " +
      shell_quote(tmpc) + " && mv -f " + shell_quote(tmpc) + " " +
      shell_quote(cached) + " 2>/dev/null",
    )
    fr.natives.push(na)
  }
  timed(
    d,
    "split \{a} (\{n} bitcode members, native part \{if hit { "cached" } else { nobj.to_string() + " objects" }})",
    t0,
  )
}

///|
/// Symbols the native objects of foreign runtimes reference: they must
/// stay external in the merged module.
fn Foreign::native_undefs(fr : Foreign) -> Array[String] {
  if fr.natives.length() == 0 {
    return []
  }
  let (_, out) = capture(
    "nm -u -P " + fr.natives.map(shell_quote).join(" ") + " 2>/dev/null",
  )
  let r = []
  for l in out.split("\n") {
    let l = l.to_string()
    match l.find(" ") {
      Some(i) => r.push(l.view(end_offset=i).to_string())
      None => ()
    }
  }
  r
}

///|
/// Merged-module fixups once every module is in: functions compiled for the
/// generic CPU by another frontend follow limitc's -march (so inlining is
/// allowed both ways), and Rust-internal symbols become internal.
fn Driver::unify(d : Driver, m : @llvm.Module, fr : Foreign) -> Unit {
  let n1 = m.remove_fn_attr_if("target-cpu", ["x86-64", "generic"])
  let _ = m.remove_fn_attr_if("tune-cpu", ["generic"])
  // baseline feature lists (clang "+cmov,+cx8,...", LDC "+cx16", rustc
  // aarch64 "+v8a,+outline-atomics") would block inlining with functions
  // that use the TargetMachine's features: drop them when the target has them
  let _ = m.strip_features_subset(d.feature_superset())
  let _ = m.wrap_fp128_intrinsics()
  if fr.langs.contains("swift") {
    let _ = m.drop_callsite_noinline()
    for fl in m.section_strings(".swift1_autolink_entries") {
      fr.add_flags(fl)
    }
  }
  if fr.langs.contains("rust") {
    let n2 = m.internalize_rust(fr.native_undefs())
    if d.verbose {
      @cfront.eprint(
        "[limitc] foreign: \{fr.bcs.length()} bitcode module(s) (\{fr.langs.join(",")}), \{n1} generic-cpu functions retargeted, \{n2} Rust symbols internalized\n",
      )
    }
  }
}

///|
/// Features every function compiled by limitc for this target has: the
/// architecture baseline, plus the host's when compiling for -march=native.
fn Driver::feature_superset(d : Driver) -> Array[String] {
  let r = match d.arch() {
    @cfront.AArch64 => ["neon", "fp-armv8", "v8a", "outline-atomics"]
    _ => ["cmov", "cx8", "fxsr", "mmx", "sse", "sse2", "x87", "64bit"]
  }
  if d.cpu == "native" && !d.cross() {
    for f in @llvm.host_features().split(",") {
      let f = f.to_string()
      if f.has_prefix("+") {
        r.push(f.view(start_offset=1).to_string())
      }
    }
  }
  r
}
