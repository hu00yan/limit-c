///|
/// Exact `long double` literals. Constants travel through cfront as Double,
/// so a literal such as `0.1L` would otherwise get only 53 significant bits.
/// For a decimal literal with an l/L suffix this rounds the exact decimal
/// value (round-to-nearest-even) to the target's long double: binary128
/// (113 bits, AArch64) or x87 extended (64 bits, x86-64), as gcc does.
/// None when not applicable (hex literal, zero, overflow, subnormal): the
/// caller then uses the Double value.
fn ldouble_lit_exact(text : String) -> (Int64, Int64)? {
  match lit_rational(text) {
    Some((num, den)) => ld_words_of(num, den)
    None => None
  }
}

///|
/// The exact value of a decimal l/L literal as num/den (num > 0).
fn lit_rational(text : String) -> (BigInt, BigInt)? {
  let n = text.length()
  if n < 2 || (ch(text, n - 1) != 'l'.to_int() && ch(text, n - 1) != 'L'.to_int()) {
    return None
  }
  if text.has_prefix("0x") || text.has_prefix("0X") {
    return None
  }
  let ten = BigInt::from_int(10)
  let mut digits = BigInt::from_int(0)
  let mut dexp = 0
  let mut seen_dot = false
  let mut i = 0
  while i < n - 1 {
    let c = ch(text, i)
    if c >= '0'.to_int() && c <= '9'.to_int() {
      digits = digits * ten + BigInt::from_int(c - '0'.to_int())
      if seen_dot {
        dexp -= 1
      }
    } else if c == '.'.to_int() && !seen_dot {
      seen_dot = true
    } else if c == 'e'.to_int() || c == 'E'.to_int() {
      let mut j = i + 1
      let mut neg = false
      if j < n - 1 && (ch(text, j) == '+'.to_int() || ch(text, j) == '-'.to_int()) {
        neg = ch(text, j) == '-'.to_int()
        j += 1
      }
      if j >= n - 1 {
        return None
      }
      let mut e = 0
      while j < n - 1 {
        let d = ch(text, j)
        if d < '0'.to_int() || d > '9'.to_int() {
          return None
        }
        e = e * 10 + (d - '0'.to_int())
        if e > 100000 {
          return None
        }
        j += 1
      }
      dexp += if neg { -e } else { e }
      break
    } else {
      return None
    }
    i += 1
  }
  if digits.is_zero() || dexp > 6000 || dexp < -6000 {
    return None
  }
  let pow10 = ten.pow(BigInt::from_int(if dexp < 0 { -dexp } else { dexp }))
  let (num, den) = if dexp >= 0 {
    (digits * pow10, BigInt::from_int(1))
  } else {
    (digits, pow10)
  }
  Some((num, den))
}

///|
fn ld_prec() -> Int {
  if is_a64() {
    113
  } else {
    64
  }
}

///|
/// Target long double words of num/den (num > 0), rounded to nearest-even.
fn ld_words_of(num : BigInt, den : BigInt) -> (Int64, Int64)? {
  let p = ld_prec()
  let (q, k) = round_to_bits(num, den, p)
  let e = k + p - 1 // exponent of the leading bit
  let mask64 = (BigInt::from_int(1) << 64) - BigInt::from_int(1)
  if e > 16383 { // overflow: infinity, like gcc
    return Some(if p == 113 { (0L, 0x7FFFL << 48) } else { (1L << 63, 0x7FFFL) })
  }
  if e < -16382 {
    // subnormal: round at the fixed scale 2^(-16382-(p-1)); a carry into
    // bit p-1 yields the smallest normal, which the same encoding gives
    let s = 16382 + p - 1
    let q0 = round_fixed(num << s, den)
    if q0.is_zero() {
      return None
    }
    return Some(
      if p == 113 {
        ((q0 & mask64).to_uint64().reinterpret_as_int64(), (q0 >> 64).to_uint64().reinterpret_as_int64())
      } else {
        (q0.to_uint64().reinterpret_as_int64(), if q0.bit_length() == 64 { 1L } else { 0L })
      },
    )
  }
  let biased = (e + 16383).to_int64()
  if p == 113 {
    let frac = q - (BigInt::from_int(1) << 112)
    let hi = (biased << 48) | (frac >> 64).to_uint64().reinterpret_as_int64()
    let lo = (frac & mask64).to_uint64().reinterpret_as_int64()
    Some((lo, hi))
  } else {
    Some((q.to_uint64().reinterpret_as_int64(), biased))
  }
}

///|
/// num/den rounded to the nearest integer, ties to even.
fn round_fixed(num : BigInt, den : BigInt) -> BigInt {
  let q = num / den
  let c = ((num - q * den) << 1).compare(den)
  let odd = !(q & BigInt::from_int(1)).is_zero()
  if c > 0 || (c == 0 && odd) { q + BigInt::from_int(1) } else { q }
}

///|
/// num/den rounded to nearest-even with p significant bits: (q, k) with
/// q in [2^(p-1), 2^p) and value ~= q * 2^k.
fn round_to_bits(num : BigInt, den : BigInt, p : Int) -> (BigInt, Int) {
  let mut k = num.bit_length() - den.bit_length() - p
  while true {
    let (n2, d2) = if k >= 0 { (num, den << k) } else { (num << -k, den) }
    let q = n2 / d2
    let r = n2 - q * d2
    let bl = q.bit_length()
    if bl > p {
      k += 1
      continue
    }
    if bl < p {
      k -= 1
      continue
    }
    let c = (r << 1).compare(d2)
    let odd = !(q & BigInt::from_int(1)).is_zero()
    let q2 = if c > 0 || (c == 0 && odd) { q + BigInt::from_int(1) } else { q }
    if q2.bit_length() > p {
      return (q2 >> 1, k + 1)
    }
    return (q2, k)
  }
  (BigInt::from_int(0), 0)
}

