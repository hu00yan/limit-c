// Tokenizer (C11 + GNU), modelled on chibicc's tokenize.c.

///|
#derive(Eq, Debug)
pub enum TokKind {
  KIdent
  KPunct
  KKeyword
  KStr
  KNum
  KPPNum
  KEOF
}

///|
pub struct SrcFile {
  name : String
  display : String
  idx : Int32
  contents : Bytes
}

///|
pub struct Token {
  mut kind : TokKind
  mut text : String
  file : SrcFile
  mut line : Int32
  mut at_bol : Bool
  mut has_space : Bool
  mut hideset : Array[String]
  mut from_macro : Bool
  mut origin : Token?
  // literal payloads
  mut ival : Int64
  mut ival_hi : Int64
  mut fval : Double
  mut lit_ty : CType?
  mut str_data : Array[Int32] // decoded elements (chars or wide units)
  mut line_delta : Int32
  mut filename_override : String
}

///|
pub fn Token::copy(self : Token) -> Token {
  { ..self, }
}

///|
pub fn Token::equal(self : Token, s : String) -> Bool {
  self.text == s && self.kind != KStr
}

///|
pub fn Token::loc(self : Token) -> String {
  let fname = if self.filename_override != "" {
    self.filename_override
  } else {
    self.file.display
  }
  "\{fname}:\{self.line + self.line_delta}"
}

///|
pub fn error_tok(tok : Token, msg : String) -> Unit {
  let mut t = tok
  let mut s = "\{t.loc()}: error: \{msg} (near '\{t.text}')"
  while true {
    match t.origin {
      Some(o) => {
        s = s + "\n  in expansion of macro at \{o.loc()}"
        t = o
      }
      None => break
    }
  }
  die(s)
}

///|
pub fn warn_tok(tok : Token, msg : String) -> Unit {
  eprint("\{tok.loc()}: warning: \{msg}\n")
}

///|
let file_list : Array[SrcFile] = []

///|
pub fn new_file(name : String, contents : Bytes) -> SrcFile {
  let f = { name, display: name, idx: file_list.length(), contents, }
  file_list.push(f)
  f
}

///|
fn new_token(
  kind : TokKind,
  text : String,
  file : SrcFile,
  line : Int32,
) -> Token {
  {
    kind,
    text,
    file,
    line,
    at_bol: false,
    has_space: false,
    hideset: [],
    from_macro: false,
    origin: None,
    ival: 0L,
    ival_hi: 0L,
    fval: 0.0,
    lit_ty: None,
    str_data: [],
    line_delta: 0,
    filename_override: "",
  }
}

///|
pub fn eof_token(file : SrcFile, line : Int32) -> Token {
  new_token(KEOF, "", file, line)
}

///|
let punct3 : Array[String] = ["<<=", ">>=", "...", "%:%:"]

///|
let punct2 : Array[String] = [
  "==", "!=", "<=", ">=", "->", "+=", "-=", "*=", "/=", "++", "--", "%=", "&=", "|=",
  "^=", "&&", "||", "<<", ">>", "##", "<:", ":>", "<%", "%>", "%:",
]

///|
fn match_at(b : Bytes, i : Int32, s : String) -> Bool {
  let n = s.length()
  if i + n > b.length() {
    return false
  }
  for k in 0..<n {
    if b[i + k].to_int() != s.at(k).to_int() {
      return false
    }
  }
  true
}

///|
fn read_punct(b : Bytes, i : Int32) -> Int32 {
  if match_at(b, i, "%:%:") {
    return 4
  }
  for p in punct3 {
    if match_at(b, i, p) {
      return 3
    }
  }
  for p in punct2 {
    if match_at(b, i, p) {
      return 2
    }
  }
  let c = b[i].to_int()
  if c > 32 && c < 127 && !is_ident2(c) {
    1
  } else {
    0
  }
}

///|
fn digraph(s : String) -> String {
  match s {
    "<:" => "["
    ":>" => "]"
    "<%" => "{"
    "%>" => "}"
    "%:" => "#"
    "%:%:" => "##"
    _ => s
  }
}

///|
/// Remove backslash-newline pairs and normalise CRLF; keep line count by
/// re-inserting newlines after the joined logical line.
fn canonicalize(src : Bytes) -> Bytes {
  let out = FixedArray::make(src.length() + 1, b'\x00')
  let mut i = 0
  let mut j = 0
  let mut pending = 0
  let n = src.length()
  while i < n {
    let c = src[i]
    if c == b'\\' && i + 1 < n && src[i + 1] == b'\n' {
      i += 2
      pending += 1
    } else if c == b'\\' &&
      i + 2 < n &&
      src[i + 1] == b'\r' &&
      src[i + 2] == b'\n' {
      i += 3
      pending += 1
    } else if c == b'\r' && i + 1 < n && src[i + 1] == b'\n' {
      i += 1
    } else if c == b'\n' {
      out[j] = c
      j += 1
      i += 1
      for _ in 0..<pending {
        out[j] = b'\n'
        j += 1
      }
      pending = 0
    } else {
      out[j] = c
      j += 1
      i += 1
    }
  }
  if j == 0 || out[j - 1] != b'\n' {
    out[j] = b'\n'
    j += 1
  }
  Bytes::from_fixedarray(out, len=j)
}

