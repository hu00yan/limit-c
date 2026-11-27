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
  { include_paths, defines, undefs, gen }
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
pub fn parse_file(path : String, o : FrontendOptions) -> (Array[Obj], Array[String]) {
  let pp = make_pp(o)
  field_reorder.val = o.gen.field_reorder
  let toks = convert_tokens(pp.run(path))
  let p = Parser::new(toks)
  let globals = p.parse()
  (globals, p.toplevel_asm)
}

///|
/// Compile a C file to textual LLVM IR.
pub fn compile_to_ir(path : String, o : FrontendOptions) -> String {
  let (globals, asm) = parse_file(path, o)
  o.gen.module_name = path
  gen_module(globals, asm, o.gen)
}