///|
/// Exact words of a `long double` constant expression made of decimal
/// literals, integer/double constants, casts, unary minus and + - * /, each
/// operation rounded to the target long double as gcc's folding does; None
/// for anything else (those keep the Double value).
fn ldouble_node_words(e : Node) -> (Int64, Int64)? {
  match ld_eval(e) {
    Some((num, den)) if !num.is_zero() => {
      let neg = num < BigInt::from_int(0)
      match ld_words_of(if neg { -num } else { num }, den) {
        Some((lo, hi)) =>
          Some((lo, if !neg { hi } else if is_a64() { hi ^ (1L << 63) } else { hi ^ 0x8000L }))
        None => None
      }
    }
    _ => None
  }
}

///|
fn is_ld(e : Node) -> Bool {
  e.ty is Some(t) && t.kind == TLDouble
}

///|
/// num/den rounded to the target long double (exact rational), None on
/// overflow.
fn ld_round(num : BigInt, den : BigInt) -> (BigInt, BigInt)? {
  if num.is_zero() {
    return Some((num, BigInt::from_int(1)))
  }
  let neg = num < BigInt::from_int(0)
  let a = if neg { -num } else { num }
  let p = ld_prec()
  let (q, k) = round_to_bits(a, den, p)
  let e = k + p - 1
  if e > 16383 {
    return None
  }
  let (rn, rd) = if e < -16382 {
    let s = 16382 + p - 1
    (round_fixed(a << s, den), BigInt::from_int(1) << s)
  } else if k >= 0 {
    (q << k, BigInt::from_int(1))
  } else {
    (q, BigInt::from_int(1) << -k)
  }
  Some((if neg { -rn } else { rn }, rd))
}

///|
/// Exact value of a finite double.
fn double_rational(d : Double) -> (BigInt, BigInt)? {
  let bits = d.reinterpret_as_int64()
  let exp = ((bits >> 52) & 0x7FFL).to_int()
  if exp == 0x7FF {
    return None
  }
  let mant = bits & 0xFFFFFFFFFFFFFL
  let (m, e) = if exp == 0 { (mant, -1074) } else { (mant | (1L << 52), exp - 1075) }
  let mb = BigInt::from_int64(if bits < 0L { -m } else { m })
  if e >= 0 {
    Some((mb << e, BigInt::from_int(1)))
  } else {
    Some((mb, BigInt::from_int(1) << -e))
  }
}

///|
/// A constant leaf (not itself long double arithmetic) as an exact rational.
fn leaf_rational(e : Node) -> (BigInt, BigInt)? {
  if e.kind != NNum {
    return None
  }
  match e.ty {
    Some(t) if t.kind == TLDouble => {
      let tk = e.tok
      if tk.kind == KNum && tk.lit_ty is Some(lt) && lt.kind == TLDouble &&
        (e.fval == tk.fval || e.fval == -tk.fval) {
        match lit_rational(tk.text) {
          Some((n, d)) => Some((if e.fval == tk.fval { n } else { -n }, d))
          None => double_rational(e.fval)
        }
      } else {
        double_rational(e.fval)
      }
    }
    Some(t) if t.kind == TDouble => double_rational(e.fval)
    Some(t) if t.kind == TFloat =>
      double_rational(Float::from_double(e.fval).to_double())
    Some(t) if t.is_integer() =>
      Some(
        (
          if t.is_unsigned && t.size == 8 {
            BigInt::from_uint64(e.ival.reinterpret_as_uint64())
          } else {
            BigInt::from_int64(e.ival)
          },
          BigInt::from_int(1),
        ),
      )
    _ => None
  }
}

///|
fn ld_eval(e : Node) -> (BigInt, BigInt)? {
  if e.kind == NNum {
    return match leaf_rational(e) {
      Some((n, d)) => if is_ld(e) { ld_round(n, d) } else { Some((n, d)) }
      None => None
    }
  }
  if !is_ld(e) {
    return None
  }
  match e.kind {
    NCast =>
      match e.lhs {
        Some(l) if is_ld(l) => ld_eval(l)
        Some(l) =>
          match leaf_rational(l) {
            Some((n, d)) => ld_round(n, d)
            None => None
          }
        None => None
      }
    NNeg =>
      match e.lhs {
        Some(l) =>
          match ld_eval(l) {
            Some((n, d)) => Some((-n, d))
            None => None
          }
        None => None
      }
    NAdd | NSub | NMul | NDiv =>
      match (e.lhs, e.rhs) {
        (Some(l), Some(r)) =>
          match (ld_eval(l), ld_eval(r)) {
            (Some((a, b)), Some((c, d))) =>
              match e.kind {
                NAdd => ld_round(a * d + c * b, b * d)
                NSub => ld_round(a * d - c * b, b * d)
                NMul => ld_round(a * c, b * d)
                _ =>
                  if c.is_zero() {
                    None
                  } else if c < BigInt::from_int(0) {
                    ld_round(-(a * d), -(b * c))
                  } else {
                    ld_round(a * d, b * c)
                  }
              }
            _ => None
          }
        _ => None
      }
    _ => None
  }
}
