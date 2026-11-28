// Zig, Fortran (flang) and D (LDC): compilers built on LLVM that emit
// bitcode for one source file. Each needs the same LLVM major as limitc to
// merge; otherwise the file is compiled to a native object by that compiler
// and linked as is (warning). See foreign.mbt for the merge itself.

///|
/// First integer after `key` in `text`; -1 if absent.
fn int_after(text : String, key : String) -> Int32 {
  let mut from = 0
  while from < text.length() {
    match text.view(start_offset=from).find(key) {
      Some(i0) => {
        let i = from + i0
        let mut v = 0
        let mut any = false
        for c in text.view(start_offset=i + key.length()) {
          if c >= '0' && c <= '9' {
            v = v * 10 + (c.to_int() - '0'.to_int())
            any = true
          } else {
            break
          }
        }
        if any {
          return v
        }
        from = i + key.length()
      }
      None => break
    }
  }
  -1
}

///|
/// First tool name found on PATH (or the env override).
fn find_tool(envk : String, names : Array[String]) -> String {
  match @env.get_env_var(envk) {
    Some(v) if v != "" => return v
    _ => ()
  }
  for n in names {
    let (rc, _) = capture("command -v " + n)
    if rc == 0 {
      return n
    }
  }
  ""
}

///|
fn lang_title(lang : String) -> String {
  match lang {
    "zig" => "Zig"
    "fortran" => "Fortran"
    "d" => "D"
    _ => lang
  }
}

///|
/// Zig release -> LLVM major it is built on.
fn zig_llvm_major(ver : String) -> Int32 {
  match int_after(ver, "0.") {
    12 => 17
    13 => 18
    14 => 19
    15 => 20
    _ => -1
  }
}

