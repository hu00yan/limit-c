// C preprocessor: macro expansion with hidesets (Prosser's algorithm, as in
// chibicc), conditional inclusion, #include/#include_next, #pragma once/pack.
// Pending input is a reversed Array used as a stack.

///|
pub struct Macro {
  name : String
  is_objlike : Bool
  params : Array[String]
  va_name : String // "" if not variadic, "__VA_ARGS__" or GNU named
  body : Array[Token]
  builtin : Int32
}

///|
struct CondIncl {
  mut ctx : Int32 // 0 then, 1 elif, 2 else
  tok : Token
  mut included : Bool
}

///|
pub struct PP {
  macros : Map[String, Macro]
  stack : Array[Token]
  conds : Array[CondIncl]
  include_paths : Array[String]
  quote_paths : Array[String]
  once : Map[String, Bool]
  guards : Map[String, String]
  file_cache : Map[String, Array[Token]]
  found_at : Map[String, Int32]
  out : Array[Token]
  mut counter : Int32
  pack_stack : Array[Int32]
  mut pack : Int32
  mut deps : Array[String]
}

///|
pub fn PP::new(include_paths : Array[String]) -> PP {
  let pp = {
    macros: {},
    stack: [],
    conds: [],
    include_paths,
    quote_paths: [],
    once: {},
    guards: {},
    file_cache: {},
    found_at: {},
    out: [],
    counter: 0,
    pack_stack: [],
    pack: 0,
    deps: [],
  }
  pp.init_macros()
  pp
}

///|
fn PP::push_tokens(self : PP, toks : Array[Token]) -> Unit {
  let mut i = toks.length() - 1
  while i >= 0 {
    self.stack.push(toks[i])
    i -= 1
  }
}

///|
fn PP::pop(self : PP) -> Token {
  match self.stack.pop() {
    Some(t) => t
    None => abort("preprocessor stack underflow")
  }
}

///|
fn PP::peek(self : PP) -> Token {
  self.stack[self.stack.length() - 1]
}

///|
fn is_hash(t : Token) -> Bool {
  t.at_bol && t.kind == KPunct && t.text == "#" && !t.from_macro
}

///|
/// Read the remaining tokens of the current directive line.
fn PP::read_line(self : PP) -> Array[Token] {
  let r = []
  while self.stack.length() > 0 {
    let t = self.peek()
    if t.at_bol || t.kind == KEOF {
      break
    }
    r.push(self.pop())
  }
  r
}

///|
fn hs_contains(hs : Array[String], s : String) -> Bool {
  for x in hs {
    if x == s {
      return true
    }
  }
  false
}

///|
fn hs_union(a : Array[String], b : Array[String]) -> Array[String] {
  if b.length() == 0 {
    return a
  }
  if a.length() == 0 {
    return b
  }
  let r = a.copy()
  for x in b {
    if !hs_contains(r, x) {
      r.push(x)
    }
  }
  r
}

///|
fn hs_intersect(a : Array[String], b : Array[String]) -> Array[String] {
  let r = []
  for x in a {
    if hs_contains(b, x) {
      r.push(x)
    }
  }
  r
}

///|
fn PP::define_str(self : PP, name : String, value : String) -> Unit {
  let f = new_file("<built-in>", latin1_bytes(value))
  let toks = tokenize(f)
  let _ = toks.pop()
  for t in toks {
    t.at_bol = false
  }
  self.macros[name] = {
    name,
    is_objlike: true,
    params: [],
    va_name: "",
    body: toks,
    builtin: 0,
  }
}

///|
pub fn PP::define(self : PP, def : String) -> Unit {
  // "-DNAME=VAL" style, or a full "NAME(args) body" via a fake directive
  match def.find("=") {
    Some(i) => {
      let name = def.view(end_offset=i).to_string()
      let val = def.view(start_offset=i + 1).to_string()
      if name.contains("(") {
        self.define_from_text(name + " " + val)
      } else {
        self.define_str(name, val)
      }
    }
    None => self.define_str(def, "1")
  }
}

///|
fn PP::define_from_text(self : PP, text : String) -> Unit {
  let f = new_file("<cmdline>", latin1_bytes(text))
  let toks = tokenize(f)
  let _ = toks.pop()
  for t in toks {
    t.at_bol = false
  }
  self.read_macro_definition(toks)
}

///|
pub fn PP::undef(self : PP, name : String) -> Unit {
  self.macros.remove(name)
}