///|
fn read_escape(b : Bytes, pos : Int32) -> (Int32, Int32) {
  // returns (value, new position); pos points just after the backslash
  let c = b[pos].to_int()
  if c >= '0' && c <= '7' {
    let mut v = c - '0'
    let mut p = pos + 1
    if b[p].to_int() >= '0' && b[p].to_int() <= '7' {
      v = (v << 3) + (b[p].to_int() - '0')
      p += 1
      if b[p].to_int() >= '0' && b[p].to_int() <= '7' {
        v = (v << 3) + (b[p].to_int() - '0')
        p += 1
      }
    }
    return (v, p)
  }
  if c == 'x' {
    let mut p = pos + 1
    let mut v = 0
    while is_xdigit(b[p].to_int()) {
      v = (v << 4) + from_hex(b[p].to_int())
      p += 1
    }
    return (v, p)
  }
  if c == 'u' || c == 'U' {
    let n = if c == 'u' { 4 } else { 8 }
    let mut v = 0
    let mut p = pos + 1
    for _ in 0..<n {
      if is_xdigit(b[p].to_int()) {
        v = (v << 4) + from_hex(b[p].to_int())
        p += 1
      }
    }
    return (v, p)
  }
  let v = match c {
    'a' => 7
    'b' => 8
    't' => 9
    'n' => 10
    'v' => 11
    'f' => 12
    'r' => 13
    'e' => 27
    _ => c
  }
  (v, pos + 1)
}

///|
fn encode_utf8(cp : Int32, out : Array[Int32]) -> Unit {
  if cp < 0x80 {
    out.push(cp)
  } else if cp < 0x800 {
    out.push(0xC0 | (cp >> 6))
    out.push(0x80 | (cp & 0x3F))
  } else if cp < 0x10000 {
    out.push(0xE0 | (cp >> 12))
    out.push(0x80 | ((cp >> 6) & 0x3F))
    out.push(0x80 | (cp & 0x3F))
  } else {
    out.push(0xF0 | (cp >> 18))
    out.push(0x80 | ((cp >> 12) & 0x3F))
    out.push(0x80 | ((cp >> 6) & 0x3F))
    out.push(0x80 | (cp & 0x3F))
  }
}

///|
fn decode_utf8_at(b : Bytes, p : Int32) -> (Int32, Int32) {
  let c = b[p].to_int()
  if c < 0x80 {
    (c, p + 1)
  } else if c >> 5 == 6 {
    (((c & 0x1F) << 6) | (b[p + 1].to_int() & 0x3F), p + 2)
  } else if c >> 4 == 14 {
    (
      ((c & 0x0F) << 12) |
      ((b[p + 1].to_int() & 0x3F) << 6) |
      (b[p + 2].to_int() & 0x3F),
      p + 3,
    )
  } else {
    (
      ((c & 0x07) << 18) |
      ((b[p + 1].to_int() & 0x3F) << 12) |
      ((b[p + 2].to_int() & 0x3F) << 6) |
      (b[p + 3].to_int() & 0x3F),
      p + 4,
    )
  }
}

///|
/// Tokenize a string/char literal starting at the opening quote `q`.
/// `prefix` is "", "u8", "u", "U" or "L".
fn read_quoted(
  b : Bytes,
  start : Int32,
  q : Int32,
  prefix : String,
  tok : Token,
) -> Int32 {
  let mut p = q + 1
  let raw : Array[Int32] = [] // code points (or bytes for narrow)
  let quote = b[q].to_int()
  while true {
    let c = b[p].to_int()
    if c == quote {
      break
    }
    if c == '\n' || p >= b.length() - 1 {
      error_tok(tok, "unclosed literal")
      break
    }
    if c == '\\' {
      let is_ucn = b[p + 1].to_int() == 'u' || b[p + 1].to_int() == 'U'
      let (v, np) = read_escape(b, p + 1)
      if prefix == "" || prefix == "u8" {
        if is_ucn {
          encode_utf8(v, raw)
        } else {
          raw.push(v & 0xFF)
        }
      } else {
        raw.push(v)
      }
      p = np
    } else if prefix == "" || prefix == "u8" {
      raw.push(c)
      p += 1
    } else {
      let (cp, np) = decode_utf8_at(b, p)
      raw.push(cp)
      p = np
    }
  }
  let end = p + 1
  tok.text = bytes_to_latin1(b, start, end)
  if quote == '"' {
    tok.kind = KStr
    let elem = match prefix {
      "u" => ty_ushort()
      "U" => ty_uint()
      "L" => ty_wchar()
      _ => ty_plain_char()
    }
    if prefix == "u" {
      // encode as UTF-16
      let out : Array[Int32] = []
      for cp in raw {
        if cp >= 0x10000 {
          let c2 = cp - 0x10000
          out.push(0xD800 + (c2 >> 10))
          out.push(0xDC00 + (c2 & 0x3FF))
        } else {
          out.push(cp)
        }
      }
      tok.str_data = out
    } else {
      tok.str_data = raw
    }
    tok.lit_ty = Some(array_of(elem, tok.str_data.length() + 1))
  } else {
    tok.kind = KNum
    let v = if raw.length() == 0 { 0 } else { raw[0] }
    match prefix {
      "" => {
        // multi-char constants: gcc semantics
        let mut acc = 0
        if raw.length() > 1 {
          for x in raw {
            acc = (acc << 8) | (x & 0xFF)
          }
        } else {
          acc = (v & 0xFF).to_byte().to_int()
          if acc >= 128 && !plain_char_unsigned() {
            acc = acc - 256
          }
        }
        tok.ival = acc.to_int64()
        tok.lit_ty = Some(ty_int())
      }
      "u8" => {
        tok.ival = v.to_int64()
        tok.lit_ty = Some(ty_uchar())
      }
      "u" => {
        tok.ival = (v & 0xFFFF).to_int64()
        tok.lit_ty = Some(ty_ushort())
      }
      "U" => {
        tok.ival = v.to_int64()
        tok.lit_ty = Some(ty_uint())
      }
      _ => {
        tok.ival = v.to_int64()
        tok.lit_ty = Some(ty_wchar())
      }
    }
  }
  end
}