///|
fn Driver::build_tool(d : Driver, lang : String, f : String, fr : Foreign) -> Unit {
  let t0 = @llvm.now_ns()
  let dir = tmp_dir()
  fr.dirs.push(dir)
  let stem = base_noext(f).replace_all(old="-", new="_")
  let user = d.lang_args
    .get(
      match lang {
        "zig" => "zig"
        "fortran" => "flang"
        _ => "ldc"
      },
    )
    .unwrap_or([])
  let (tool, major, hint) = match lang {
    "zig" => {
      let t = find_tool("LIMITC_ZIG", ["zig"])
      let (_, v) = if t == "" { (1, "") } else { capture(t + " version") }
      (t, zig_llvm_major(v), "Zig 0.14.x (LLVM 19); set LIMITC_ZIG")
    }
    "fortran" => {
      let t = find_tool("LIMITC_FLANG", [
        "flang-new-19", "flang-19", "flang-new", "flang",
      ])
      let (_, v) = if t == "" { (1, "") } else { capture(t + " --version") }
      (
        t,
        int_after(v, "version "),
        "flang 19 (Debian/Ubuntu: apt install flang-19); set LIMITC_FLANG",
      )
    }
    _ => {
      let t = find_tool("LIMITC_LDC", ["ldc2"])
      let (_, v) = if t == "" { (1, "") } else { capture(t + " --version") }
      (
        t,
        int_after(v, "LLVM "),
        "LDC built with LLVM 19 (Debian 13: apt install ldc, 1.40); set LIMITC_LDC",
      )
    }
  }
  if tool == "" {
    @cfront.die("\{f}: \{lang_title(lang)} input needs \{hint}")
  }
  let merge = major == limitc_llvm_major
  if !merge {
    @cfront.eprint(
      "limitc: warning: \{tool} uses LLVM \{major}, limitc uses LLVM \{limitc_llvm_major}: \{f} is compiled by \{tool} and linked without cross-language optimisation (use \{hint})\n",
    )
  }
  let out = dir + "/" + stem + (if merge { ".bc" } else { ".o" })
  let a = [tool]
  match lang {
    "zig" => {
      let mode = match d.opt {
        0 => "Debug"
        4 | 5 => "ReleaseSmall"
        _ => "ReleaseFast"
      }
      a.push_iter(
        [
          "build-obj", "-O", mode, "-lc", "-fno-stack-check", "--name", stem, "--cache-dir",
          shell_quote(
            env_or("XDG_CACHE_HOME", env_or("HOME", "/tmp") + "/.cache") +
            "/limitc/zig-local",
          ),
        ].iter(),
      )
      if d.pic {
        a.push("-fPIC")
      }
      if !d.x.debug {
        a.push("-fstrip")
      }
      if d.cross() {
        a.push_iter(["-target", "aarch64-linux-gnu", "-mcpu", "baseline"].iter())
      } else if d.cpu != "native" {
        a.push("-mcpu=" + d.cpu.replace_all(old="-", new="_"))
      }
      if merge {
        a.push_iter(["-fno-emit-bin", "-femit-llvm-bc=" + shell_quote(out)].iter())
      } else {
        a.push("-femit-bin=" + shell_quote(out))
      }
    }
    "fortran" => {
      let lvl = match d.opt {
        0 => "-O0"
        1 => "-O1"
        3 => "-O3"
        _ => "-O2"
      }
      let mdir = d.module_dir(fr)
      a.push_iter(["-c", lvl, "-module-dir", shell_quote(mdir), "-I", shell_quote(mdir)].iter())
      for i in d.includes {
        a.push("-I" + shell_quote(i))
      }
      if d.pic {
        a.push("-fPIC")
      }
      if d.x.debug {
        a.push("-g")
      }
      if d.cross() {
        a.push("--target=aarch64-linux-gnu")
      }
      if merge {
        a.push("-emit-llvm")
      }
      a.push_iter(["-o", shell_quote(out)].iter())
    }
    _ => {
      a.push("-c")
      match d.opt {
        0 => ()
        4 => a.push("-Os")
        5 => a.push("-Oz")
        _ => a.push("-O3")
      }
      for i in d.includes {
        a.push("-I" + shell_quote(i))
      }
      if d.pic {
        a.push("-relocation-model=pic")
      }
      if d.x.debug {
        a.push("-g")
      }
      if d.cross() {
        a.push("-mtriple=aarch64-linux-gnu")
      } else if d.cpu == "native" {
        a.push("-mcpu=native")
      } else {
        a.push("-mcpu=" + d.cpu)
      }
      if merge {
        a.push("-output-bc")
      }
      a.push("-of=" + shell_quote(out))
    }
  }
  for x in user {
    a.push(shell_quote(x))
  }
  a.push(shell_quote(f))
  let cmd = a.join(" ")
  if d.verbose {
    @cfront.eprint("[limitc] $ \{cmd}\n")
  }
  let (rc, msg) = capture(cmd)
  if rc != 0 || !@fs.path_exists(out) {
    @cfront.eprint(msg)
    @cfront.die("\{tool} failed on \{f}")
  } else if msg != "" {
    @cfront.eprint(msg)
  }
  if merge {
    fr.bcs.push(out)
  } else {
    fr.natives.push(out)
  }
  d.add_runtime(lang, tool, user, fr)
  if !fr.langs.contains(lang) {
    fr.langs.push(lang)
  }
  timed(d, "\{lang} \{f}", t0)
}

///|
/// One Fortran module directory per link (modules used across files).
fn Driver::module_dir(d : Driver, fr : Foreign) -> String {
  ignore(d)
  for x in fr.dirs {
    if x.has_suffix(".fmod") {
      return x
    }
  }
  let p = tmp_path(".fmod")
  @fs.create_dir(p) catch {
    _ => @cfront.die("cannot create \{p}")
  }
  fr.dirs.push(p)
  p
}

