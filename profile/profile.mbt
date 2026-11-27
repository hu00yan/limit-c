// limitc.toml: language-subset profile. Each rule has a level like -W/-Werror:
//   off   - not assumed, not checked (plain standard C; the default)
//   warn  - assumed by the optimiser; violations found by the frontend are
//           warnings (and the assumption is dropped where it was violated)
//   error - assumed; violations are compile errors

///|
pub(all) enum Level {
  Off
  Warn
  Error
} derive(Debug, Eq)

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
  "no-pointer-aliasing", "soa", "arena-only", "const-globals", "closed-world",
]

///|
pub struct Profile {
  mut name : String
  rules : Map[String, Level]
  mut soa_structs : Array[String]
  mut opt_level : Int // -1: use command line
  mut pipeline : String
  mut superopt : Level
  mut mlgo_inliner : Level
  mut pgo_profile : String
  opt_flags : Map[String, Level] // opt.polly, opt.hot-cold-split, opt.fast-math, ...
}

///|
pub let known_opt_flags : Array[String] = [
  "polly", "hot-cold-split", "split-machine-functions", "fast-math", "field-reorder",
  "stoke-apply",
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
  }
}

///|
pub fn Profile::level(self : Profile, rule : String) -> Level {
  self.rules.get(rule).unwrap_or(Off)
}

///|
pub suberror ProfileError {
  ProfileError(String)
} derive(Debug)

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
    None => raise ProfileError("\{key}: unknown level '\{s}' (expected off/warn/error)")
  }
}

///|
pub fn Profile::parse(text : String) -> Profile raise ProfileError {
  let kv = try parse_toml(text) catch {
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
            p.soa_structs = xs.map(x => match x {
              TStr(s) => s
              _ => ""
            })
          _ => raise ProfileError("soa.structs must be an array of strings")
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
      _ if k.has_prefix("opt.") && known_opt_flags.contains(k.view(start_offset=4).to_string()) =>
        p.opt_flags[k.view(start_offset=4).to_string()] = level_of(v, k)
      _ =>
        if k.has_prefix("rules.") {
          let r = k.view(start_offset=6).to_string()
          if !known_rules.contains(r) {
            raise ProfileError("unknown rule '\{r}' (known: \{known_rules.join(", ")})")
          }
          p.rules[r] = level_of(v, k)
        } else {
          raise ProfileError("unknown key '\{k}'")
        }
    }
  }
  if p.level("soa") != Off && p.soa_structs.length() == 0 {
    raise ProfileError("rules.soa is enabled but soa.structs is empty (SoA is per-struct opt-in)")
  }
  p
}

///|
pub fn Profile::load(path : String) -> Profile {
  let text = try @fs.read_file_to_string(path) catch {
    _ => {
      @cfront.die("cannot read profile \{path}")
      ""
    }
  }
  try Profile::parse(text) catch {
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
pub fn Profile::lint(self : Profile, globals : Array[@cfront.Obj], g : @cfront.GenOptions) -> Int {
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