///|
fn PP::init_macros(self : PP) -> Unit {
  let defs = [
    ("_LP64", "1"),
    ("__LP64__", "1"),
    ("__ELF__", "1"),
    ("__linux", "1"),
    ("__linux__", "1"),
    ("linux", "1"),
    ("__gnu_linux__", "1"),
    ("__unix", "1"),
    ("__unix__", "1"),
    ("unix", "1"),
    ("__STDC__", "1"),
    ("__STDC_HOSTED__", "1"),
    ("__STDC_VERSION__", "201112L"),
    ("__STDC_UTF_16__", "1"),
    ("__STDC_UTF_32__", "1"),
    ("__STDC_NO_ATOMICS__", "1"),
    ("__STDC_NO_COMPLEX__", "1"),
    ("__STDC_NO_THREADS__", "1"),
    ("__STDC_NO_VLA__", "1"),
    ("__STDC_IEC_559__", "1"),
    ("__GNUC__", "4"),
    ("__GNUC_MINOR__", "2"),
    ("__GNUC_PATCHLEVEL__", "1"),
    ("__GNUC_GNU_INLINE__", "1"),
    ("__LIMITC__", "1"),
    // memory orders of the __atomic_* builtins (GCC predefines these)
    ("__ATOMIC_RELAXED", "0"),
    ("__ATOMIC_CONSUME", "1"),
    ("__ATOMIC_ACQUIRE", "2"),
    ("__ATOMIC_RELEASE", "3"),
    ("__ATOMIC_ACQ_REL", "4"),
    ("__ATOMIC_SEQ_CST", "5"),
    ("__CHAR_BIT__", "8"),
    ("__SIZEOF_DOUBLE__", "8"),
    ("__SIZEOF_FLOAT__", "4"),
    ("__SIZEOF_INT__", "4"),
    ("__SIZEOF_LONG_DOUBLE__", "16"),
    ("__SIZEOF_LONG_LONG__", "8"),
    ("__SIZEOF_LONG__", "8"),
    ("__SIZEOF_POINTER__", "8"),
    ("__SIZEOF_PTRDIFF_T__", "8"),
    ("__SIZEOF_SHORT__", "2"),
    ("__SIZEOF_SIZE_T__", "8"),
    ("__SIZEOF_WCHAR_T__", "4"),
    ("__SIZEOF_WINT_T__", "4"),
    ("__SIZEOF_INT128__", "16"),
    ("__SIZE_TYPE__", "unsigned long"),
    ("__PTRDIFF_TYPE__", "long"),
    ("__WINT_TYPE__", "unsigned int"),
    ("__INTMAX_TYPE__", "long"),
    ("__UINTMAX_TYPE__", "unsigned long"),
    ("__INTPTR_TYPE__", "long"),
    ("__UINTPTR_TYPE__", "unsigned long"),
    ("__CHAR16_TYPE__", "unsigned short"),
    ("__CHAR32_TYPE__", "unsigned int"),
    ("__SCHAR_MAX__", "127"),
    ("__SHRT_MAX__", "32767"),
    ("__INT_MAX__", "2147483647"),
    ("__LONG_MAX__", "9223372036854775807L"),
    ("__LONG_LONG_MAX__", "9223372036854775807LL"),
    ("__SIZE_MAX__", "18446744073709551615UL"),
    ("__PTRDIFF_MAX__", "9223372036854775807L"),
    ("__INTMAX_MAX__", "9223372036854775807L"),
    ("__UINTMAX_MAX__", "18446744073709551615UL"),
    ("__INTPTR_MAX__", "9223372036854775807L"),
    ("__UINTPTR_MAX__", "18446744073709551615UL"),
    ("__ORDER_LITTLE_ENDIAN__", "1234"),
    ("__ORDER_BIG_ENDIAN__", "4321"),
    ("__ORDER_PDP_ENDIAN__", "3412"),
    ("__BYTE_ORDER__", "__ORDER_LITTLE_ENDIAN__"),
    ("__FLOAT_WORD_ORDER__", "__ORDER_LITTLE_ENDIAN__"),
    ("__BIGGEST_ALIGNMENT__", "16"),
    ("__USER_LABEL_PREFIX__", ""),
    ("__REGISTER_PREFIX__", ""),
    ("__OPTIMIZE__", "1"),
    ("__NO_INLINE__", "1"),
    ("__alignof__", "_Alignof"),
    ("__const", "const"),
    ("__attribute", "__attribute__"),
    ("__alignof", "_Alignof"),
    ("__VERSION__", "\"4.2.1 Compatible limitc (MoonBit cfront)\""),
    ("__const__", "const"),
    ("__inline", "inline"),
    ("__inline__", "inline"),
    ("__signed", "signed"),
    ("__signed__", "signed"),
    ("__volatile", "volatile"),
    ("__volatile__", "volatile"),
    ("__restrict", "restrict"),
    ("__restrict__", "restrict"),
    ("__typeof", "typeof"),
    ("__typeof__", "typeof"),
    ("__asm", "asm"),
    ("__asm__", "asm"),
    ("__thread", "_Thread_local"),
    ("__FLT_MIN__", "1.17549435e-38F"),
    ("__FLT_MAX__", "3.40282347e+38F"),
    ("__FLT_EPSILON__", "1.19209290e-7F"),
    ("__DBL_MIN__", "2.2250738585072014e-308"),
    ("__DBL_MAX__", "1.7976931348623157e+308"),
    ("__DBL_EPSILON__", "2.2204460492503131e-16"),
    ("__FLT_MANT_DIG__", "24"),
    ("__DBL_MANT_DIG__", "53"),
    ("__FLT_DIG__", "6"),
    ("__DBL_DIG__", "15"),
    ("__FLT_EVAL_METHOD__", "0"),
    ("__FLT_RADIX__", "2"),
  ]
  let arch_defs = if is_a64() {
    [
      ("__aarch64__", "1"),
      ("__AARCH64EL__", "1"),
      ("__AARCH64_CMODEL_SMALL__", "1"),
      ("__ARM_64BIT_STATE", "1"),
      ("__ARM_ARCH", "8"),
      ("__ARM_ARCH_8A", "1"),
      ("__ARM_ARCH_ISA_A64", "1"),
      ("__ARM_ARCH_PROFILE", "65"),
      ("__ARM_PCS_AAPCS64", "1"),
      ("__ARM_FEATURE_CLZ", "1"),
      ("__ARM_FEATURE_IDIV", "1"),
      ("__ARM_FEATURE_UNALIGNED", "1"),
      ("__ARM_FP", "14"),
      ("__ARM_SIZEOF_MINIMAL_ENUM", "4"),
      ("__ARM_SIZEOF_WCHAR_T", "4"),
      ("__WCHAR_TYPE__", "unsigned int"),
      ("__WCHAR_MAX__", "0xffffffffU"),
      ("__WCHAR_MIN__", "0U"),
      ("__LDBL_MIN__", "3.36210314311209350626267781732175260e-4932L"),
      ("__LDBL_MAX__", "1.18973149535723176508575932662800702e+4932L"),
      ("__LDBL_EPSILON__", "1.92592994438723585305597794258492732e-34L"),
      ("__LDBL_MANT_DIG__", "113"),
      ("__LDBL_DIG__", "33"),
      ("__DECIMAL_DIG__", "36"),
    ]
  } else {
    [
      ("__x86_64", "1"),
      ("__x86_64__", "1"),
      ("__amd64", "1"),
      ("__amd64__", "1"),
      ("__SSE__", "1"),
      ("__SSE2__", "1"),
      ("__SSE_MATH__", "1"),
      ("__SSE2_MATH__", "1"),
      ("__MMX__", "1"),
      ("__k8", "1"),
      ("__k8__", "1"),
      ("__WCHAR_TYPE__", "int"),
      ("__WCHAR_MAX__", "2147483647"),
      ("__WCHAR_MIN__", "(-2147483647-1)"),
      ("__LDBL_MIN__", "3.36210314311209350626e-4932L"),
      ("__LDBL_MAX__", "1.18973149535723176502e+4932L"),
      ("__LDBL_EPSILON__", "1.08420217248550443401e-19L"),
      ("__LDBL_MANT_DIG__", "64"),
      ("__LDBL_DIG__", "18"),
      ("__DECIMAL_DIG__", "21"),
    ]
  }
  for d in arch_defs {
    self.define_str(d.0, d.1)
  }
  if plain_char_unsigned() {
    self.define_str("__CHAR_UNSIGNED__", "1")
  }
  for d in defs {
    self.define_str(d.0, d.1)
  }
  for
    b in [
      ("__FILE__", 1),
      ("__LINE__", 2),
      ("__COUNTER__", 3),
      ("__DATE__", 4),
      ("__TIME__", 5),
      ("__BASE_FILE__", 6),
      ("__TIMESTAMP__", 7),
    ] {
    self.macros[b.0] = {
      name: b.0,
      is_objlike: true,
      params: [],
      va_name: "",
      body: [],
      builtin: b.1,
    }
  }
}

