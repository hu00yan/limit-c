// Case values and GNU case ranges of a switch, in the value domain of the
// promoted controlling expression (`bits` wide, signed or unsigned).

///|
/// Order-preserving key of a case value: comparing keys as signed Int64
/// compares the values in the controlling expression's domain.
fn case_key(v : Int64, bits : Int32, unsigned : Bool) -> Int64 {
  if !unsigned {
    trunc_signed(v, bits)
  } else if bits >= 64 {
    v ^ (1L << 63)
  } else {
    v & ((1L << bits) - 1L)
  }
}

///|
/// `case b ... e` is empty when e < b in the domain (GCC ignores it).
fn case_range_empty(b : Int64, e : Int64, bits : Int32, unsigned : Bool) -> Bool {
  case_key(e, bits, unsigned) < case_key(b, bits, unsigned)
}

///|
/// Number of values in a non-empty range minus one (e - b in the domain),
/// as an unsigned quantity.
fn case_range_span(b : Int64, e : Int64, bits : Int32) -> UInt64 {
  let d = (e - b).reinterpret_as_uint64()
  if bits >= 64 {
    d
  } else {
    d & ((1UL << bits) - 1UL)
  }
}

///|
/// Index (into `ranges`) of a case whose values overlap an earlier one, or
/// None. Empty ranges hold no values and never overlap.
fn find_case_overlap(
  ranges : Array[(Int64, Int64)],
  bits : Int32,
  unsigned : Bool,
) -> Int? {
  let iv : Array[(Int64, Int64, Int)] = []
  for i, r in ranges {
    let (b, e) = r
    if !case_range_empty(b, e, bits, unsigned) {
      iv.push((case_key(b, bits, unsigned), case_key(e, bits, unsigned), i))
    }
  }
  iv.sort_by((x, y) => if x.0 < y.0 {
    -1
  } else if x.0 > y.0 {
    1
  } else {
    x.2 - y.2
  })
  // sweep in key order; an interval starting at or before the furthest end
  // seen so far overlaps; report the later of the two in source order
  let mut worst : Int? = None
  let mut max_end = 0L
  let mut max_idx = -1
  for k, x in iv {
    let (lo, hi, i) = x
    if k > 0 && lo <= max_end {
      let later = if i > max_idx { i } else { max_idx }
      worst = match worst {
        Some(w) if w <= later => Some(w)
        _ => Some(later)
      }
    }
    if k == 0 || hi > max_end {
      max_end = hi
      max_idx = i
    }
  }
  worst
}
