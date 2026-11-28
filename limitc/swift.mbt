// Swift on Linux: all .swift inputs form one module, compiled by swiftc with
// -wmo to one bitcode file and merged into the LTO module. Swift 6.1 and 6.2
// are built on Apple's LLVM 19 branch (their tools print "LLVM version
// 17.0.0", Apple's own numbering), so their bitcode merges; other releases
// are compiled to a native object and linked separately (warning). The
// runtime: swiftrt.o (metadata section registration) and the libraries named
// in the module's autolink entries (-lswiftCore, ...), with an rpath to the
// toolchain's lib/swift/linux.

///|
/// LLVM major a Swift release is built on (-1: unknown).
fn swift_llvm_major(ver : String) -> Int32 {
  let major = int_after(ver, "Swift version ")
  let minor = int_after(ver, "Swift version " + major.to_string() + ".")
  match (major, minor) {
    (5, 9) => 16
    (5, 10) | (6, 0) => 17
    (6, 1) | (6, 2) => 19
    _ => -1
  }
}

///|
fn Driver::build_swift(d : Driver, files : Array[String], fr : Foreign) -> Unit {
  let t0 = @llvm.now_ns()
  let tool = find_tool("LIMITC_SWIFTC", ["swiftc"])
  if tool == "" {
    @cfront.die(
      "\{files[0]}: Swift input needs swiftc 6.1 or 6.2 (LLVM 19 based, swift.org Linux toolchain); set LIMITC_SWIFTC",
    )
  }
  if d.cross() {
    @cfront.die(
      "\{files[0]}: Swift for \{gnu_triple(d.arch())} needs a Swift SDK for that target; not supported (compile Swift natively on the target)",
    )
  }
  let (_, ver) = capture(tool + " --version")
  let major = swift_llvm_major(ver)
  let merge = major == limitc_llvm_major
  if !merge {
    @cfront.eprint(
      "limitc: warning: \{tool} (\{ver.trim(chars=" \t\r\n")}) is not built on LLVM \{limitc_llvm_major}: Swift is compiled by swiftc and linked without cross-language optimisation (use Swift 6.1 or 6.2)\n",
    )
  }
  let dir = tmp_dir()
  fr.dirs.push(dir)
  let user = d.lang_args.get("swiftc").unwrap_or([])
  let name = base_noext(files[0]).replace_all(old="-", new="_")
  let out = dir + "/" + name + (if merge { ".bc" } else { ".o" })
  let a = [tool, "-wmo"]
  if !user.contains("-module-name") {
    a.push_iter(["-module-name", name].iter())
  }
  if files.iter().all(fn(f) { base_noext(f) != "main" }) {
    a.push("-parse-as-library")
  }
  match d.opt {
    0 => a.push("-Onone")
    4 | 5 => a.push("-Osize")
    _ => a.push("-O")
  }
  if d.x.debug {
    a.push("-g")
  }
  for i in d.includes {
    a.push_iter(["-Xcc", "-I" + shell_quote(i)].iter())
  }
  a.push(if merge { "-emit-bc" } else { "-emit-object" })
  a.push_iter(["-o", shell_quote(out)].iter())
  for x in user {
    a.push(shell_quote(x))
  }
  for f in files {
    a.push(shell_quote(f))
  }
  let cmd = a.join(" ")
  if d.verbose {
    @cfront.eprint("[limitc] $ \{cmd}\n")
  }
  let (rc, msg) = capture(cmd)
  if rc != 0 || !@fs.path_exists(out) {
    @cfront.eprint(msg)
    @cfront.die("\{tool} failed on \{files.join(" ")}")
  } else if msg != "" {
    @cfront.eprint(msg)
  }
  // runtime: <toolchain>/usr/lib/swift/linux, from swiftc itself
  let (_, info) = capture(
    tool + " -print-target-info | sed -n 's/.*\"runtimeResourcePath\": *\"\\(.*\\)\".*/\\1/p'",
  )
  let res = info.trim(chars=" \t\r\n").to_string()
  if res == "" {
    @cfront.die("\{tool} -print-target-info: no runtimeResourcePath")
  }
  let lib = res + "/linux"
  let root = res + "/../.."
  fr.natives.push(lib + "/" + arch_name(d.arch()) + "/swiftrt.o")
  fr.add_flags("-L" + lib + " -Wl,-rpath," + lib + " -lswiftCore")
  if merge {
    fr.bcs.push(out)
  } else {
    fr.natives.push(out)
    let (_, al) = capture(
      shell_quote(root + "/bin/swift-autolink-extract") + " " + shell_quote(out) + " -o -",
    )
    for l in al.split("\n") {
      fr.add_flags(l.to_string())
    }
  }
  if !fr.langs.contains("swift") {
    fr.langs.push("swift")
  }
  timed(d, "swift \{files.length()} file(s)", t0)
}
