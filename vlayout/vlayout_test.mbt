///|
test "layout_ok accepts packed, rejects overlap/misalign/overflow" {
  // double@0, long@8, int@16 in 24 bytes
  assert_true(@vlayout.layout_ok([0, 8, 16], [8, 8, 4], [8, 8, 4], 24))
  assert_false(@vlayout.layout_ok([0, 4], [8, 8], [4, 4], 16)) // overlap
  assert_false(@vlayout.layout_ok([0, 4], [4, 8], [4, 8], 16)) // misaligned
  assert_false(@vlayout.layout_ok([0, 8], [8, 8], [8, 8], 12)) // past stride
}
