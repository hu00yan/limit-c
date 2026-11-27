// limitc.toml: language-subset profile. Each rule has a level like -W/-Werror:
//   off   - not assumed, not checked (plain standard C; the default)
//   warn  - assumed by the optimiser; violations found by the frontend are
//           warnings (and the assumption is dropped where it was violated)
//   error - assumed; violations are compile errors

///|
#derive(Debug, Eq)
pub(all) enum Level {
  Off
  Warn
  Error
}

///|
pub fn Level::parse(s : String) -> Level? {
  match s {
    "off" | "0" | "false" => Some(Off)
    "warn" | "1" | "on" | "true" => Some(Warn)
    "error" | "2" => Some(Error)
    _ => None
  }
}

///|
pub let known_rules : Array[String] = [
  "no-pointer-aliasing", "soa", "arena-only", "const-globals", "closed-world", "no-recursion",
  "no-function-pointers", "no-volatile-setjmp", "no-varargs", "no-global-writes",
]

///|
pub struct Profile {
  mut name : String
  rules : Map[String, Level]
  mut soa_structs : Array[String]
  mut opt_level : Int32 // -1: use command line
  mut pipeline : String
  mut superopt : Level
  mut mlgo_inliner : Level
  mut pgo_profile : String
  opt_flags : Map[String, Level] // opt.polly, opt.hot-cold-split, opt.fast-math, ...
  mut restricted_files : Array[String] // [restricted].files globs: whole file is restricted C
  mut restricted_functions : Array[String] // [restricted].functions
  mut soa_abi : String // [soa].abi = "params": explicit opt-in to parameter SoA (changes the ABI)
}

///|
pub let known_opt_flags : Array[String] = [
  "polly", "hot-cold-split", "split-machine-functions", "fast-math", "field-reorder",
  "stoke-apply", "field-split",
]

///|
pub fn Profile::opt_flag(self : Profile, k : String) -> Bool {
  match self.opt_flags.get(k) {
    Some(Off) | None => false
    _ => true
  }
}

///|
pub fn Profile::default() -> Profile {
  let rules = {}
  for r in known_rules {
    rules[r] = Off
  }
  {
    name: "default",
    rules,
    soa_structs: [],
    opt_level: -1,
    pipeline: "",
    superopt: Off,
    mlgo_inliner: Off,
    pgo_profile: "",
    opt_flags: {},
    restricted_files: [],
    restricted_functions: [],
    soa_abi: "",
  }
}

///|
pub fn Profile::level(self : Profile, rule : String) -> Level {
  self.rules.get(rule).unwrap_or(Off)
}

///|
#derive(Debug)
pub suberror ProfileError {
  ProfileError(String)
}

///|
fn level_of(v : TomlValue, key : String) -> Level raise ProfileError {
  let s = match v {
    TStr(s) => s
    TBool(b) => if b { "warn" } else { "off" }
    TInt(i) => i.to_string()
    _ => raise ProfileError("\{key}: expected off/warn/error")
  }
  match Level::parse(s) {
    Some(l) => l
    None =>
      raise ProfileError(
        "\{key}: unknown level '\{s}' (expected off/warn/error)",
      )
  }
}

///|
pub fn Profile::parse(text : String) -> Profile raise ProfileError {
  let kv = parse_toml(text) catch {
    TomlError(line, msg) => raise ProfileError("line \{line}: \{msg}")
  }
  let p = Profile::default()
  for k, v in kv {
    match k {
      "profile.name" | "name" =>
        match v {
          TStr(s) => p.name = s
          _ => raise ProfileError("profile.name must be a string")
        }
      "soa.structs" =>
        match v {
          TArr(xs) =>
            p.soa_structs = xs.map(x => {
              match x {
                TStr(s) => s
                _ => ""
              }
            })
          _ => raise ProfileError("soa.structs must be an array of strings")
        }
      "restricted.files" | "restricted.functions" =>
        match v {
          TArr(xs) => {
            let a = xs.map(x => {
              match x {
                TStr(s) => s
                _ => ""
              }
            })
            if k == "restricted.files" {
              p.restricted_files = a
            } else {
              p.restricted_functions = a
            }
          }
          _ => raise ProfileError("\{k} must be an array of strings")
        }
      "soa.abi" =>
        match v {
          TStr("params") => p.soa_abi = "params"
          TStr("internal") => p.soa_abi = ""
          _ => raise ProfileError("soa.abi must be \"internal\" or \"params\"")
        }
      "opt.level" =>
        match v {
          TInt(i) => p.opt_level = i
          _ => raise ProfileError("opt.level must be an integer")
        }
      "opt.pipeline" =>
        match v {
          TStr(s) => p.pipeline = s
          _ => raise ProfileError("opt.pipeline must be a string")
        }
      "opt.superopt" => p.superopt = level_of(v, k)
      "opt.mlgo-inliner" => p.mlgo_inliner = level_of(v, k)
      "opt.pgo-profile" =>
        match v {
          TStr(s) => p.pgo_profile = s
          _ => raise ProfileError("opt.pgo-profile must be a string")
        }
      _ if k.has_prefix("opt.") &&
        known_opt_flags.contains(k.view(start_offset=4).to_string()) =>
        p.opt_flags[k.view(start_offset=4).to_string()] = level_of(v, k)
      _ =>
        if k.has_prefix("rules.") {
          let r = k.view(start_offset=6).to_string()
          if !known_rules.contains(r) {
            raise ProfileError(
              "unknown rule '\{r}' (known: \{known_rules.join(", ")})",
            )
          }
          p.rules[r] = level_of(v, k)
        } else {
          raise ProfileError("unknown key '\{k}'")
        }
    }
  }
  if p.level("soa") != Off && p.soa_structs.length() == 0 {
    raise ProfileError(
      "rules.soa is enabled but soa.structs is empty (SoA is per-struct opt-in)",
    )
  }
  if p.level("soa") != Off && p.soa_abi != "params" {
    raise ProfileError(
      "rules.soa turns `struct S *p` parameters into per-field arrays, which changes the C ABI of those functions; " +
      "set [soa] abi = \"params\" to opt in (every caller must pass field arrays). " +
      "Internal static arrays of structs in restricted code get SoA without changing any ABI.",
    )
  }
  p
}