///|
fn str_token(s : String, tmpl : Token) -> Token {
  let sb = StringBuilder()
  sb.write_char('"')
  for i in 0..<s.length() {
    let c = s.at(i).to_int()
    if c == '\\' || c == '"' {
      sb.write_char('\\')
    }
    sb.write_char(Int32::unsafe_to_char(c))
  }
  sb.write_char('"')
  let f = new_file(tmpl.file.name, latin1_bytes(sb.to_string()))
  let t = tokenize(f)[0]
  t.line = tmpl.line
  t
}

///|
fn num_token(v : Int32, tmpl : Token) -> Token {
  let t = tmpl.copy()
  t.kind = KPPNum
  t.text = v.to_string()
  t.str_data = []
  t.lit_ty = None
  t
}

///|
fn join_tokens(toks : ArrayView[Token]) -> String {
  let sb = StringBuilder()
  for i, t in toks {
    if i > 0 && t.has_space {
      sb.write_char(' ')
    }
    sb.write_string(t.text)
  }
  sb.to_string()
}

///|
fn stringize(hash : Token, arg : Array[Token]) -> Token {
  str_token(join_tokens(arg[:]), hash)
}

///|
fn paste(lhs : Token, rhs : Token) -> Token {
  let text = lhs.text + rhs.text
  let f = new_file(lhs.file.name, latin1_bytes(text))
  let toks = tokenize(f)
  if toks.length() != 2 {
    error_tok(lhs, "pasting forms '\{text}', an invalid token")
  }
  let t = toks[0]
  t.line = lhs.line
  t.has_space = lhs.has_space
  t
}

///|
fn PP::read_macro_definition(self : PP, line : Array[Token]) -> Unit {
  if line.length() == 0 || (line[0].kind != KIdent && line[0].kind != KKeyword) {
    if line.length() > 0 {
      error_tok(line[0], "macro name must be an identifier")
    }
    return
  }
  let name = line[0].text
  let mut i = 1
  if i < line.length() && line[i].text == "(" && !line[i].has_space {
    i += 1
    let params = []
    let mut va = ""
    while i < line.length() && line[i].text != ")" {
      let t = line[i]
      if t.text == "..." {
        va = "__VA_ARGS__"
      } else if t.text == "," {
        ()
      } else if i + 1 < line.length() && line[i + 1].text == "..." {
        va = t.text
        i += 1
      } else {
        params.push(t.text)
      }
      i += 1
    }
    i += 1
    let body = line[i:].to_array()
    if body.length() > 0 {
      body[0] = body[0].copy()
      body[0].has_space = false
    }
    self.macros[name] = {
      name,
      is_objlike: false,
      params,
      va_name: va,
      body,
      builtin: 0,
    }
  } else {
    let body = line[i:].to_array()
    if body.length() > 0 {
      body[0] = body[0].copy()
      body[0].has_space = false
    }
    self.macros[name] = {
      name,
      is_objlike: true,
      params: [],
      va_name: "",
      body,
      builtin: 0,
    }
  }
}

///|
/// Read macro arguments; the macro name has been consumed and "(" is next.
fn PP::read_args(
  self : PP,
  m : Macro,
  mtok : Token,
) -> (Array[Array[Token]], Token) {
  let _ = self.pop() // "("
  let args : Array[Array[Token]] = []
  let cur : Array[Token] = []
  let mut depth = 0
  let nparams = m.params.length()
  while true {
    if self.stack.length() == 0 {
      error_tok(mtok, "unterminated macro argument list")
    }
    let t = self.pop()
    if t.kind == KEOF {
      error_tok(mtok, "unterminated macro argument list")
    }
    if is_hash(t) {
      // directive inside macro args: process it (GNU allows #ifdef here)
      self.stack.push(t)
      self.directive_in_args()
      continue
    }
    if depth == 0 && t.text == ")" && t.kind == KPunct {
      args.push(cur.copy())
      return (args, t)
    }
    if depth == 0 &&
      t.text == "," &&
      t.kind == KPunct &&
      !(m.va_name != "" && args.length() >= nparams) {
      args.push(cur.copy())
      cur.clear()
      continue
    }
    if t.kind == KPunct && t.text == "(" {
      depth += 1
    } else if t.kind == KPunct && t.text == ")" {
      depth -= 1
    }
    cur.push(t)
  }
  abort("unreachable")
}

