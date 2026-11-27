///|
test "layout_ok accepts packed, rejects overlap/misalign/overflow" {
  // double@0, long@8, int@16 in 24 bytes
  assert_true(@vlayout.layout_ok([0, 8, 16], [8, 8, 4], [8, 8, 4], 24))
  assert_false(@vlayout.layout_ok([0, 4], [8, 8], [4, 4], 16)) // overlap
  assert_false(@vlayout.layout_ok([0, 4], [4, 8], [4, 8], 16)) // misaligned
  assert_false(@vlayout.layout_ok([0, 8], [8, 8], [8, 8], 12)) // past stride
}

///|
test "no Int32 wrap-around" {
  // before the overflow guard, 2147483000 + 1000 wrapped to a negative
  // number and this layout was accepted
  inspect(@vlayout.layout_ok([2147483000], [1000], [1], 2147483647), content="false")
  inspect(@vlayout.layout_ok([0, 1073741000], [8, 8], [8, 8], 1073741823), content="true")
}
