// Constant expression evaluation (integer, address+addend, floating).

///|
fn trunc_int(v : Int64, ty : CType) -> Int64 {
  if ty.kind == TBool {
    return if v != 0L { 1L } else { 0L }
  }
  match ty.size {
    1 => if ty.is_unsigned { v & 0xFFL } else { sx8(v) }
    2 => if ty.is_unsigned { v & 0xFFFFL } else { sx16(v) }
    4 => if ty.is_unsigned { v & 0xFFFFFFFFL } else { v.to_int().to_int64() }
    _ => v
  }
}

///|
fn sx8(v : Int64) -> Int64 {
  let x = v & 0xFFL
  if x >= 128L {
    x - 256L
  } else {
    x
  }
}

///|
fn sx16(v : Int64) -> Int64 {
  let x = v & 0xFFFFL
  if x >= 32768L {
    x - 65536L
  } else {
    x
  }
}

///|
/// Returns (value, relocation label) or None if not a constant.
fn ev(node : Node, allow_label : Bool) -> (Int64, String?)? {
  add_type(node)
  let ty = node.t()
  if ty.is_flonum() {
    match evd(node) {
      Some(d) => return Some((d.to_int64(), None))
      None => return None
    }
  }
  fn i(n : Node) -> Int64? {
    match ev(n, false) {
      Some((v, None)) => Some(v)
      _ => None
    }
  }

  match node.kind {
    NAdd => {
      let l = ev(node.l(), allow_label)
      let r = i(node.r())
      match (l, r) {
        (Some((a, lab)), Some(b)) => Some((a + b, lab))
        _ => None
      }
    }
    NSub => {
      let l = ev(node.l(), allow_label)
      let r = i(node.r())
      match (l, r) {
        (Some((a, lab)), Some(b)) => Some((a - b, lab))
        _ => None
      }
    }
    NMul
    | NDiv
    | NMod
    | NBitAnd
    | NBitOr
    | NBitXor
    | NShl
    | NShr
    | NEq
    | NNe
    | NLt
    | NLe
    | NLogAnd
    | NLogOr => {
      if node.kind == NLogAnd || node.kind == NLogOr {
        let a = i(node.l())
        match a {
          None => return None
          Some(av) => {
            if node.kind == NLogAnd && av == 0L {
              return Some((0L, None))
            }
            if node.kind == NLogOr && av != 0L {
              return Some((1L, None))
            }
            match i(node.r()) {
              Some(bv) => return Some((if bv != 0L { 1L } else { 0L }, None))
              None => return None
            }
          }
        }
      }
      let a = i(node.l())
      let b = i(node.r())
      match (a, b) {
        (Some(x), Some(y)) => {
          let lt = node.l().t()
          let u = lt.is_unsigned
          let ux = x.reinterpret_as_uint64()
          let uy = y.reinterpret_as_uint64()
          let r = match node.kind {
            NMul => x * y
            NDiv =>
              if y == 0L {
                return None
              } else if u {
                (ux / uy).reinterpret_as_int64()
              } else {
                x / y
              }
            NMod =>
              if y == 0L {
                return None
              } else if u {
                (ux % uy).reinterpret_as_int64()
              } else {
                x % y
              }
            NBitAnd => x & y
            NBitOr => x | y
            NBitXor => x ^ y
            NShl => x << y.to_int()
            NShr =>
              if u && lt.size == 8 {
                (ux >> y.to_int()).reinterpret_as_int64()
              } else if u {
                ((ux & 0xFFFFFFFFUL) >> y.to_int()).reinterpret_as_int64()
              } else {
                x >> y.to_int()
              }
            NEq => if x == y { 1L } else { 0L }
            NNe => if x != y { 1L } else { 0L }
            NLt => if (if u { ux < uy } else { x < y }) { 1L } else { 0L }
            _ => if (if u { ux <= uy } else { x <= y }) { 1L } else { 0L }
          }
          Some((trunc_int(r, ty), None))
        }
        _ => None
      }
    }
    NCond =>
      match i(node.cond.unwrap()) {
        Some(c) =>
          if c != 0L {
            ev(node.then_.unwrap(), allow_label)
          } else {
            ev(node.els.unwrap(), allow_label)
          }
        None => None
      }
    NComma => ev(node.r(), allow_label)
    NNot =>
      match i(node.l()) {
        Some(v) => Some((if v == 0L { 1L } else { 0L }, None))
        None => None
      }
    NBitNot =>
      match i(node.l()) {
        Some(v) => Some((trunc_int(v.lnot(), ty), None))
        None => None
      }
    NNeg =>
      match i(node.l()) {
        Some(v) => Some((trunc_int(-v, ty), None))
        None => None
      }
    NCast => {
      let src = node.l()
      add_type(src)
      if src.t().is_flonum() {
        match evd(src) {
          Some(d) =>
            if ty.is_unsigned && ty.size == 8 && d >= 9223372036854775808.0 {
              Some(((d - 9223372036854775808.0).to_int64() + (1L << 63), None))
            } else {
              Some((trunc_int(d.to_int64(), ty), None))
            }
          None => None
        }
      } else {
        match ev(src, allow_label) {
          Some((v, lab)) =>
            if ty.is_integer() && lab is None {
              Some((trunc_int(v, ty), None))
            } else {
              Some((v, lab))
            }
          None => None
        }
      }
    }
    NAddr => if allow_label { ev_rval(node.l()) } else { None }
    NLabelVal =>
      if allow_label {
        Some((0L, Some("\u{1}BA\{node.ival}")))
      } else {
        None
      }
    NMember =>
      if allow_label && node.t().kind == TArray {
        ev_rval(node)
      } else {
        None
      }
    NVar => {
      let v = node.obj.unwrap()
      if allow_label &&
        !v.is_local &&
        (v.ty.kind == TArray || v.ty.kind == TFunc) {
        Some((0L, Some(v.llname)))
      } else {
        None
      }
    }
    NNum => Some((node.ival, None))
    NDeref =>
      if allow_label && (ty.kind == TArray || ty.kind == TFunc) {
        ev(node.l(), true)
      } else {
        None
      }
    _ => None
  }
}