///|
fn PP::directive_in_args(self : PP) -> Unit {
  let hash = self.pop()
  self.directive(hash)
}

///|
/// Fully macro-expand a token list in isolation.
fn PP::expand_all(self : PP, toks : Array[Token]) -> Array[Token] {
  let sentinel = eof_token(
    if toks.length() > 0 {
      toks[0].file
    } else {
      new_file("<arg>", b"")
    },
    0,
  )
  sentinel.text = "<sentinel>"
  self.stack.push(sentinel)
  for i in 0..<toks.length() {
    let t = toks[toks.length() - 1 - i]
    self.stack.push(t)
  }
  let out = []
  while true {
    let t = self.pop()
    if physical_equal(t, sentinel) {
      break
    }
    if self.expand_macro(t) {
      continue
    }
    out.push(t)
  }
  out
}

///|
fn PP::subst(self : PP, m : Macro, args : Array[Array[Token]]) -> Array[Token] {
  let body = m.body
  let n = body.length()
  let out : Array[Token] = []
  fn arg_index(t : Token) -> Int32 {
    if t.kind != KIdent && t.kind != KKeyword {
      return -1
    }
    for i, p in m.params {
      if p == t.text {
        return i
      }
    }
    if m.va_name != "" && t.text == m.va_name {
      return m.params.length()
    }
    -1
  }

  fn get_arg(i : Int32) -> Array[Token] {
    if i < args.length() {
      args[i]
    } else {
      []
    }
  }

  let va_present = get_arg(m.params.length()).length() > 0
  // An argument is macro-expanded once, however often it is used (C11
  // 6.10.3.1): __COUNTER__ in an argument yields one value per invocation.
  let expanded : Map[Int32, Array[Token]] = {}
  let mut i = 0
  while i < n {
    let t = body[i]
    // #param
    if t.text == "#" && t.kind == KPunct && i + 1 < n {
      let ai = arg_index(body[i + 1])
      if ai >= 0 {
        let st = stringize(t, get_arg(ai))
        st.has_space = t.has_space
        out.push(st)
        i += 2
        continue
      }
    }
    // GNU: , ## __VA_ARGS__
    if t.text == "," &&
      i + 2 < n &&
      body[i + 1].text == "##" &&
      m.va_name != "" &&
      body[i + 2].text == m.va_name {
      if va_present {
        out.push(t)
        i += 2
      } else {
        i += 3
      }
      continue
    }
    // __VA_OPT__(...)
    if t.text == "__VA_OPT__" && i + 1 < n && body[i + 1].text == "(" {
      let mut j = i + 2
      let mut depth = 0
      let inner = []
      while j < n {
        if body[j].text == "(" {
          depth += 1
        }
        if body[j].text == ")" {
          if depth == 0 {
            break
          }
          depth -= 1
        }
        inner.push(body[j])
        j += 1
      }
      if va_present {
        let sub : Macro = { ..m, body: inner, }
        out.append(self.subst(sub, args))
      }
      i = j + 1
      continue
    }
    // x ## y
    if t.text == "##" && t.kind == KPunct {
      if out.length() == 0 || i + 1 >= n {
        i += 1
        continue
      }
      let rhs_t = body[i + 1]
      let ai = arg_index(rhs_t)
      if ai >= 0 {
        let arg = get_arg(ai)
        if arg.length() > 0 {
          let lhs = out.pop().unwrap()
          out.push(paste(lhs, arg[0]))
          for k in 1..<arg.length() {
            out.push(arg[k])
          }
        }
        i += 2
        continue
      }
      let lhs = out.pop().unwrap()
      out.push(paste(lhs, rhs_t))
      i += 2
      continue
    }
    let ai = arg_index(t)
    if ai >= 0 {
      let arg = get_arg(ai)
      if i + 1 < n && body[i + 1].text == "##" {
        // operand of ##: unexpanded
        if arg.length() == 0 {
          // placemarker: if rhs is an arg, emit it raw
          if i + 2 < n {
            let ri = arg_index(body[i + 2])
            if ri >= 0 {
              out.append(get_arg(ri))
              i += 3
              continue
            }
          }
          i += 2
          continue
        }
        let first = arg[0].copy()
        first.has_space = t.has_space
        out.push(first)
        for k in 1..<arg.length() {
          out.push(arg[k])
        }
        i += 1
        continue
      }
      let ex = match expanded.get(ai) {
        Some(ex) => ex
        None => {
          let ex = self.expand_all(arg)
          expanded[ai] = ex
          ex
        }
      }
      for k, e in ex {
        if k == 0 {
          let c = e.copy()
          c.has_space = t.has_space
          out.push(c)
        } else {
          out.push(e)
        }
      }
      i += 1
      continue
    }
    out.push(t)
    i += 1
  }
  out
}

