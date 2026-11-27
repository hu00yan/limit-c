///|
test "default profile is plain C" {
  let p = Profile::default()
  for r in known_rules {
    assert_eq(p.level(r), Off)
  }
}

///|
test "parse levels and soa structs" {
  let p = Profile::parse(
    (
      #|# limit profile
      #|[profile]
      #|name = "limit"
      #|[rules]
      #|no-pointer-aliasing = "error"
      #|soa = "warn"   # per-struct opt-in
      #|arena-only = "off"
      #|[soa]
      #|structs = ["Agent", "Particle"]
      #|abi = "params"
      #|[opt]
      #|level = 3
    ),
  )
  assert_eq(p.name, "limit")
  assert_eq(p.level("no-pointer-aliasing"), Error)
  assert_eq(p.level("soa"), Warn)
  assert_eq(p.level("arena-only"), Off)
  assert_eq(p.soa_structs, ["Agent", "Particle"])
  assert_eq(p.opt_level, 3)
}

///|
test "unknown rule is rejected" {
  let ok = try {
    let _ = Profile::parse("[rules]\nbogus = \"warn\"\n")
    true
  } catch {
    _ => false
  }
  assert_false(ok)
}

///|
test "soa without structs is rejected" {
  let ok = try {
    let _ = Profile::parse("[rules]\nsoa = \"error\"\n")
    true
  } catch {
    _ => false
  }
  assert_false(ok)
}

///|
test "parameter soa needs explicit abi opt-in" {
  let ok = try {
    let _ = Profile::parse(
      "[rules]\nsoa = \"error\"\n[soa]\nstructs = [\"A\"]\n",
    )
    true
  } catch {
    _ => false
  }
  assert_false(ok)
}

///|
test "restricted files and globs" {
  let p = Profile::parse(
    "[restricted]\nfiles = [\"kernels/*.c\", \"hot.c\"]\nfunctions = [\"step\"]\n",
  )
  assert_eq(p.restricted_functions, ["step"])
  assert_true(glob_match("kernels/*.c", "src/kernels/a.c"))
  assert_true(glob_match("hot.c", "/x/y/hot.c"))
  assert_false(glob_match("hot.c", "/x/y/cold.c"))
}

///|
test "restricted-mode extension rules have levels" {
  let p = Profile::parse(
    (
      #|[rules]
      #|no-recursion = "error"
      #|no-function-pointers = "warn"
      #|no-global-writes = "off"
    ),
  )
  assert_eq(p.level("no-recursion"), Error)
  assert_eq(p.level("no-function-pointers"), Warn)
  assert_eq(p.level("no-global-writes"), Off)
  assert_eq(p.level("no-varargs"), Off)
  assert_eq(p.level("no-volatile-setjmp"), Off)
}