///|
fn ev_rval(node : Node) -> (Int64, String?)? {
  match node.kind {
    NVar => {
      let v = node.obj.unwrap()
      if v.is_local {
        None
      } else {
        Some((0L, Some(v.llname)))
      }
    }
    NDeref => ev(node.l(), true)
    NMember =>
      match ev_rval(node.l()) {
        Some((v, l)) => Some((v + node.member.unwrap().offset.to_int64(), l))
        None => None
      }
    NCast => ev_rval(node.l())
    _ =>
      // address of a null-based member chain: &((T*)0)->m
      match ev(node, true) {
        Some(x) => Some(x)
        None => None
      }
  }
}

///|
fn evd(node : Node) -> Double? {
  add_type(node)
  let ty = node.t()
  if ty.is_integer() {
    match ev(node, false) {
      Some((v, None)) =>
        return Some(
          if ty.is_unsigned && v < 0L {
            v.reinterpret_as_uint64().to_double()
          } else {
            v.to_double()
          },
        )
      _ => return None
    }
  }
  match node.kind {
    NAdd | NSub | NMul | NDiv =>
      match (evd(node.l()), evd(node.r())) {
        (Some(a), Some(b)) =>
          Some(
            match node.kind {
              NAdd => a + b
              NSub => a - b
              NMul => a * b
              _ => a / b
            },
          )
        _ => None
      }
    NNeg =>
      match evd(node.l()) {
        Some(a) => Some(-a)
        None => None
      }
    NCond =>
      match ev(node.cond.unwrap(), false) {
        Some((c, None)) =>
          if c != 0L {
            evd(node.then_.unwrap())
          } else {
            evd(node.els.unwrap())
          }
        _ => None
      }
    NComma => evd(node.r())
    NCast => {
      let r = evd(node.l())
      match r {
        Some(d) =>
          Some(
            if ty.kind == TFloat {
              Float::from_double(d).to_double()
            } else {
              d
            },
          )
        None => None
      }
    }
    NNum => Some(node.fval)
    _ => None
  }
}

///|
fn Parser::eval(self : Parser, node : Node) -> Int64 {
  match ev(node, false) {
    Some((v, None)) => v
    _ => {
      error_tok(node.tok, "not a compile-time constant")
      0L
    }
  }
}

///|
fn Parser::try_eval(self : Parser, node : Node) -> Int64? {
  match ev(node, false) {
    Some((v, None)) => Some(v)
    _ => None
  }
}

///|
fn Parser::eval2(self : Parser, node : Node) -> (Int64, String?) {
  match ev(node, true) {
    Some(r) => {
      match r.1 {
        Some(l) => self.mark_referenced(l)
        None => ()
      }
      r
    }
    None => {
      error_tok(node.tok, "initializer element is not a compile-time constant")
      (0L, None)
    }
  }
}

///|
fn Parser::mark_referenced(self : Parser, label : String) -> Unit {
  ignore(label)
}

///|
fn Parser::eval_double(self : Parser, node : Node) -> Double {
  match evd(node) {
    Some(d) => d
    None => {
      error_tok(node.tok, "not a compile-time constant")
      0.0
    }
  }
}

///|
fn Parser::const_expr(self : Parser) -> Int64 {
  let n = self.conditional()
  add_type(n)
  self.eval(n)
}

///|
/// `&&label` values used in static initializers: (function llname, node).
/// The node's unique_label is resolved when its function finishes parsing.
let label_vals : Array[(String, Node)] = []