///|
fn PP::expand_macro(self : PP, tok : Token) -> Bool {
  if tok.kind != KIdent && tok.kind != KKeyword {
    return false
  }
  if tok.hideset.length() > 0 && hs_contains(tok.hideset, tok.text) {
    return false
  }
  let m = match self.macros.get(tok.text) {
    Some(m) => m
    None => return false
  }
  if m.builtin != 0 {
    let t = match m.builtin {
      1 => str_token(tok.file.display, tok)
      2 => num_token(tok.line + tok.line_delta, tok)
      3 => {
        let v = self.counter
        self.counter += 1
        num_token(v, tok)
      }
      4 => str_token("Nov 26 2026", tok)
      5 => str_token("00:00:00", tok)
      6 => str_token(file_list[0].display, tok)
      _ => str_token("Thu Nov 26 00:00:00 2026", tok)
    }
    t.has_space = tok.has_space
    t.at_bol = false
    t.from_macro = true
    let origin = tok.origin
    t.origin = match origin {
      Some(_) => origin
      None => None
    }
    self.stack.push(t)
    return true
  }
  if m.is_objlike {
    let hs = hs_union(tok.hideset, [m.name])
    let body = self.subst(m, [])
    let out = []
    for i, b in body {
      let c = b.copy()
      c.hideset = hs_union(c.hideset, hs)
      c.origin = Some(tok)
      c.from_macro = true
      c.at_bol = false
      c.line = tok.line
      c.line_delta = tok.line_delta
      if i == 0 {
        c.has_space = tok.has_space
      }
      out.push(c)
    }
    self.push_tokens(out)
    return true
  }
  // function-like: needs "("
  if self.stack.length() == 0 {
    return false
  }
  let nx = self.peek()
  if nx.kind != KPunct || nx.text != "(" {
    return false
  }
  let (args, rparen) = self.read_args(m, tok)
  let hs = hs_union(hs_intersect(tok.hideset, rparen.hideset), [m.name])
  let body = self.subst(m, args)
  let out = []
  for i, b in body {
    let c = b.copy()
    c.hideset = hs_union(c.hideset, hs)
    c.origin = Some(tok)
    c.from_macro = true
    c.at_bol = false
    c.line = tok.line
    c.line_delta = tok.line_delta
    if i == 0 {
      c.has_space = tok.has_space
    }
    out.push(c)
  }
  self.push_tokens(out)
  true
}

///|
fn dirname(path : String) -> String {
  match path.rev_find("/") {
    Some(i) => if i == 0 { "/" } else { path.view(end_offset=i).to_string() }
    None => "."
  }
}

///|
fn file_exists(p : String) -> Bool {
  @fs.path_exists(p) && (@fs.is_file(p) catch { _ => false })
}

///|
fn PP::search_include(
  self : PP,
  name : String,
  cur : SrcFile,
  quoted : Bool,
  next : Bool,
) -> (String, Int32)? {
  if name.has_prefix("/") {
    return if file_exists(name) { Some((name, -1)) } else { None }
  }
  let mut start = 0
  if next {
    start = match self.found_at.get(cur.name) {
      Some(i) => i + 1
      None => 0
    }
  } else if quoted {
    let p = dirname(cur.name) + "/" + name
    if file_exists(p) {
      return Some((p, -1))
    }
    for q in self.quote_paths {
      let p = q + "/" + name
      if file_exists(p) {
        return Some((p, -1))
      }
    }
  }
  for i in start..<self.include_paths.length() {
    let p = self.include_paths[i] + "/" + name
    if file_exists(p) {
      return Some((p, i))
    }
  }
  None
}

///|
fn detect_guard(toks : Array[Token]) -> String {
  // #ifndef X / #define X ... #endif <EOF>
  if toks.length() < 5 {
    return ""
  }
  if !is_hash(toks[0]) || toks[1].text != "ifndef" || toks[2].kind != KIdent {
    return ""
  }
  let name = toks[2].text
  let mut depth = 0
  let mut i = 0
  let n = toks.length()
  while i < n {
    let t = toks[i]
    if is_hash(t) && i + 1 < n {
      let d = toks[i + 1].text
      if d == "if" || d == "ifdef" || d == "ifndef" {
        depth += 1
      } else if d == "endif" {
        depth -= 1
        if depth == 0 {
          // the rest must be EOF only
          let mut j = i + 2
          while j < n && !toks[j].at_bol {
            j += 1
          }
          return if j < n && toks[j].kind == KEOF { name } else { "" }
        }
      }
    }
    i += 1
  }
  ""
}

///|
pub fn PP::load_file(self : PP, path : String) -> Array[Token]? {
  match self.file_cache.get(path) {
    Some(t) => Some(t)
    None => {
      let data = @fs.read_file_to_bytes(path) catch { _ => return None }
      let f = new_file(path, data)
      let toks = tokenize(f)
      self.file_cache[path] = toks
      let g = detect_guard(toks)
      if g != "" {
        self.guards[path] = g
      }
      Some(toks)
    }
  }
}

///|
fn PP::include_file(self : PP, path : String, idx : Int32, tok : Token) -> Unit {
  if self.once.contains(path) {
    return
  }
  match self.guards.get(path) {
    Some(g) => if self.macros.contains(g) { return }
    None => ()
  }
  match self.load_file(path) {
    Some(toks) => {
      self.found_at[path] = idx
      self.deps.push(path)
      // push all but EOF
      let mut i = toks.length() - 2
      while i >= 0 {
        self.stack.push(toks[i])
        i -= 1
      }
    }
    None => error_tok(tok, "cannot open \{path}")
  }
}

///|
fn PP::skip_cond(self : PP) -> Unit {
  // skip until #elif/#else/#endif at depth 0 (left on the stack)
  let mut depth = 0
  while self.stack.length() > 0 {
    let t = self.peek()
    if t.kind == KEOF {
      return
    }
    if is_hash(t) && self.stack.length() >= 2 {
      let d = self.stack[self.stack.length() - 2]
      if d.text == "if" || d.text == "ifdef" || d.text == "ifndef" {
        depth += 1
      } else if d.text == "endif" {
        if depth == 0 {
          return
        }
        depth -= 1
      } else if (d.text == "elif" || d.text == "else") && depth == 0 {
        return
      }
    }
    let _ = self.pop()
  }
}

