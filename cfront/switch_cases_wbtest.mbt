///|
test "case_key orders values in the controlling type's domain" {
  // unsigned 32-bit: 0x7fffffff < 0x80000000 < 0xffffffff
  let a = case_key(0x7fffffffL, 32, true)
  let b = case_key(-0x80000000L, 32, true) // 0x80000000 as an i32 bit pattern
  let c = case_key(-1L, 32, true)
  assert_true(a < b && b < c)
  // signed 32-bit: -1 < 0
  assert_true(case_key(0xffffffffL, 32, false) < case_key(0L, 32, false))
  // unsigned 64-bit: INT64_MAX < INT64_MIN as bit patterns
  assert_true(
    case_key(0x7fffffffffffffffL, 64, true) < case_key(-0x7fffffffffffffffL - 1L, 64, true),
  )
}

///|
test "case ranges: empty and span" {
  assert_true(case_range_empty(500L, 400L, 32, false))
  assert_false(case_range_empty(0x7fffff00L, -0x7fffff00L, 32, true)) // crosses 2^31 unsigned
  assert_true(case_range_empty(0x7fffff00L, -0x7fffff00L, 32, false))
  assert_eq(case_range_span(11L, 74L, 32), 63UL)
  assert_eq(case_range_span(0x7fffff00L, -0x7fffff00L, 32), 0x200UL)
  assert_eq(case_range_span(-0x7fffffffffffffffL - 1L, 0x7fffffffffffffffL, 64), 0xffffffffffffffffUL)
}

///|
test "find_case_overlap: positives and negatives" {
  // disjoint, adjacent and empty ranges are fine
  assert_eq(find_case_overlap([(0L, 10L), (11L, 20L), (500L, 400L), (5L, 5L - 1L)], 32, false), None)
  assert_eq(find_case_overlap([(1L, 1L), (2L, 2L), (-5L, -5L)], 32, false), None)
  // duplicate single value: the later case is reported
  assert_eq(find_case_overlap([(1L, 1L), (2L, 2L), (1L, 1L)], 32, false), Some(2))
  // value inside an earlier range
  assert_eq(find_case_overlap([(0L, 10L), (7L, 7L)], 32, false), Some(1))
  // range covering an earlier value
  assert_eq(find_case_overlap([(7L, 7L), (0L, 10L)], 32, false), Some(1))
  // nested inside a long earlier range that is not the immediate predecessor
  assert_eq(find_case_overlap([(0L, 100L), (10L, 20L), (50L, 50L)], 32, false), Some(1))
  // same bits after truncation to the controlling type: 0x1_0000_0001 == 1 for int
  assert_eq(find_case_overlap([(1L, 1L), (0x100000001L, 0x100000001L)], 32, false), Some(1))
  // unsigned domain: 0x80000000 lies inside 0x7fffff00 ... 0x80000100
  assert_eq(find_case_overlap([(0x7fffff00L, 0x80000100L), (0x80000000L, 0x80000000L)], 32, true), Some(1))
}