///|
pub fn Profile::load(path : String) -> Profile {
  let text = @fs.read_file_to_string(path) catch {
    _ => {
      @cfront.die("cannot read profile \{path}")
      ""
    }
  }
  Profile::parse(text) catch {
    ProfileError(msg) => {
      @cfront.die("\{path}: \{msg}")
      Profile::default()
    }
  }
}

///|
/// Configure code generation with the profile's assumptions.
pub fn Profile::apply_gen(self : Profile, g : @cfront.GenOptions) -> Unit {
  g.implicit_restrict = self.level("no-pointer-aliasing") != Off
  g.const_globals = self.level("const-globals") != Off
  if self.level("soa") != Off {
    g.soa_structs = self.soa_structs
  }
}

///|
/// Run the profile's checks. Prints diagnostics; returns the number of errors.
/// Where a `warn` rule is violated, the corresponding assumption is dropped
/// (so the generated code stays correct).
pub fn Profile::lint(
  self : Profile,
  globals : Array[@cfront.Obj],
  g : @cfront.GenOptions,
) -> Int32 {
  let mut errors = 0
  let report = fn(level : Level, ds : Array[@cfront.Diag]) -> Unit {
    for d in ds {
      match level {
        Off => ()
        Warn => @cfront.eprint(d.render("warning") + "\n")
        Error => {
          @cfront.eprint(d.render("error") + "\n")
          errors += 1
        }
      }
    }
  }
  let na = self.level("no-pointer-aliasing")
  if na != Off {
    let ds = @cfront.lint_no_alias(globals)
    report(na, ds)
    if ds.length() > 0 && na == Warn {
      g.implicit_restrict = false
    }
  }
  // restricted-mode extensions (checked on restricted functions only)
  for r in @cfront.restricted_ext_rules {
    let lv = self.level(r)
    if lv != Off {
      report(lv, @cfront.lint_restricted_ext(globals, r))
    }
  }
  let am = self.level("arena-only")
  if am != Off {
    report(am, @cfront.lint_no_malloc(globals))
  }
  let cg = self.level("const-globals")
  if cg == Error {
    // error level: report never-written mutable globals as errors (must be const)
    report(cg, @cfront.lint_const_globals(globals))
  }
  let so = self.level("soa")
  if so != Off {
    report(so, @cfront.soa_call_violations(globals, self.soa_structs))
    for f in globals {
      if f.is_function && f.body is Some(_) {
        let (_, ds) = @cfront.soa_check(f, self.soa_structs)
        if ds.length() > 0 {
          report(so, ds)
          g.soa_disabled_fns[f.llname] = true
        }
      }
    }
  }
  errors
}

///|
/// Simple glob: `*` matches any run of characters (including `/`). A pattern
/// without `/` is matched against the basename too.
pub fn glob_match(pat : String, path : String) -> Bool {
  fn go(p : Array[Char], i : Int32, s : Array[Char], j : Int32) -> Bool {
    if i == p.length() {
      return j == s.length()
    }
    if p[i] == '*' {
      for k = j; k <= s.length(); k = k + 1 {
        if go(p, i + 1, s, k) {
          return true
        }
      }
      return false
    }
    j < s.length() && (p[i] == '?' || p[i] == s[j]) && go(p, i + 1, s, j + 1)
  }
  let base = match path.rev_find("/") {
    Some(i) => path.view(start_offset=i + 1).to_string()
    None => path
  }
  let pc = pat.to_array()
  go(pc, 0, path.to_array(), 0) ||
  go(pc, 0, base.to_array(), 0) ||
  go(["*", "/"].map(x => x.to_array()[0]) + pc, 0, path.to_array(), 0)
}

///|
/// Configure restricted mode for one input file.
pub fn Profile::apply_restricted(
  self : Profile,
  g : @cfront.GenOptions,
  file : String,
) -> Unit {
  g.restricted_file = self.restricted_files.iter().any(p => glob_match(p, file))
  g.restricted_fns = self.restricted_functions
}
