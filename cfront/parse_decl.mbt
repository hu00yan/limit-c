// Parser: declarations and types (chibicc parse.c port + GNU C).

///|
struct VarScope {
  mut obj : Obj?
  mut type_def : CType?
  mut enum_ty : CType?
  mut enum_val : Int64
}

///|
struct Scope {
  vars : Map[String, VarScope]
  tags : Map[String, CType]
}

///|
pub struct VarAttr {
  mut is_typedef : Bool
  mut is_static : Bool
  mut is_extern : Bool
  mut is_inline : Bool
  mut is_tls : Bool
  mut align : Int32
  mut packed : Bool
  mut weak : Bool
  mut alias_of : String
  mut section : String
  mut constructor : Bool
  mut destructor : Bool
  mut used : Bool
  mut noreturn : Bool
  fn_attrs : Array[String] // LLVM function attributes (noinline, alwaysinline, cold, hot)
  mut mode : Int32
  mut vector_size : Int32
}

///|
fn new_attr() -> VarAttr {
  {
    is_typedef: false,
    is_static: false,
    is_extern: false,
    is_inline: false,
    is_tls: false,
    align: 0,
    packed: false,
    weak: false,
    alias_of: "",
    section: "",
    constructor: false,
    destructor: false,
    used: false,
    noreturn: false,
    fn_attrs: [],
    mode: 0,
    vector_size: 0,
  }
}

///|
struct Initializer {
  ty : CType
  tok : Token
  mut is_flexible : Bool
  mut expr : Node?
  mut children : Array[Initializer]
  mut mem : Member?
  mut flex_len : Int32
}

///|
pub struct Parser {
  toks : Array[Token]
  mut pos : Int32
  scopes : Array[Scope]
  globals : Array[Obj]
  mut locals : Array[Obj]
  mut current_fn : Obj?
  mut gotos : Array[Node]
  mut labels : Array[Node]
  mut brk_label : String
  mut cont_label : String
  mut current_switch : Node?
  mut pack : Int32
  mut restricted : Bool
  mut restricted_from : String
  mut unique : Int32
  mut builtin_alloca : Obj?
  mut fn_name_obj : Obj?
  toplevel_asm : Array[String]
}

///|
pub fn Parser::new(toks : Array[Token]) -> Parser {
  {
    toks,
    pos: 0,
    scopes: [{ vars: {}, tags: {}, }],
    globals: [],
    locals: [],
    current_fn: None,
    gotos: [],
    labels: [],
    brk_label: "",
    cont_label: "",
    current_switch: None,
    restricted: false,
    restricted_from: "",
    pack: 0,
    unique: 0,
    builtin_alloca: None,
    fn_name_obj: None,
    toplevel_asm: [],
  }
}

///|
fn Parser::tok(self : Parser) -> Token {
  self.toks[self.pos]
}

///|
fn Parser::peek(self : Parser, k : Int32) -> Token {
  let i = self.pos + k
  if i < self.toks.length() {
    self.toks[i]
  } else {
    self.toks[self.toks.length() - 1]
  }
}

///|
fn Parser::next(self : Parser) -> Token {
  let t = self.toks[self.pos]
  if self.pos < self.toks.length() - 1 {
    self.pos += 1
  }
  t
}

///|
fn Parser::eq(self : Parser, s : String) -> Bool {
  let t = self.toks[self.pos]
  t.text == s && (t.kind == KPunct || t.kind == KKeyword || t.kind == KIdent)
}

///|
fn Parser::consume(self : Parser, s : String) -> Bool {
  if self.eq(s) {
    self.pos += 1
    true
  } else {
    false
  }
}

///|
fn Parser::skip(self : Parser, s : String) -> Unit {
  if !self.consume(s) {
    error_tok(self.tok(), "expected '\{s}'")
  }
}

///|
fn Parser::new_unique_name(self : Parser) -> String {
  self.unique += 1
  "__lc.anon.\{self.unique}"
}

