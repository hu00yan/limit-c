// GCC builtins recognised by the parser.

///|
fn Parser::builtin_args(self : Parser) -> Array[Node] {
  self.skip("(")
  let args = []
  while !self.consume(")") {
    if args.length() > 0 {
      self.skip(",")
    }
    let a = self.assign()
    add_type(a)
    args.push(a)
  }
  args
}

///|
fn Parser::builtin_call(self : Parser) -> Node {
  let tok = self.next()
  let name = tok.text
  let mk = fn(b : String, ty : CType, args : Array[Node]) -> Node {
    let n = new_node(NBuiltin, tok)
    n.builtin = b
    n.ty = Some(ty)
    n.args = args
    n
  }
  match name {
    "__builtin_va_start" => {
      let a = self.builtin_args()
      return mk("va_start", ty_void(), [a[0]])
    }
    "__builtin_va_end" => {
      let a = self.builtin_args()
      return mk("va_end", ty_void(), [a[0]])
    }
    "__builtin_va_copy" => {
      let a = self.builtin_args()
      return mk("va_copy", ty_void(), [a[0], a[1]])
    }
    "__builtin_expect" | "__builtin_expect_with_probability" => {
      let a = self.builtin_args()
      return new_cast(a[0], ty_long())
    }
    "__builtin_assume_aligned" => {
      let a = self.builtin_args()
      return a[0]
    }
    "__builtin_constant_p" => {
      let a = self.builtin_args()
      let c = match ev(a[0], false) {
        Some((_, None)) => 1L
        _ => 0L
      }
      return new_num(c, tok)
    }
    "__builtin_unreachable" | "__builtin_trap" | "__builtin_abort" => {
      let _ = self.builtin_args()
      return mk(name.view(start_offset=10).to_string(), ty_void(), [])
    }
    "__builtin_bswap16" | "__builtin_bswap32" | "__builtin_bswap64" => {
      let a = self.builtin_args()
      let ty = match name {
        "__builtin_bswap16" => ty_ushort()
        "__builtin_bswap32" => ty_uint()
        _ => ty_ulong()
      }
      return mk("bswap", ty, [new_cast(a[0], ty)])
    }
    "__builtin_clz"
    | "__builtin_ctz"
    | "__builtin_popcount"
    | "__builtin_parity"
    | "__builtin_ffs"
    | "__builtin_clrsb" => {
      let a = self.builtin_args()
      return mk(name.view(start_offset=10).to_string(), ty_int(), [
        new_cast(a[0], ty_uint()),
      ])
    }
    "__builtin_clzl"
    | "__builtin_ctzl"
    | "__builtin_popcountl"
    | "__builtin_parityl"
    | "__builtin_ffsl"
    | "__builtin_clzll"
    | "__builtin_ctzll"
    | "__builtin_popcountll"
    | "__builtin_parityll"
    | "__builtin_ffsll" => {
      let a = self.builtin_args()
      let mut b = name.view(start_offset=10).to_string()
      while b.has_suffix("l") {
        b = b.view(end_offset=b.length() - 1).to_string()
      }
      return mk(b, ty_int(), [new_cast(a[0], ty_ulong())])
    }
    "__builtin_alloca" => {
      let a = self.builtin_args()
      return mk("alloca", pointer_to(ty_void()), [new_cast(a[0], ty_ulong())])
    }
    "__builtin_frame_address" | "__builtin_return_address" => {
      let a = self.builtin_args()
      return mk(name.view(start_offset=10).to_string(), pointer_to(ty_void()), [
        new_cast(a[0], ty_int()),
      ])
    }
    "__builtin_prefetch" => {
      let a = self.builtin_args()
      return mk("prefetch", ty_void(), [a[0]])
    }
    "__builtin_object_size" => {
      let _ = self.builtin_args()
      return new_ulong(-1L, tok)
    }
    "__builtin_huge_val" | "__builtin_inf" => {
      let _ = self.builtin_args()
      let n = new_node(NNum, tok)
      n.fval = 1.0 / 0.0
      n.ty = Some(ty_double())
      return n
    }
    "__builtin_huge_valf" | "__builtin_inff" => {
      let _ = self.builtin_args()
      let n = new_node(NNum, tok)
      n.fval = 1.0 / 0.0
      n.ty = Some(ty_float())
      return n
    }
    "__builtin_huge_vall" | "__builtin_infl" => {
      let _ = self.builtin_args()
      let n = new_node(NNum, tok)
      n.fval = 1.0 / 0.0
      n.ty = Some(ty_ldouble())
      return n
    }
    "__builtin_nan" | "__builtin_nanf" | "__builtin_nanl" => {
      let _ = self.builtin_args()
      let n = new_node(NNum, tok)
      n.fval = 0.0 / 0.0
      n.ty = Some(
        if name == "__builtin_nanf" {
          ty_float()
        } else if name == "__builtin_nanl" {
          ty_ldouble()
        } else {
          ty_double()
        },
      )
      return n
    }
    "__sync_synchronize" | "__atomic_thread_fence" | "__atomic_signal_fence" => {
      let _ = self.builtin_args()
      return mk("fence", ty_void(), [])
    }
    "__sync_bool_compare_and_swap" | "__sync_val_compare_and_swap" => {
      let a = self.builtin_args()
      let ety = a[0].t().elem()
      let ty = if name == "__sync_bool_compare_and_swap" {
        ty_int()
      } else {
        ety
      }
      return mk(name.view(start_offset=7).to_string(), ty, [
        a[0],
        new_cast(a[1], ety),
        new_cast(a[2], ety),
      ])
    }
    "__sync_lock_release" => {
      let a = self.builtin_args()
      return mk("atomic_store", ty_void(), [
        a[0],
        new_cast(new_num(0L, tok), a[0].t().elem()),
      ])
    }
    "__atomic_load_n" => {
      let a = self.builtin_args()
      return mk("atomic_load", a[0].t().elem(), [a[0]])
    }
    "__atomic_store_n" => {
      let a = self.builtin_args()
      return mk("atomic_store", ty_void(), [
        a[0],
        new_cast(a[1], a[0].t().elem()),
      ])
    }
    "__atomic_exchange_n" => {
      let a = self.builtin_args()
      return mk("rmw:xchg:old", a[0].t().elem(), [
        a[0],
        new_cast(a[1], a[0].t().elem()),
      ])
    }
    "__atomic_compare_exchange_n" => {
      let a = self.builtin_args()
      let ety = a[0].t().elem()
      return mk("atomic_cmpxchg_n", ty_bool(), [a[0], a[1], new_cast(a[2], ety)])
    }
    "__atomic_test_and_set" => {
      let a = self.builtin_args()
      let p = new_cast(a[0], pointer_to(ty_uchar()))
      return mk("rmw:xchg:old", ty_uchar(), [p, new_cast(new_num(1L, tok), ty_uchar())])
      |> new_cast(ty_bool())
    }
    "__atomic_clear" => {
      let a = self.builtin_args()
      let p = new_cast(a[0], pointer_to(ty_uchar()))
      return mk("atomic_store", ty_void(), [p, new_cast(new_num(0L, tok), ty_uchar())])
    }
    "__builtin_unwind_init" => {
      let _ = self.builtin_args()
      return mk("unwind_init", ty_void(), [])
    }
    "__builtin_add_overflow"
    | "__builtin_sub_overflow"
    | "__builtin_mul_overflow" => {
      let a = self.builtin_args()
      let op = name.view(start_offset=10, end_offset=13).to_string()
      return mk("overflow:" + op, ty_bool(), [a[0], a[1], a[2]])
    }
    _ => ()
  }
  // __builtin_{s,u}{add,sub,mul}{,l,ll}_overflow: typed forms of the above
  if name.has_prefix("__builtin_") && name.has_suffix("_overflow") {
    let core = name.view(start_offset=10, end_offset=name.length() - 9).to_string()
    if core.length() >= 4 && (core.has_prefix("s") || core.has_prefix("u")) {
      let op = core.view(start_offset=1, end_offset=4).to_string()
      let suf = core.view(start_offset=4).to_string()
      if (op == "add" || op == "sub" || op == "mul") &&
        (suf == "" || suf == "l" || suf == "ll") {
        let uns = core.has_prefix("u")
        let ty = match (uns, suf) {
          (false, "") => ty_int()
          (true, "") => ty_uint()
          (false, _) => ty_long()
          (true, _) => ty_ulong()
        }
        let a = self.builtin_args()
        return mk("overflow:" + op, ty_bool(), [
          new_cast(a[0], ty),
          new_cast(a[1], ty),
          new_cast(a[2], pointer_to(ty)),
        ])
      }
    }
  }
  // __sync_fetch_and_OP / __sync_OP_and_fetch / __atomic_fetch_OP / __atomic_OP_fetch
  let ops = [
    ("add", "add"),
    ("sub", "sub"),
    ("or", "or"),
    ("and", "and"),
    ("xor", "xor"),
    ("nand", "nand"),
  ]
  for o in ops {
    let (cop, lop) = o
    let old_forms = ["__sync_fetch_and_" + cop, "__atomic_fetch_" + cop]
    let new_forms = [
      "__sync_" + cop + "_and_fetch",
      "__atomic_" + cop + "_fetch",
    ]
    for f in old_forms {
      if name == f {
        let a = self.builtin_args()
        return mk("rmw:" + lop + ":old", a[0].t().elem(), [
          a[0],
          new_cast(a[1], a[0].t().elem()),
        ])
      }
    }
    for f in new_forms {
      if name == f {
        let a = self.builtin_args()
        return mk("rmw:" + lop + ":new", a[0].t().elem(), [
          a[0],
          new_cast(a[1], a[0].t().elem()),
        ])
      }
    }
  }
  if name == "__sync_lock_test_and_set" {
    let a = self.builtin_args()
    return mk("rmw:xchg:old", a[0].t().elem(), [
      a[0],
      new_cast(a[1], a[0].t().elem()),
    ])
  }
  // __builtin_foo -> foo (libc function), declared implicitly if needed
  if name.has_prefix("__builtin_") {
    let plain = name.view(start_offset=10).to_string()
    match self.find_var(plain) {
      Some(sc) =>
        match sc.obj {
          Some(v) => return new_var_node(v, tok)
          None => ()
        }
      None => ()
    }
    let fty = func_type(builtin_libc_ret(plain))
    fty.has_proto = false
    let v = self.declare_global(plain, fty, tok, new_attr(), "")
    v.is_function = true
    return new_var_node(v, tok)
  }
  error_tok(tok, "unsupported builtin '\{name}'")
  new_num(0L, tok)
}

///|
fn builtin_libc_ret(name : String) -> CType {
  match name {
    "memcpy"
    | "memmove"
    | "memset"
    | "strcpy"
    | "strncpy"
    | "strcat"
    | "strchr"
    | "strrchr"
    | "strstr"
    | "malloc"
    | "calloc"
    | "realloc"
    | "stpcpy" => pointer_to(ty_void())
    "strlen" => ty_ulong()
    "fabs" | "sqrt" | "floor" | "ceil" | "copysign" | "log" | "exp" | "pow" =>
      ty_double()
    "fabsf" | "sqrtf" | "copysignf" => ty_float()
    _ => ty_int()
  }
}