///|
fn pp_num_value(t : Token) -> (Int64, Bool) {
  // (value, unsigned)
  if t.kind == KNum {
    return (t.ival, false)
  }
  let s = t.text
  let n = s.length()
  let mut i = 0
  let mut base = 10
  if n > 1 && ch(s, 0) == '0' && (ch(s, 1) == 'x' || ch(s, 1) == 'X') {
    base = 16
    i = 2
  } else if n > 1 && ch(s, 0) == '0' && (ch(s, 1) == 'b' || ch(s, 1) == 'B') {
    base = 2
    i = 2
  } else if n > 1 && ch(s, 0) == '0' {
    base = 8
    i = 1
  }
  let mut v = 0UL
  while i < n {
    let c = ch(s, i)
    let d = if is_digit(c) {
      c - '0'
    } else if c >= 'a' && c <= 'f' {
      c - 'a' + 10
    } else if c >= 'A' && c <= 'F' {
      c - 'A' + 10
    } else {
      99
    }
    if d >= base {
      break
    }
    v = v * base.to_uint64() + d.to_uint64()
    i += 1
  }
  let suffix = s.view(start_offset=i).to_string().to_lower()
  (v.reinterpret_as_int64(), suffix.contains("u"))
}

///|
struct PPExpr {
  toks : Array[Token]
  mut pos : Int32
}

///|
fn PPExpr::peek(self : PPExpr) -> String {
  if self.pos < self.toks.length() {
    self.toks[self.pos].text
  } else {
    ""
  }
}

///|
fn PPExpr::primary(self : PPExpr) -> (Int64, Bool) {
  if self.pos >= self.toks.length() {
    return (0L, false)
  }
  let t = self.toks[self.pos]
  self.pos += 1
  if t.kind == KPunct {
    match t.text {
      "(" => {
        let v = self.cond()
        if self.peek() == ")" {
          self.pos += 1
        }
        return v
      }
      "-" => {
        let (v, u) = self.primary()
        return (-v, u)
      }
      "+" => return self.primary()
      "!" => {
        let (v, _) = self.primary()
        return (if v == 0L { 1L } else { 0L }, false)
      }
      "~" => {
        let (v, u) = self.primary()
        return (v.lnot(), u)
      }
      _ => {
        error_tok(t, "invalid token in #if")
        return (0L, false)
      }
    }
  }
  if t.kind == KPPNum || t.kind == KNum {
    return pp_num_value(t)
  }
  (0L, false) // identifiers evaluate to 0
}

///|
fn binprec(op : String) -> Int32 {
  match op {
    "*" | "/" | "%" => 10
    "+" | "-" => 9
    "<<" | ">>" => 8
    "<" | ">" | "<=" | ">=" => 7
    "==" | "!=" => 6
    "&" => 5
    "^" => 4
    "|" => 3
    "&&" => 2
    "||" => 1
    _ => -1
  }
}

///|
fn PPExpr::binary(self : PPExpr, minp : Int32) -> (Int64, Bool) {
  let (l0, lu0) = self.primary()
  let mut l = l0
  let mut lu = lu0
  while true {
    let op = self.peek()
    let p = binprec(op)
    if p < minp || p < 0 {
      break
    }
    self.pos += 1
    let (r, ru) = self.binary(p + 1)
    let u = lu || ru
    let ul = l.reinterpret_as_uint64()
    let ur = r.reinterpret_as_uint64()
    l = match op {
      "*" => l * r
      "/" =>
        if r == 0L {
          0L
        } else if u {
          (ul / ur).reinterpret_as_int64()
        } else {
          l / r
        }
      "%" =>
        if r == 0L {
          0L
        } else if u {
          (ul % ur).reinterpret_as_int64()
        } else {
          l % r
        }
      "+" => l + r
      "-" => l - r
      "<<" => l << r.to_int()
      ">>" =>
        if lu {
          (ul >> r.to_int()).reinterpret_as_int64()
        } else {
          l >> r.to_int()
        }
      "<" => if (if u { ul < ur } else { l < r }) { 1L } else { 0L }
      ">" => if (if u { ul > ur } else { l > r }) { 1L } else { 0L }
      "<=" => if (if u { ul <= ur } else { l <= r }) { 1L } else { 0L }
      ">=" => if (if u { ul >= ur } else { l >= r }) { 1L } else { 0L }
      "==" => if l == r { 1L } else { 0L }
      "!=" => if l != r { 1L } else { 0L }
      "&" => l & r
      "^" => l ^ r
      "|" => l | r
      "&&" => if l != 0L && r != 0L { 1L } else { 0L }
      _ => if l != 0L || r != 0L { 1L } else { 0L }
    }
    lu = match op {
      "<" | ">" | "<=" | ">=" | "==" | "!=" | "&&" | "||" => false
      _ => u
    }
  }
  (l, lu)
}

///|
fn PPExpr::cond(self : PPExpr) -> (Int64, Bool) {
  let (c, cu) = self.binary(1)
  if self.peek() == "?" {
    self.pos += 1
    let a = self.cond()
    if self.peek() == ":" {
      self.pos += 1
    }
    let b = self.cond()
    return if c != 0L { a } else { b }
  }
  (c, cu)
}

