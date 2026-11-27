///|
test "z3 proves (x+y)-y == x and refutes x+1 == x" {
  assert_eq(z3_equiv("(sub (add v0 v1) v1)", "v0", 32), 1)
  assert_eq(z3_equiv("(add v0 #1)", "v0", 32), 0)
}

///|
test "rewrites a non-canonical integer DAG" {
  let ir =
    #|define i32 @f(i32 %a, i32 %b) {
    #|  %x = add i32 %a, %b
    #|  %y = sub i32 %x, %b
    #|  %z = xor i32 %y, %a
    #|  ret i32 %z
    #|}
  let (out, st) = run(ir)
  assert_true(st.rewrites >= 1)
  assert_true(
    out.contains("%z = add i32 0, 0") || out.contains("= add i32 %a, 0"),
  )
}

///|
test "eval matches wrapping semantics" {
  let e = Bin("mul", Leaf(0), Const(3))
  assert_eq(e.eval([0x60L], 8), 0x20L)
}
