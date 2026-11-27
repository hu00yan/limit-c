// Small helpers shared by the C frontend. Source text is handled as
// Latin-1 strings: every Char < 256 is exactly one source byte.

///|
#borrow(b)
extern "C" fn cf_eprint(b : Bytes, len : Int32) = "cf_eprint"

///|
extern "C" fn cf_exit(code : Int32) = "cf_exit"

///|
pub fn latin1_bytes(s : String) -> Bytes {
  let n = s.length()
  Bytes::makei(n, i => s.at(i).to_int().to_byte())
}

///|
pub fn bytes_to_latin1(b : Bytes, start : Int32, end : Int32) -> String {
  let sb = StringBuilder(capacity=end - start)
  for i in start..<end {
    sb.write_char(Int32::unsafe_to_char(b[i].to_int()))
  }
  sb.to_string()
}

///|
pub fn eprint(s : String) -> Unit {
  let b = latin1_bytes(s)
  cf_eprint(b, b.length())
}

///|
pub fn die(msg : String) -> Unit {
  eprint(msg + "\n")
  cf_exit(1)
}

///|
pub fn exit_process(code : Int32) -> Unit {
  cf_exit(code)
}

///|
pub let warnings : Array[String] = []

///|
fn ch(s : String, i : Int32) -> Int32 {
  s.at(i).to_int()
}

///|
fn is_ident1(c : Int32) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  c == '_' ||
  c == '$' ||
  c >= 128
}

///|
fn is_ident2(c : Int32) -> Bool {
  is_ident1(c) || (c >= '0' && c <= '9')
}

///|
fn is_digit(c : Int32) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_xdigit(c : Int32) -> Bool {
  is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn from_hex(c : Int32) -> Int32 {
  if c >= '0' && c <= '9' {
    c - '0'
  } else if c >= 'a' && c <= 'f' {
    c - 'a' + 10
  } else {
    c - 'A' + 10
  }
}

///|
fn align_to(n : Int32, a : Int32) -> Int32 {
  if a <= 1 {
    n
  } else {
    (n + a - 1) / a * a
  }
}

///|
#borrow(b)
extern "C" fn cf_print(b : Bytes, len : Int32) = "cf_print"

///|
/// Write raw (latin-1) text to stdout.
pub fn out_print(s : String) -> Unit {
  let b = latin1_bytes(s)
  cf_print(b, b.length())
}
