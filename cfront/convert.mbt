// Post-preprocessing token conversion: keywords, numeric literals, string
// literal concatenation.

///|
let keywords : Map[String, Bool] = {
  let m = {}
  for
    k in [
      "return", "if", "else", "for", "while", "int", "sizeof", "char", "struct",
      "union", "short", "long", "void", "typedef", "_Bool", "enum", "static", "goto",
      "break", "continue", "switch", "case", "default", "extern", "_Alignof", "_Alignas",
      "do", "signed", "unsigned", "const", "volatile", "auto", "register", "restrict",
      "_Noreturn", "float", "double", "typeof", "asm", "_Thread_local", "_Atomic",
      "__attribute__", "inline", "_Static_assert", "_Generic", "__int128", "__extension__",
      "_Complex", "__label__", "__builtin_offsetof", "__builtin_va_arg", "__builtin_types_compatible_p",
    ] {
    m[k] = true
  }
  m
}

///|
fn parse_int_literal(t : Token) -> Bool {
  let s = t.text
  let n = s.length()
  let mut i = 0
  let mut base = 10
  if n > 1 &&
    ch(s, 0) == '0' &&
    (ch(s, 1) == 'x' || ch(s, 1) == 'X') &&
    n > 2 &&
    is_xdigit(ch(s, 2)) {
    base = 16
    i = 2
  } else if n > 1 &&
    ch(s, 0) == '0' &&
    (ch(s, 1) == 'b' || ch(s, 1) == 'B') &&
    n > 2 {
    base = 2
    i = 2
  } else if ch(s, 0) == '0' {
    base = 8
  }
  let mut v = 0UL
  let mut hi = 0UL
  let start = i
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
    // 128-bit accumulate (for completeness)
    let lo_mul = v * base.to_uint64()
    hi = hi * base.to_uint64() + umulh(v, base.to_uint64())
    v = lo_mul + d.to_uint64()
    if v < lo_mul {
      hi = hi + 1UL
    }
    i += 1
  }
  if i == start && base != 8 {
    return false
  }
  let suf = s.view(start_offset=i).to_string()
  let mut l = 0
  let mut u = false
  match suf {
    "" => ()
    "u" | "U" => u = true
    "l" | "L" => l = 1
    "ll" | "LL" => l = 2
    "ul" | "uL" | "Ul" | "UL" | "lu" | "lU" | "Lu" | "LU" => {
      u = true
      l = 1
    }
    "ull" | "uLL" | "Ull" | "ULL" | "llu" | "llU" | "LLu" | "LLU" => {
      u = true
      l = 2
    }
    _ => return false
  }
  ignore(hi)
  let ty = if base == 10 {
    if l > 0 {
      if u {
        ty_ulong()
      } else {
        ty_long()
      }
    } else if u {
      if v >> 32 != 0UL {
        ty_ulong()
      } else {
        ty_uint()
      }
    } else if v >> 31 != 0UL {
      if v >> 63 != 0UL {
        ty_ulong()
      } else {
        ty_long()
      }
    } else {
      ty_int()
    }
  } else if l > 0 {
    if v >> 63 != 0UL || u {
      ty_ulong()
    } else {
      ty_long()
    }
  } else if v >> 63 != 0UL {
    ty_ulong()
  } else if v >> 32 != 0UL {
    if u {
      ty_ulong()
    } else {
      ty_long()
    }
  } else if v >> 31 != 0UL {
    ty_uint()
  } else if u {
    ty_uint()
  } else {
    ty_int()
  }
  t.kind = KNum
  t.ival = v.reinterpret_as_int64()
  t.lit_ty = Some(ty)
  true
}

///|
fn umulh(a : UInt64, b : UInt64) -> UInt64 {
  let a_lo = a & 0xFFFFFFFFUL
  let a_hi = a >> 32
  let b_lo = b & 0xFFFFFFFFUL
  let b_hi = b >> 32
  let p0 = a_lo * b_lo
  let p1 = a_lo * b_hi
  let p2 = a_hi * b_lo
  let p3 = a_hi * b_hi
  let mid = (p0 >> 32) + (p1 & 0xFFFFFFFFUL) + (p2 & 0xFFFFFFFFUL)
  p3 + (p1 >> 32) + (p2 >> 32) + (mid >> 32)
}

