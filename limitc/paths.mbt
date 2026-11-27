// Where limitc finds its data (compiler headers, MLGO model, optional
// bundled compiler-rt / tools). Order:
//   1. $LIMITC_ROOT
//   2. <prefix>/lib/limitc   (installed layout: <prefix>/bin/limitc)
//   3. data embedded in the binary, unpacked once to $XDG_CACHE_HOME/limitc-<version>
//   4. the source tree the binary was built in (dev builds)

///|
pub let version : String = "0.2.0"

///|
extern "C" fn lc_embed_count() -> Int = "lc_embed_count"

///|
extern "C" fn lc_embed_name(i : Int) -> Bytes = "lc_embed_name"

///|
extern "C" fn lc_embed_bytes(i : Int) -> Bytes = "lc_embed_bytes"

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
let root_cache : Ref[String?] = { val: None }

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
    let installed = dirname(dirname(exe)) + "/lib/limitc"
    if has_headers(installed) {
      return installed
    }
  }
  if lc_embed_count() > 0 {
    let base = match @env.get_env_var("XDG_CACHE_HOME") {
      Some(c) if c != "" => c
      _ =>
        match @env.get_env_var("HOME") {
          Some(h) if h != "" => h + "/.cache"
          _ => "/tmp"
        }
    }
    let dir = base + "/limitc-" + version
    let stamp = dir + "/.complete"
    if !@fs.path_exists(stamp) {
      for i in 0..<lc_embed_count() {
        let name = bytes_to_string(lc_embed_name(i))
        let path = dir + "/" + name
        let _ = @llvm.system("mkdir -p " + shell_quote(dirname(path)))
        @fs.write_bytes_to_file(path, lc_embed_bytes(i)) catch {
          _ => @cfront.die("cannot unpack \{path}")
        }
      }
      @fs.write_string_to_file(stamp, version) catch { _ => () }
    }
    return dir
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
