// -Osuper / --superopt-all: every slow or extra-dependency optimisation that
// is semantics-preserving, in one switch.
//
//   always: -O3, whole-program LTO, MLGO inliner, Polly, z3 superoptimizer,
//           hot/cold function splitting, hot/cold field splitting of internal
//           static struct arrays, restricted-mode optimisations (per file/fn)
//   if safe: closed-world internalisation (executable link, only sources as
//           inputs, no -shared / -rdynamic / export-dynamic)
//   if a profile exists: instrumented PGO (./limitc-profile/ or
//           default.profdata), sample PGO (./limitc-profile/perf.prof),
//           machine-function splitting; Propeller with
//           ./limitc-profile/cc_profile.txt, else BOLT with <out>.fdata
//   never implicitly: -ffast-math / FP contraction (STOKE's FMA rewrites are
//           applied only with -ffast-math / -ffp-contract=fast), field
//           reordering (changes struct layout seen by other TUs / C++).

///|
fn Driver::apply_super(d : Driver) -> Unit {
  if !d.osuper {
    return
  }
  let notes = []
  d.opt = 3
  d.lto = true
  d.mlgo = true
  d.superopt = true
  d.x.polly = true
  d.x.hot_cold = true
  d.field_split = true
  notes.push(
    "O3+LTO, MLGO inliner, Polly, z3 superopt, hot/cold function split, hot/cold field split of internal arrays",
  )
  // closed world only when nothing outside this link can reference our symbols
  let has_obj = d.inputs
    .iter()
    .any(f => has_ext(f, [".o", ".a", ".so"]) || f.contains(".so."))
  let exports = d.link_args
    .iter()
    .any(a => {
      a == "-rdynamic" ||
      a == "-shared" ||
      a.contains("export-dynamic") ||
      a.contains("-E,") ||
      a == "-Wl,-E"
    })
  // C++: libstdc++ may call user replacements (operator new, ...) by name
  let any_cxx = d.inputs.iter().any(f => is_cxx(f)) || d.lang == "c++"
  // Rust/Cargo: std's native objects call into the crate (__rust_alloc ...)
  let any_foreign = d.inputs.iter().any(f => is_foreign(f))
  if d.mode == "link" && !has_obj && !exports && !any_cxx && !any_foreign {
    d.closed_world = true
    notes.push("closed-world")
  } else {
    notes.push(
      "closed-world skipped (objects, C++, Rust or exported symbols in link)",
    )
  }
  // profiles, if any were collected
  if d.x.prof_use == "" && d.x.sample_use == "" {
    if @fs.path_exists("limitc-profile/perf.prof") {
      d.x.sample_use = "limitc-profile/perf.prof"
      d.x.debug = true
    } else if (@fs.is_dir("limitc-profile") catch { _ => false }) &&
      (@fs.read_dir("limitc-profile") catch { _ => [] }).iter().any(f => f.has_suffix(".profraw") || f.has_suffix(".profdata")) {
      d.x.prof_use = "limitc-profile"
    } else if @fs.path_exists("default.profdata") {
      d.x.prof_use = "default.profdata"
    }
  }
  if d.x.prof_use != "" {
    // Instrumented profiles are keyed by function name + CFG hash of the
    // pre-inlining IR; internalising (local names get a file prefix) or the
    // MLGO pre-simplification would make every record mismatch. The
    // measured counts drive inlining instead.
    d.mlgo = false
    d.closed_world = false
    notes.push(
      "instrumented PGO: MLGO and closed-world off (profile is keyed on the uninternalised IR)",
    )
  }
  if d.x.prof_use != "" || d.x.sample_use != "" {
    d.x.split_machine_fns = true
    notes.push(
      "PGO (\{d.x.prof_use}\{d.x.sample_use}) + machine-function splitting",
    )
  } else {
    notes.push(
      "no profile found (collect one with -fprofile-generate=limitc-profile)",
    )
  }
  let out = if d.output == "" { "a.out" } else { d.output }
  if d.x.bolt == "" && d.x.bb_sections == "" && d.mode == "link" &&
    @fs.path_exists("limitc-profile/cc_profile.txt") {
    // a Propeller profile (create_llvm_prof on an LBR machine, or
    // limitc --propeller-convert); BOLT and Propeller are alternatives
    d.x.bb_sections = "limitc-profile/cc_profile.txt"
    if @fs.path_exists("limitc-profile/ld_profile.txt") {
      d.x.symbol_order = "limitc-profile/ld_profile.txt"
    }
    notes.push("Propeller profile limitc-profile/cc_profile.txt")
  } else if d.x.bolt == "" && d.mode == "link" && @fs.path_exists(out + ".fdata") {
    d.x.bolt = out + ".fdata"
    notes.push("BOLT with \{out}.fdata")
  }
  if d.verbose {
    @cfront.eprint("[limitc] -Osuper: " + notes.join("; ") + "\n")
  }
}
