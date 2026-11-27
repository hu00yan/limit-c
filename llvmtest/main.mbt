///|
fn main {
  let ir =
    #|define i32 @add(i32 %a, i32 %b) {
    #|  %s = add i32 %a, %b
    #|  ret i32 %s
    #|}
  try {
    let ctx = @llvm.Context::new()
    let m = ctx.parse_ir(ir, "t.ll")
    let tm = @llvm.TargetMachine::host()
    m.set_target(tm)
    m.verify()
    m.run_passes("default<O2>", tm)
    m.emit_object(tm, "/tmp/t.o")
    println("ok")
  } catch {
    e => println("error: \{e}")
  }
}