///|
pub fn tokenize(file : SrcFile) -> Array[Token] {
  let b = canonicalize(file.contents)
  let toks : Array[Token] = []
  let n = b.length()
  let mut i = 0
  let mut line = 1
  let mut at_bol = true
  let mut has_space = false
  while i < n {
    let c = b[i].to_int()
    // comments
    if c == '/' && i + 1 < n && b[i + 1] == b'/' {
      i += 2
      while i < n && b[i] != b'\n' {
        i += 1
      }
      has_space = true
      continue
    }
    if c == '/' && i + 1 < n && b[i + 1] == b'*' {
      let mut j = i + 2
      while j + 1 < n && !(b[j] == b'*' && b[j + 1] == b'/') {
        if b[j] == b'\n' {
          line += 1
        }
        j += 1
      }
      i = j + 2
      has_space = true
      continue
    }
    if c == '\n' {
      i += 1
      line += 1
      at_bol = true
      has_space = false
      continue
    }
    if c == ' ' || c == '\t' || c == '\r' || c == 12 || c == 11 {
      i += 1
      has_space = true
      continue
    }
    let tok = new_token(KPunct, "", file, line)
    tok.at_bol = at_bol
    tok.has_space = has_space
    at_bol = false
    has_space = false
    // pp-number
    if is_digit(c) || (c == '.' && i + 1 < n && is_digit(b[i + 1].to_int())) {
      let mut j = i + 1
      while j < n {
        let d = b[j].to_int()
        if j + 1 < n &&
          (d == 'e' || d == 'E' || d == 'p' || d == 'P') &&
          (b[j + 1] == b'+' || b[j + 1] == b'-') {
          j += 2
        } else if is_ident2(d) || d == '.' {
          j += 1
        } else {
          break
        }
      }
      tok.kind = KPPNum
      tok.text = bytes_to_latin1(b, i, j)
      toks.push(tok)
      i = j
      continue
    }
    // string / char literals with prefixes
    if c == '"' || c == '\'' {
      i = read_quoted(b, i, i, "", tok)
      toks.push(tok)
      continue
    }
    if match_at(b, i, "u8\"") || match_at(b, i, "u8'") {
      i = read_quoted(b, i, i + 2, "u8", tok)
      toks.push(tok)
      continue
    }
    if (c == 'u' || c == 'U' || c == 'L') &&
      i + 1 < n &&
      (b[i + 1] == b'"' || b[i + 1] == b'\'') {
      let pre = if c == 'u' { "u" } else if c == 'U' { "U" } else { "L" }
      i = read_quoted(b, i, i + 1, pre, tok)
      toks.push(tok)
      continue
    }
    if is_ident1(c) {
      let mut j = i + 1
      while j < n && is_ident2(b[j].to_int()) {
        j += 1
      }
      tok.kind = KIdent
      tok.text = bytes_to_latin1(b, i, j)
      toks.push(tok)
      i = j
      continue
    }
    let plen = read_punct(b, i)
    if plen > 0 {
      tok.kind = KPunct
      tok.text = digraph(bytes_to_latin1(b, i, i + plen))
      toks.push(tok)
      i += plen
      continue
    }
    // stray byte (e.g. backslash outside literal): keep as punct
    tok.kind = KPunct
    tok.text = bytes_to_latin1(b, i, i + 1)
    toks.push(tok)
    i += 1
  }
  let e = eof_token(file, line)
  e.at_bol = true
  toks.push(e)
  toks
}