///|
fn PP::eval_if(self : PP, line : Array[Token], hash : Token) -> Bool {
  // handle defined / __has_include before macro expansion
  let pre = []
  let mut i = 0
  let n = line.length()
  while i < n {
    let t = line[i]
    if t.kind == KIdent && t.text == "defined" {
      let mut name = ""
      if i + 1 < n && line[i + 1].text == "(" {
        if i + 2 < n {
          name = line[i + 2].text
        }
        i += 4
      } else {
        if i + 1 < n {
          name = line[i + 1].text
        }
        i += 2
      }
      pre.push(num_token(if self.macros.contains(name) { 1 } else { 0 }, t))
      continue
    }
    if t.kind == KIdent &&
      (t.text == "__has_include" || t.text == "__has_include_next") {
      // __has_include(<a/b.h>) or ("x.h")
      let mut j = i + 2
      let mut fname = ""
      let mut quoted = false
      if j < n && line[j].kind == KStr {
        fname = line[j].text
          .view(start_offset=1, end_offset=line[j].text.length() - 1)
          .to_string()
        quoted = true
        j += 1
      } else if j < n && line[j].text == "<" {
        j += 1
        let sb = StringBuilder()
        while j < n && line[j].text != ">" {
          if line[j].has_space {
            sb.write_char(' ')
          }
          sb.write_string(line[j].text)
          j += 1
        }
        fname = sb.to_string()
        j += 1
      }
      let found = self.search_include(
        fname,
        t.file,
        quoted,
        t.text == "__has_include_next",
      )
      pre.push(num_token(if found is Some(_) { 1 } else { 0 }, t))
      i = j + 1
      continue
    }
    if t.kind == KIdent &&
      (
        t.text == "__has_attribute" ||
        t.text == "__has_builtin" ||
        t.text == "__has_feature" ||
        t.text == "__has_extension" ||
        t.text == "__has_c_attribute" ||
        t.text == "__has_cpp_attribute" ||
        t.text == "__has_warning"
      ) {
      // skip balanced parens
      let mut j = i + 1
      let mut depth = 0
      let mut arg = ""
      while j < n {
        if line[j].text == "(" {
          depth += 1
        } else if line[j].text == ")" {
          depth -= 1
          if depth == 0 {
            break
          }
        } else if depth == 1 && arg == "" {
          arg = line[j].text
        }
        j += 1
      }
      let yes = t.text == "__has_builtin" && builtin_supported(arg)
      pre.push(num_token(if yes { 1 } else { 0 }, t))
      i = j + 1
      continue
    }
    pre.push(t)
    i += 1
  }
  let ex = self.expand_all(pre)
  // second pass for `defined` produced by expansion
  let fin = []
  let mut k = 0
  while k < ex.length() {
    let t = ex[k]
    if t.kind == KIdent && t.text == "defined" {
      let mut name = ""
      if k + 1 < ex.length() && ex[k + 1].text == "(" {
        if k + 2 < ex.length() {
          name = ex[k + 2].text
        }
        k += 4
      } else {
        if k + 1 < ex.length() {
          name = ex[k + 1].text
        }
        k += 2
      }
      fin.push(num_token(if self.macros.contains(name) { 1 } else { 0 }, t))
      continue
    }
    fin.push(t)
    k += 1
  }
  if fin.length() == 0 {
    error_tok(hash, "no expression in #if")
  }
  let e = { toks: fin, pos: 0, }
  let (v, _) = e.cond()
  v != 0L
}

///|
pub fn builtin_supported(name : String) -> Bool {
  match name {
    "__builtin_expect"
    | "__builtin_bswap16"
    | "__builtin_bswap32"
    | "__builtin_bswap64"
    | "__builtin_clz"
    | "__builtin_ctz"
    | "__builtin_popcount"
    | "__builtin_clzl"
    | "__builtin_ctzl"
    | "__builtin_popcountl"
    | "__builtin_clzll"
    | "__builtin_ctzll"
    | "__builtin_popcountll"
    | "__builtin_offsetof"
    | "__builtin_va_start"
    | "__builtin_va_end"
    | "__builtin_va_arg"
    | "__builtin_va_copy"
    | "__builtin_unreachable"
    | "__builtin_trap"
    | "__builtin_constant_p"
    | "__builtin_types_compatible_p"
    | "__builtin_alloca"
    | "__builtin_add_overflow"
    | "__builtin_sub_overflow"
    | "__builtin_mul_overflow" => true
    _ => false
  }
}