///|
/// Link flags of the language runtime.
fn Driver::add_runtime(
  d : Driver,
  lang : String,
  tool : String,
  user : Array[String],
  fr : Foreign,
) -> Unit {
  match lang {
    "zig" => fr.add_flags(d.zig_rt(tool))
    "fortran" => {
      let rt = match @env.get_env_var("LIMITC_FLANG_RT") {
        Some(p) if p != "" => p
        _ => {
          if d.cross() {
            @cfront.die(
              "Fortran for \{gnu_triple(d.arch())}: the Flang runtime (libFortranRuntime.a) for that target is needed; set LIMITC_FLANG_RT=DIR",
            )
          }
          let (_, real) = capture("readlink -f \"$(command -v " + tool + ")\"")
          let bin = real.trim(chars=" \t\r\n").to_string()
          match bin.rev_find("/bin/") {
            Some(i) => bin.view(end_offset=i).to_string() + "/lib"
            None => "/usr/lib/llvm-19/lib"
          }
        }
      }
      fr.add_flags("-L" + rt + " -lFortranRuntime -lFortranDecimal -lstdc++ -lm")
    }
    _ =>
      if !user.contains("-betterC") {
        match @env.get_env_var("LIMITC_LDC_RT") {
          Some(p) if p != "" => fr.add_flags("-L" + p)
          _ =>
            if d.cross() {
              @cfront.die(
                "D for \{gnu_triple(d.arch())}: druntime/phobos for that target are needed; set LIMITC_LDC_RT=DIR (or use -Xldc -betterC)",
              )
            }
        }
        fr.add_flags("-lphobos2-ldc -ldruntime-ldc -lpthread -lm -ldl -lrt -lz")
      }
  }
}

///|
/// Zig's compiler_rt (128/256-bit integer and f128 helpers such as
/// __muloti4, __udivei4, sqrtq that libgcc lacks), built once per Zig
/// version and target into $XDG_CACHE_HOME/limitc. Its copies of libc/libm
/// functions (memcpy, sin, ...) are made local so they never replace the C
/// library's; it is an archive, so it is linked only when needed.
fn Driver::zig_rt(d : Driver, zig : String) -> String {
  let (_, ver) = capture(zig + " version")
  let ver = ver.trim(chars=" \t\r\n").to_string()
  let arch = if d.cross() { "aarch64" } else { "x86_64" }
  let cdir = env_or("XDG_CACHE_HOME", env_or("HOME", "/tmp") + "/.cache") +
    "/limitc"
  let out = cdir + "/zigrt-" + ver + "-" + arch + ".a"
  if @fs.path_exists(out) {
    return out
  }
  let w = tmp_dir()
  let target = if d.cross() { " -target aarch64-linux-gnu -mcpu baseline" } else { "" }
  let script =
    #|set -e
    #|cd "$W"
    #|lib=$("$Z" env | sed -n 's/.*"lib_dir": *"\([^"]*\)".*/\1/p')
    #|"$Z" build-lib "$lib/compiler_rt.zig" -O ReleaseFast -fPIC -lc --name zigrt $T --cache-dir "$C/zig-local" -femit-bin=rt.a
    #|ar x rt.a
    #|o=$(ar t rt.a | head -1); o=${o#./}
    #|for l in libc.so.6 libm.so.6; do nm -D --defined-only "$(gcc -print-file-name=$l)"; done | awk '{print $NF}' | sed 's/@.*//' | sort -u > libc.syms
    #|nm -g --defined-only "$o" | awk '{print $NF}' | sort -u > rt.syms
    #|comm -12 rt.syms libc.syms > local.syms
    #|oc=$(command -v llvm-objcopy-19 || command -v llvm-objcopy || echo objcopy)
    #|"$oc" --localize-symbols=local.syms "$o"
    #|rm -f out.a; ar rcs out.a "$o"
    #|mkdir -p "$C"; mv out.a "$OUT.tmp$$"; mv "$OUT.tmp$$" "$OUT"
  let (rc, log) = capture(
    "W=" + shell_quote(w) + " Z=" + shell_quote(zig) + " T=" + shell_quote(target) +
    " C=" + shell_quote(cdir) + " OUT=" + shell_quote(out) + " sh -c " + shell_quote(script),
  )
  let _ = @llvm.system("rm -rf " + shell_quote(w))
  if rc != 0 {
    @cfront.die("building Zig's compiler_rt failed:\n" + log)
  }
  out
}
