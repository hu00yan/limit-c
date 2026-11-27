///|
test "env_step x += v*dt shortens to one fma" {
  let t : Array[Ins] = [
    { op: "vmul", dst: 3, s1: 1, s2: 2, tag: "ss", },
    { op: "vadd", dst: 0, s1: 0, s2: 3, tag: "ss", },
  ]
  let (f, m) = search(t, [0])
  let p = f.unwrap()
  assert_eq(p.length(), 1)
  assert_true(p[0].op.has_prefix("vfmadd"))
  assert_eq(m, "exhaustive")
}

///|
test "no false shortening when all regs live" {
  let t : Array[Ins] = [
    { op: "vmul", dst: 3, s1: 1, s2: 2, tag: "ss", },
    { op: "vadd", dst: 0, s1: 0, s2: 3, tag: "ss", },
  ]
  let (f, _) = search(t, [0, 1, 2, 3], iters=500)
  assert_true(f is None)
}

///|
test "parse att" {
  let i = parse_att_xmm("\tvaddss\t%xmm2, %xmm1, %xmm0 # x").unwrap()
  assert_eq(i.op, "vadd")
  assert_eq(i.dst, 0)
  assert_eq(i.s1, 1)
  assert_eq(i.s2, 2)
  assert_true(parse_att_xmm("vmovss (%rdi), %xmm0") is None)
}

///|
test "leaf function from asm: mul+add -> fma" {
  let asm = "step:\n\tvmulss\t%xmm2, %xmm1, %xmm1\n\tvaddss\t%xmm0, %xmm1, %xmm0\n\tretq\n.Lfunc_end0:\n"
  let fs = functions_of_asm(asm)
  assert_eq(fs.length(), 1)
  let r = harvest_and_search(fs[0].0, fs[0].1, ret_regs=[0])
  assert_eq(r.found.unwrap().length(), 1)
}
