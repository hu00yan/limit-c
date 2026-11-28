// Target selection. The host target is the one the loaded libLLVM reports
// (x86_64 or aarch64 Linux); `--target=aarch64-linux-gnu` on an x86-64 host
// (or `--target=x86_64-linux-gnu` on an AArch64 host) cross-compiles: LLVM
// emits for that triple and the matching GNU cross toolchain
// (`<triple>-gcc`, Debian's gcc-aarch64-linux-gnu) links against its sysroot.

///|
fn arch_of_triple(t : String) -> @cfront.Arch? {
  if t.has_prefix("aarch64") || t.has_prefix("arm64") {
    Some(@cfront.AArch64)
  } else if t.has_prefix("x86_64") || t.has_prefix("amd64") {
    Some(@cfront.X86_64)
  } else {
    None
  }
}

///|
fn host_arch() -> @cfront.Arch {
  match arch_of_triple(@llvm.default_triple()) {
    Some(a) => a
    None => {
      @cfront.die(
        "unsupported host \{@llvm.default_triple()} (limitc targets x86_64 and aarch64 Linux)",
      )
      @cfront.X86_64
    }
  }
}

///|
fn Driver::arch(d : Driver) -> @cfront.Arch {
  if d.target == "" {
    return host_arch()
  }
  match arch_of_triple(d.target) {
    Some(a) => a
    None => {
      @cfront.die(
        "unsupported target '\{d.target}' (supported: x86_64-linux-gnu, aarch64-linux-gnu)",
      )
      @cfront.X86_64
    }
  }
}

///|
fn Driver::cross(d : Driver) -> Bool {
  d.arch() != host_arch()
}

///|
fn arch_name(a : @cfront.Arch) -> String {
  match a {
    @cfront.X86_64 => "x86_64"
    @cfront.AArch64 => "aarch64"
  }
}

///|
/// GNU triple of the cross toolchain / multiarch directories.
fn gnu_triple(a : @cfront.Arch) -> String {
  arch_name(a) + "-linux-gnu"
}

///|
/// Triple for the TargetMachine: "" (libLLVM's default) when compiling for
/// the host, so host builds are unchanged.
fn Driver::tm_triple(d : Driver) -> String {
  if d.cross() {
    @cfront.target_triple()
  } else {
    ""
  }
}

///|
/// (cpu, features) for the TargetMachine. `-march=native` (the default)
/// means the host CPU, or the generic CPU of the target when cross-compiling.
/// On AArch64 `-march=armv8.2-a+crc` style names become features and
/// `-mcpu=` names a CPU.
fn Driver::tm_cpu_features(d : Driver) -> (String, String) {
  if d.cpu == "native" {
    return if d.cross() { ("generic", "") } else { ("native", "native") }
  }
  if d.arch() == @cfront.AArch64 && d.cpu.has_prefix("armv") {
    let parts = d.cpu.split("+").map(x => x.to_string()).collect()
    let base = parts[0] // armv8-a, armv8.2-a, armv9-a ...
    let v = base.view(start_offset=4).to_string().replace(old="-a", new="a")
    let feats = ["+v" + v]
    for i in 1..<parts.length() {
      let e = parts[i]
      if e == "crypto" {
        feats.push("+aes")
        feats.push("+sha2")
      } else if e.has_prefix("no") {
        feats.push("-" + e.view(start_offset=2).to_string())
      } else {
        feats.push("+" + e)
      }
    }
    return ("generic", feats.join(","))
  }
  (d.cpu, "")
}

///|
/// System include directories for the target.
fn Driver::sys_includes(d : Driver) -> Array[String] {
  let root = data_root()
  let a = d.arch()
  let gt = gnu_triple(a)
  if d.cross() {
    // Debian/Ubuntu cross sysroot (libc6-dev-arm64-cross), else multiarch
    // headers installed for the foreign architecture (libc6-dev:arm64)
    let r = [root + "/include"]
    if @fs.path_exists("/usr/\{gt}/include/stdio.h") {
      r.push("/usr/\{gt}/include")
    } else {
      r.push("/usr/include/\{gt}")
      r.push("/usr/include")
    }
    r
  } else {
    [
      root + "/include",
      "/usr/local/include",
      "/usr/include/\{gt}",
      "/usr/include",
    ]
  }
}

///|
/// Link driver: the system cc/c++ for the host, `<triple>-gcc`/`-g++` when
/// cross-compiling.
fn Driver::link_driver(d : Driver, cxx : Bool) -> String {
  if !d.cross() {
    return if cxx { "c++" } else { "cc" }
  }
  let gt = gnu_triple(d.arch())
  let tool = if cxx { gt + "-g++" } else { gt + "-gcc" }
  if first_existing(["/usr/bin/" + tool, "/usr/local/bin/" + tool]) is None {
    @cfront.die(
      "cross-linking for \{gt} needs \{tool} (Debian/Ubuntu: apt install " +
      (if cxx { "g++-" } else { "gcc-" }) +
      "\{gt})",
    )
  }
  tool
}

///|
/// Refuse optimisations that are not available for this target, with the
/// reason, instead of producing a binary nobody has validated.
fn Driver::check_target_features(d : Driver) -> Unit {
  if d.arch() != @cfront.AArch64 {
    return
  }
  if d.stoke {
    @cfront.die(
      "--stoke searches x86-64 XMM code; it is not available on AArch64",
    )
  }
  if d.x.bb_addr_map || d.x.bb_sections != "" || d.x.symbol_order != "" {
    @cfront.die(
      "Propeller (basic-block sections / symbol ordering from LBR profiles) is x86-64 only in limitc; not available on AArch64",
    )
  }
  if d.x.bolt != "" && d.cross() {
    @cfront.die(
      "BOLT for AArch64 must run on an AArch64 host (llvm-bolt and its instrumentation runtime are per-architecture); not available when cross-compiling",
    )
  }
}