///|
fn Parser::enter_scope(self : Parser) -> Unit {
  self.scopes.push({ vars: {}, tags: {}, })
}

///|
fn Parser::leave_scope(self : Parser) -> Unit {
  let _ = self.scopes.pop()
}

///|
fn Parser::find_var(self : Parser, name : String) -> VarScope? {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    match self.scopes[i].vars.get(name) {
      Some(v) => return Some(v)
      None => ()
    }
    i -= 1
  }
  None
}

///|
fn Parser::find_tag(self : Parser, name : String) -> CType? {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    match self.scopes[i].tags.get(name) {
      Some(v) => return Some(v)
      None => ()
    }
    i -= 1
  }
  None
}

///|
fn Parser::push_scope(self : Parser, name : String) -> VarScope {
  let sc = { obj: None, type_def: None, enum_ty: None, enum_val: 0L, }
  self.scopes[self.scopes.length() - 1].vars[name] = sc
  sc
}

///|
fn Parser::push_tag(self : Parser, name : String, ty : CType) -> Unit {
  self.scopes[self.scopes.length() - 1].tags[name] = ty
}

///|
fn Parser::new_lvar(
  self : Parser,
  name : String,
  ty : CType,
  tok : Token,
) -> Obj {
  let v = new_obj(name, ty, tok)
  v.is_local = true
  self.unique += 1
  v.llname = (if name == "" { "tmp" } else { name }) + ".\{self.unique}"
  if name != "" {
    self.push_scope(name).obj = Some(v)
  }
  self.locals.push(v)
  v
}

///|
fn Parser::new_anon_gvar(self : Parser, ty : CType, tok : Token) -> Obj {
  let name = self.new_unique_name()
  let v = new_obj(name, ty, tok)
  v.is_static = true
  v.is_definition = true
  self.globals.push(v)
  v
}

///|
fn Parser::new_string_literal(self : Parser, tok : Token) -> Obj {
  let ty = tok.lit_ty.unwrap()
  let v = self.new_anon_gvar(ty, tok)
  let esz = ty.elem().size
  let n = ty.array_len
  let buf = FixedArray::make(ty.size, b'\x00')
  for i in 0..<(n - 1) {
    let x = tok.str_data[i]
    for k in 0..<esz {
      buf[i * esz + k] = ((x >> (8 * k)) & 0xFF).to_byte()
    }
  }
  v.init_data = Bytes::from_fixedarray(buf)
  v.has_init = true
  v.is_const_data = true
  v
}

///|
fn Parser::is_typename(self : Parser, t : Token) -> Bool {
  if t.kind == KKeyword {
    match t.text {
      "void"
      | "_Bool"
      | "char"
      | "short"
      | "int"
      | "long"
      | "struct"
      | "union"
      | "typedef"
      | "enum"
      | "static"
      | "extern"
      | "_Alignas"
      | "signed"
      | "unsigned"
      | "const"
      | "volatile"
      | "auto"
      | "register"
      | "restrict"
      | "_Noreturn"
      | "float"
      | "double"
      | "typeof"
      | "inline"
      | "_Thread_local"
      | "_Atomic"
      | "__int128"
      | "__attribute__"
      | "__extension__"
      | "_Complex"
      | "__label__" => return true
      _ => return false
    }
  }
  if t.kind == KIdent {
    match self.find_var(t.text) {
      Some(sc) => return sc.type_def is Some(_)
      None => return false
    }
  }
  false
}

///|
fn str_contents(t : Token) -> String {
  let sb = StringBuilder()
  for i in 0..<t.str_data.length() {
    sb.write_char(Int32::unsafe_to_char(t.str_data[i]))
  }
  sb.to_string()
}

///|
fn trim_underscores(s : String) -> String {
  if s.length() > 4 && s.has_prefix("__") && s.has_suffix("__") {
    s.view(start_offset=2, end_offset=s.length() - 2).to_string()
  } else {
    s
  }
}

///|
fn Parser::sub(parent : Parser, toks : Array[Token]) -> Parser {
  let t2 = toks.copy()
  t2.push(parent.toks[parent.toks.length() - 1])
  { ..parent, toks: t2, pos: 0, }
}

