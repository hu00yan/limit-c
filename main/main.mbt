// Copyright 2025 International Digital Economy Academy
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

///|
suberror ArgError {
  NoInputFiles(String)
  InValidOption(String)
}

///|
fn main_err() -> Unit raise {
  let usage =
    #|Usage: mbtcc [options] <input files>
    #|
    #|Options:
    #|  --print-tokens, -toks      Stop after lexing phase and print tokens.
    #|  --print-ast, -ast          Stop after parsing phase and print AST.
    #|  --Expand, -E               Run the preprocessor only.
  let other_options : Array[String] = Array::new()
  let output : Ref[String] = @ref.new("")
  let print_tokens : Ref[Bool] = @ref.new(false)
  let print_ast : Ref[Bool] = @ref.new(false)
  let expand_only : Ref[Bool] = @ref.new(false)
  let args = @env.args()[1:].to_array()
  let mut i = 0
  while i < args.length() {
    let a = args[i]
    match a {
      "--Expand" | "-E" => expand_only.val = true
      "--print-tokens" | "-toks" => print_tokens.val = true
      "--print-ast" | "-ast" => print_ast.val = true
      "--output" | "-o" => {
        i += 1
        output.val = args[i]
      }
      "--help" | "-h" => {
        println(usage)
        return
      }
      _ => other_options.push(a)
    }
    i += 1
  }
  let files : Array[String] = Array::new()
  let print_tokens = print_tokens.val
  // let print_ast = print_ast.val
  for opt in other_options {
    if opt.has_suffix(".c") {
      files.push(opt)
    } else {
      raise InValidOption("Invalid option `\{opt}`.")
    }
  }
  if files.length() == 0 {
    raise NoInputFiles("No input files specified.")
  }
  for source_file in files {
    let code = @fs.read_file_to_string(source_file)
    let lexer_ctx = @lexer.Context::new(code~, source_file~)
    let _ = lexer_ctx.tokenize()
    let lexer_ctx = @preprocess.preprocess(lexer_ctx)
    if expand_only.val {
      if print_tokens {
        lexer_ctx.tokens.each(t => println(t))
        continue
      }
      let expanded_code = @lexer.restore_code_from_tokens(lexer_ctx.tokens)
      println(expanded_code)
      continue
    }
    let ctx = @parser.Context::from_lexer(lexer_ctx)
    if print_tokens {
      ctx.tokens.each(t => println(t))
      continue
    }
    let prog = ctx.parse()
    if print_ast.val {
      println(prog)
      continue
    }
    let codegen_ctx = @codegen.codegen_from_parser(ctx)
    let llvm_mod = codegen_ctx.emit()
    // println(llvm_mod)
    if output.val != "" {
      @fs.write_string_to_file(output.val, llvm_mod.to_string())
    } else {
      println(llvm_mod)
    }
  }
}

///|
fn main {
  main_err() catch {
    NoInputFiles(msg) => {
      println(msg)
      panic()
    }
    InValidOption(msg) => {
      println(msg)
      panic()
    }
    err => {
      println("Compilation error: \{err}")
      panic()
    }
  }
}
