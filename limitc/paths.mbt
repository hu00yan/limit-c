// Where limitc finds its data (compiler headers, MLGO model). LLVM itself,
// its tools and compiler-rt come from the system LLVM 19 (see toolchain.mbt).
// Order:
//   1. $LIMITC_ROOT
//   2. <prefix>/share/limitc (installed layout: <prefix>/bin/limitc)
//   3. <prefix>/lib/limitc   (0.2.0 layout)
//   4. the source tree the binary was built in (dev builds)

///|
pub let version : String = "0.1.3"

///|
extern "C" fn lc_self_exe() -> Bytes = "lc_self_exe"

///|
fn bytes_to_string(b : Bytes) -> String {
  @utf8.decode_lossy(b)
}

///|
fn dirname(p : String) -> String {
  match p.rev_find("/") {
    Some(0) => "/"
    Some(i) => p.view(end_offset=i).to_string()
    None => "."
  }
}

///|
let root_cache : Ref[String?] = { val: None, }

///|
fn has_headers(dir : String) -> Bool {
  @fs.path_exists(dir + "/include/stddef.h")
}

///|
fn find_root() -> String {
  match @env.get_env_var("LIMITC_ROOT") {
    Some(r) => return r
    None => ()
  }
  let exe = bytes_to_string(lc_self_exe())
  if exe != "" {
    for sub in ["/share/limitc", "/lib/limitc"] {
      let installed = dirname(dirname(exe)) + sub
      if has_headers(installed) {
        return installed
      }
    }
  }
  if exe != "" {
    // <root>/_build/native/<mode>/build/limitc/limitc.exe
    let dev = dirname(dirname(dirname(dirname(dirname(dirname(exe))))))
    if has_headers(dev) {
      return dev
    }
  }
  "/workspace/limit-c-mbtcc"
}

///|
fn data_root() -> String {
  match root_cache.val {
    Some(r) => r
    None => {
      let r = find_root()
      root_cache.val = Some(r)
      r
    }
  }
}