///|
/// Parse GNU __attribute__((...)) lists; record the ones that matter.
fn Parser::attributes(self : Parser, attr : VarAttr?, ty : CType?) -> Unit {
  while self.eq("__attribute__") {
    let _ = self.next()
    self.skip("(")
    self.skip("(")
    while !self.eq(")") {
      if self.consume(",") {
        continue
      }
      let nt = self.next()
      let name = trim_underscores(nt.text)
      let args : Array[Token] = []
      if self.eq("(") {
        let _ = self.next()
        let mut depth = 0
        while true {
          if self.eq("(") {
            depth += 1
          } else if self.eq(")") {
            if depth == 0 {
              break
            }
            depth -= 1
          }
          args.push(self.next())
        }
        self.skip(")")
      }
      self.apply_attribute(name, args, attr, ty)
    }
    self.skip(")")
    self.skip(")")
  }
}

///|
fn Parser::apply_attribute(
  self : Parser,
  name : String,
  args : Array[Token],
  attr : VarAttr?,
  ty : CType?,
) -> Unit {
  match attr {
    Some(a) =>
      match name {
        "packed" => a.packed = true
        "aligned" => {
          let v = if args.length() > 0 {
            Parser::sub(self, args).const_expr().to_int()
          } else {
            16
          }
          a.align = a.align.max(v)
        }
        "mode" =>
          if args.length() > 0 {
            a.mode = match trim_underscores(args[0].text) {
              "QI" => 1
              "HI" => 2
              "SI" | "word" => 4
              "DI" | "pointer" => 8
              "TI" => 16
              _ => 0
            }
          }
        "vector_size" =>
          if args.length() > 0 {
            a.vector_size = pp_num_value(args[0]).0.to_int()
          }
        "weak" => a.weak = true
        "alias" =>
          if args.length() > 0 && args[0].kind == KStr {
            a.alias_of = str_contents(args[0])
          }
        "section" =>
          if args.length() > 0 && args[0].kind == KStr {
            a.section = str_contents(args[0])
          }
        "constructor" => a.constructor = true
        "destructor" => a.destructor = true
        "used" => a.used = true
        "noreturn" => a.noreturn = true
        "noinline" | "noipa" | "noclone" =>
          if !a.fn_attrs.contains("noinline") {
            a.fn_attrs.push("noinline")
          }
        "always_inline" =>
          if !a.fn_attrs.contains("alwaysinline") {
            a.fn_attrs.push("alwaysinline")
          }
        "cold" => if !a.fn_attrs.contains("cold") { a.fn_attrs.push("cold") }
        "hot" => if !a.fn_attrs.contains("hot") { a.fn_attrs.push("hot") }
        _ => ()
      }
    None => ()
  }
  match ty {
    Some(t) =>
      match name {
        "packed" => t.is_packed = true
        "aligned" => {
          let v = if args.length() > 0 {
            Parser::sub(self, args).const_expr().to_int()
          } else {
            16
          }
          t.align = t.align.max(v)
        }
        _ => ()
      }
    None => ()
  }
}

///|
/// GNU asm("label") after a declarator; returns the label.
fn Parser::asm_label(self : Parser) -> String {
  if self.eq("asm") {
    let _ = self.next()
    self.skip("(")
    let sb = StringBuilder()
    while self.tok().kind == KStr {
      sb.write_string(str_contents(self.next()))
    }
    self.skip(")")
    return sb.to_string()
  }
  ""
}

///|
fn int_of_mode(mode : Int32, u : Bool) -> CType {
  match mode {
    1 => if u { ty_uchar() } else { ty_char() }
    2 => if u { ty_ushort() } else { ty_short() }
    4 => if u { ty_uint() } else { ty_int() }
    16 => {
      let t = new_type(TInt128, 16, 16)
      t.is_unsigned = u
      t
    }
    _ => if u { ty_ulong() } else { ty_long() }
  }
}
