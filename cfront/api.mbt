// Public entry points of the C frontend.

///|
pub struct FrontendOptions {
  include_paths : Array[String]
  defines : Array[String] // "NAME" or "NAME=VALUE"
  undefs : Array[String]
  gen : GenOptions
}

///|
pub fn FrontendOptions::new(
  include_paths~ : Array[String] = [],
  defines~ : Array[String] = [],
  undefs~ : Array[String] = [],
  gen~ : GenOptions = GenOptions::default(),
) -> FrontendOptions {
  { include_paths, defines, undefs, gen, }
}

///|
fn make_pp(o : FrontendOptions) -> PP {
  let pp = PP::new(o.include_paths)
  for d in o.defines {
    pp.define(d)
  }
  for u in o.undefs {
    pp.undef(u)
  }
  pp
}

///|
/// Preprocess only (-E).
pub fn preprocess_file(path : String, o : FrontendOptions) -> String {
  let pp = make_pp(o)
  render_tokens(pp.run(path))
}

///|
/// Parse a C file and return its typed globals and the parser (for linting).
pub fn parse_file(
  path : String,
  o : FrontendOptions,
) -> (Array[Obj], Array[String]) {
  let pp = make_pp(o)
  field_reorder.val = o.gen.field_reorder
  let toks = convert_tokens(pp.run(path))
  let p = Parser::new(toks)
  if o.gen.restricted_file {
    p.restricted = true
    p.restricted_from = "profile [restricted].files"
  }
  let globals = p.parse()
  // Short-lived process: not freeing the token list, preprocessor state
  // and parser (and, in gen_module, the AST and IRGen) saves the reference
  // counting runtime a full walk of them (~4% of kphp-kdb compile time).
  // Bounded to inputs up to 500k tokens so that huge amalgamations do not
  // raise peak memory; nothing here has a finaliser, so output is unchanged.
  keep_alive.val = toks.length() <= 500000
  if keep_alive.val {
    keep_parsers.push(p)
    keep_pps.push(pp)
    keep_tokens.push(toks)
  }
  for g in globals {
    if g.is_function &&
      !g.is_restricted &&
      o.gen.restricted_fns.contains(g.name) {
      g.is_restricted = true
      g.restricted_from = "profile [restricted].functions"
    }
  }
  (globals, p.toplevel_asm)
}

///|
/// Compile a C file to textual LLVM IR.
pub fn compile_to_ir(path : String, o : FrontendOptions) -> String {
  let (globals, asm) = parse_file(path, o)
  o.gen.module_name = path
  gen_module(globals, asm, o.gen)
}

///|
let keep_alive : Ref[Bool] = { val: false }

///|
let keep_parsers : Array[Parser] = []

///|
let keep_pps : Array[PP] = []

///|
let keep_tokens : Array[Array[Token]] = []
