///|
fn model() -> Model raise {
  let rel = "third_party/mlgo/inlining-Oz-v1.2/model.tflite"
  for p in [rel, "../" + rel, "/workspace/limit-c-mbtcc/" + rel] {
    if @fs.path_exists(p) {
      return load_model(p) catch { TFLiteError(m) => fail("load: " + m) }
    }
  }
  fail("model not found")
}

///|
test "official policy: tiny internal callee is inlined" {
  let m = model()
  let tiny = Some({
    name: "add1",
    first: 0,
    last: 0,
    internal: true,
    noinline: false,
    n_bbs: 1,
    n_insts: 2,
    n_loops: 0,
    n_edges: 0,
    n_switches: 0,
    n_cond: 0,
  })
  assert_eq(decide_or_fail(m, features(1, 0, tiny, 1, 0, 1, true)), 1)
}

///|
test "official policy: huge callee is not inlined" {
  let m = model()
  let huge = Some({
    name: "big",
    first: 0,
    last: 0,
    internal: false,
    noinline: false,
    n_bbs: 400,
    n_insts: 5000,
    n_loops: 30,
    n_edges: 800,
    n_switches: 10,
    n_cond: 200,
  })
  assert_eq(decide_or_fail(m, features(10, 2, huge, 6, 0, 20, false)), 0)
}

///|
test "annotates call sites" {
  let m = model()
  let ir =
    #|define internal i32 @add1(i32 %x) {
    #|  %r = add i32 %x, 1
    #|  ret i32 %r
    #|}
    #|define i32 @bump(i32 %y) {
    #|  %a = call i32 @add1(i32 %y)
    #|  ret i32 %a
    #|}
  let (out, ds) = apply(ir, m)
  assert_eq(ds.length(), 1)
  assert_eq(ds[0].decision, 1)
  assert_true(out.contains("call i32 @add1(i32 %y) alwaysinline"))
}

///|
fn decide_or_fail(m : Model, f : Map[String, Double]) -> Int32 raise {
  m.decide(f) catch {
    TFLiteError(e) => fail("decide: " + e)
  }
}