///|
fn parse_hex_float(s : String) -> Double {
  // 0x1.8p3
  let n = s.length()
  let mut i = 2
  let mut mant = 0.0
  let mut exp = 0
  let mut seen_dot = false
  while i < n {
    let c = ch(s, i)
    if c == '.' {
      seen_dot = true
      i += 1
      continue
    }
    if !is_xdigit(c) {
      break
    }
    mant = mant * 16.0 + from_hex(c).to_double()
    if seen_dot {
      exp -= 4
    }
    i += 1
  }
  if i < n && (ch(s, i) == 'p' || ch(s, i) == 'P') {
    i += 1
    let mut neg = false
    if ch(s, i) == '-' {
      neg = true
      i += 1
    } else if ch(s, i) == '+' {
      i += 1
    }
    let mut e = 0
    while i < n && is_digit(ch(s, i)) {
      e = e * 10 + (ch(s, i) - '0')
      i += 1
    }
    exp += if neg { -e } else { e }
  }
  let mut r = mant
  if exp > 0 {
    for _ in 0..<exp {
      r = r * 2.0
    }
  } else {
    for _ in 0..<-exp {
      r = r / 2.0
    }
  }
  r
}

///|
fn convert_number(t : Token) -> Unit {
  if parse_int_literal(t) {
    return
  }
  let s = t.text
  let n = s.length()
  let last = ch(s, n - 1)
  let mut body = s
  let mut ty = ty_double()
  if last == 'f' || last == 'F' {
    ty = ty_float()
    body = s.view(end_offset=n - 1).to_string()
  } else if last == 'l' || last == 'L' {
    ty = ty_ldouble()
    body = s.view(end_offset=n - 1).to_string()
  }
  let v = if body.has_prefix("0x") || body.has_prefix("0X") {
    parse_hex_float(body)
  } else {
    @string.parse_double(body) catch {
      // out of double range but valid as long double (1e4000L, 1e-4940L):
      // the exact value comes from ldouble_lit_exact
      _ if ty.kind == TLDouble && ldouble_lit_exact(s) is Some(_) => {
        let neg_exp = body.contains("e-") || body.contains("E-")
        if neg_exp { 0.0 } else { 1.0 / 0.0 }
      }
      _ => {
        error_tok(t, "invalid numeric constant")
        0.0
      }
    }
  }
  t.kind = KNum
  t.fval = v
  t.lit_ty = Some(ty)
}

///|
pub fn convert_tokens(toks : Array[Token]) -> Array[Token] {
  let out : Array[Token] = []
  let mut i = 0
  while i < toks.length() {
    let t = toks[i]
    if t.kind == KStr {
      // concatenate adjacent string literals
      if i + 1 < toks.length() && toks[i + 1].kind == KStr {
        let c = t.copy()
        let mut ety = t.lit_ty.unwrap().elem()
        let mut j = i + 1
        while j < toks.length() && toks[j].kind == KStr {
          let nety = toks[j].lit_ty.unwrap().elem()
          if nety.size > ety.size {
            ety = nety
          }
          j += 1
        }
        let data : Array[Int32] = []
        for k in i..<j {
          let piece = toks[k]
          if ety.size > 1 && piece.lit_ty.unwrap().elem().size == 1 {
            // narrow piece of a wide literal: decode UTF-8 to code points
            let cps = decode_utf8_ints(piece.str_data)
            for cp in cps {
              if ety.size == 2 && cp >= 0x10000 {
                let c2 = cp - 0x10000
                data.push(0xD800 + (c2 >> 10))
                data.push(0xDC00 + (c2 & 0x3FF))
              } else {
                data.push(cp)
              }
            }
          } else {
            data.append(piece.str_data)
          }
        }
        c.str_data = data
        c.lit_ty = Some(array_of(ety, data.length() + 1))
        c.text = t.text
        out.push(c)
        i = j
        continue
      }
      out.push(t)
      i += 1
      continue
    }
    if t.kind == KIdent && t.text == "__extension__" {
      // only suppresses pedantic warnings in GCC: drop it
      i += 1
      continue
    }
    if t.kind == KIdent && keywords.contains(t.text) {
      let c = t.copy()
      c.kind = KKeyword
      out.push(c)
    } else if t.kind == KPPNum {
      let c = t.copy()
      convert_number(c)
      out.push(c)
    } else {
      out.push(t)
    }
    i += 1
  }
  out
}

///|
fn decode_utf8_ints(b : Array[Int32]) -> Array[Int32] {
  let out = []
  let mut i = 0
  while i < b.length() {
    let c = b[i] & 0xFF
    if c < 0x80 || i + 1 >= b.length() {
      out.push(c)
      i += 1
    } else if c < 0xE0 {
      out.push(((c & 0x1F) << 6) | (b[i + 1] & 0x3F))
      i += 2
    } else if c < 0xF0 && i + 2 < b.length() {
      out.push(
        ((c & 0x0F) << 12) | ((b[i + 1] & 0x3F) << 6) | (b[i + 2] & 0x3F),
      )
      i += 3
    } else if i + 3 < b.length() {
      out.push(
        ((c & 0x07) << 18) |
        ((b[i + 1] & 0x3F) << 12) |
        ((b[i + 2] & 0x3F) << 6) |
        (b[i + 3] & 0x3F),
      )
      i += 4
    } else {
      out.push(c)
      i += 1
    }
  }
  out
}
