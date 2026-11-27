///|
test "perf script + nm + symbolizer -> sample profile" {
  let ps =
    #|     55b2aaa9c7a3 luaV_execute+0xb43 (/tmp/lt/lua_g)
    #|     55b2aaa9c7a3 luaV_execute+0xb43 (/tmp/lt/lua_g)
    #|     55b2aaa9e1a3 luaV_execute+0x10 (/tmp/lt/lua_g)
    #|     7f48a2d62312 realloc+0x2 (/usr/lib/x86_64-linux-gnu/libc.so.6)
  let s = @autofdo.parse_perf_script(ps, "/tmp/lt/lua_g")
  assert_eq(s.length(), 3)
  let syms = @autofdo.parse_nm("0000000000001000 t luaV_execute\n")
  let counts = @autofdo.addresses(s, syms)
  assert_eq(counts.get(0x1b43L), Some(2))
  let js =
    #|{"Address":"0x1b43","Symbol":[{"Discriminator":0,"FunctionName":"get","Line":41,"StartLine":40},{"Discriminator":0,"FunctionName":"luaV_execute","Line":1298,"StartLine":1152}]}
    #|{"Address":"0x1010","Symbol":[{"Discriminator":0,"FunctionName":"luaV_execute","Line":1153,"StartLine":1152}]}
  let p = @autofdo.to_text(@autofdo.build(js, counts))
  inspect(
    p,
    content=(
      #|luaV_execute:3:0
      #| 1: 1
      #| 146: get:2
      #|  1: 2
      #|
    ),
  )
}