///|
fn PP::directive(self : PP, hash : Token) -> Unit {
  if self.stack.length() == 0 {
    return
  }
  let t = self.peek()
  if t.at_bol || t.kind == KEOF {
    return // null directive
  }
  let d = self.pop()
  match d.text {
    "include" | "include_next" | "import" => {
      let line = self.read_line()
      let mut fname = ""
      let mut quoted = false
      if line.length() > 0 && line[0].kind == KStr {
        fname = line[0].text
          .view(start_offset=1, end_offset=line[0].text.length() - 1)
          .to_string()
        quoted = true
      } else if line.length() > 0 && line[0].text == "<" {
        let mut j = 1
        let sb = StringBuilder()
        while j < line.length() && line[j].text != ">" {
          if line[j].has_space {
            sb.write_char(' ')
          }
          sb.write_string(line[j].text)
          j += 1
        }
        fname = sb.to_string()
      } else {
        let ex = self.expand_all(line)
        if ex.length() > 0 && ex[0].kind == KStr {
          fname = ex[0].text
            .view(start_offset=1, end_offset=ex[0].text.length() - 1)
            .to_string()
          quoted = true
        } else if ex.length() > 0 && ex[0].text == "<" {
          let mut j = 1
          let sb = StringBuilder()
          while j < ex.length() && ex[j].text != ">" {
            sb.write_string(ex[j].text)
            j += 1
          }
          fname = sb.to_string()
        } else {
          error_tok(d, "expected filename")
        }
      }
      match
        self.search_include(fname, d.file, quoted, d.text == "include_next") {
        Some((p, idx)) => self.include_file(p, idx, d)
        None => error_tok(d, "\{fname}: file not found")
      }
    }
    "define" => self.read_macro_definition(self.read_line())
    "undef" => {
      let line = self.read_line()
      if line.length() > 0 {
        self.macros.remove(line[0].text)
      }
    }
    "if" => {
      let line = self.read_line()
      let v = self.eval_if(line, d)
      self.conds.push({ ctx: 0, tok: d, included: v, })
      if !v {
        self.skip_cond()
      }
    }
    "ifdef" | "ifndef" => {
      let line = self.read_line()
      let def = line.length() > 0 && self.macros.contains(line[0].text)
      let v = if d.text == "ifdef" { def } else { !def }
      self.conds.push({ ctx: 0, tok: d, included: v, })
      if !v {
        self.skip_cond()
      }
    }
    "elif" => {
      let line = self.read_line()
      if self.conds.length() == 0 {
        error_tok(d, "stray #elif")
      }
      let c = self.conds[self.conds.length() - 1]
      c.ctx = 1
      if !c.included && self.eval_if(line, d) {
        c.included = true
      } else {
        self.skip_cond()
      }
    }
    "else" => {
      let _ = self.read_line()
      if self.conds.length() == 0 {
        error_tok(d, "stray #else")
      }
      let c = self.conds[self.conds.length() - 1]
      c.ctx = 2
      if c.included {
        self.skip_cond()
      } else {
        c.included = true
      }
    }
    "endif" => {
      let _ = self.read_line()
      if self.conds.length() == 0 {
        error_tok(d, "stray #endif")
      }
      let _ = self.conds.pop()
    }
    "line" => {
      let line = self.expand_all(self.read_line())
      if line.length() > 0 {
        let (v, _) = pp_num_value(line[0])
        // adjust subsequent tokens of this file
        let next_line = v.to_int()
        let delta = next_line - (d.line + 1)
        self.apply_line_delta(
          d.file,
          delta,
          if line.length() > 1 && line[1].kind == KStr {
            line[1].text
            .view(start_offset=1, end_offset=line[1].text.length() - 1)
            .to_string()
          } else {
            ""
          },
        )
      }
    }
    "pragma" => {
      let line = self.read_line()
      if line.length() > 0 && line[0].text == "once" {
        self.once[d.file.name] = true
      } else if line.length() > 0 && line[0].text == "pack" {
        self.handle_pack(line, d)
      } else if line.length() > 1 &&
        line[0].text == "limitc" &&
        (line[1].text == "restricted" || line[1].text == "unrestricted") {
        // #pragma limitc restricted | unrestricted  (region of restricted C)
        let t = d.copy()
        t.kind = KIdent
        t.text = "__lc_pragma_restrict"
        t.ival = if line[1].text == "restricted" { 1L } else { 0L }
        t.at_bol = false
        self.out.push(t)
      }
    }
    "error" => {
      let line = self.read_line()
      error_tok(d, "#error " + join_tokens(line[:]))
    }
    "warning" => {
      let line = self.read_line()
      warn_tok(d, "#warning " + join_tokens(line[:]))
    }
    _ =>
      if d.kind == KPPNum {
        // GNU linemarker: # 123 "file"
        let _ = self.read_line()
      } else {
        let _ = self.read_line()
      }
  }
}

///|
fn PP::apply_line_delta(
  self : PP,
  file : SrcFile,
  delta : Int32,
  fname : String,
) -> Unit {
  let mut i = self.stack.length() - 1
  while i >= 0 {
    let t = self.stack[i]
    if t.file.idx == file.idx {
      let c = t.copy()
      c.line_delta = delta
      if fname != "" {
        c.filename_override = fname
      }
      self.stack[i] = c
    } else {
      break
    }
    i -= 1
  }
}

///|
fn PP::handle_pack(self : PP, line : Array[Token], d : Token) -> Unit {
  // pack(), pack(n), pack(push), pack(push, n), pack(pop)
  let args = []
  for t in line[1:] {
    if t.text != "(" && t.text != ")" && t.text != "," {
      args.push(t)
    }
  }
  if args.length() == 0 {
    self.pack = 0
  } else if args[0].text == "push" {
    self.pack_stack.push(self.pack)
    if args.length() > 1 {
      self.pack = pp_num_value(args[1]).0.to_int()
    }
  } else if args[0].text == "pop" {
    self.pack = match self.pack_stack.pop() {
      Some(p) => p
      None => 0
    }
  } else {
    self.pack = pp_num_value(args[0]).0.to_int()
  }
  let t = d.copy()
  t.kind = KIdent
  t.text = "__lc_pragma_pack"
  t.ival = self.pack.to_int64()
  t.at_bol = false
  self.out.push(t)
}

///|
pub fn PP::run(self : PP, main_path : String) -> Array[Token] {
  let toks = match self.load_file(main_path) {
    Some(t) => t
    None => {
      die("cannot open \{main_path}")
      []
    }
  }
  self.found_at[main_path] = -1
  self.push_tokens(toks)
  while self.stack.length() > 0 {
    let t = self.pop()
    if t.kind == KEOF {
      self.out.push(t)
      break
    }
    if self.expand_macro(t) {
      continue
    }
    if is_hash(t) {
      self.directive(t)
      continue
    }
    self.out.push(t)
  }
  if self.conds.length() > 0 {
    error_tok(
      self.conds[self.conds.length() - 1].tok,
      "unterminated conditional directive",
    )
  }
  self.out
}

///|
/// Render preprocessed tokens as text (for -E).
pub fn render_tokens(toks : Array[Token]) -> String {
  let sb = StringBuilder()
  let mut line = 0
  let mut file = -1
  for t in toks {
    if t.kind == KEOF {
      break
    }
    if t.file.idx != file || t.line != line {
      if t.file.idx != file || t.line < line || t.line - line > 8 {
        sb.write_string("\n# \{t.line} \"\{t.file.display}\"\n")
      } else {
        for _ in line..<t.line {
          sb.write_char('\n')
        }
      }
      file = t.file.idx
      line = t.line
    } else if t.has_space {
      sb.write_char(' ')
    }
    sb.write_string(t.text)
    sb.write_char(' ')
  }
  sb.write_char('\n')
  sb.to_string()
}
