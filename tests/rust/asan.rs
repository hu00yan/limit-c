// Heap overflow inside Rust code: the merged module is instrumented by
// limitc's ASan pass, so it is caught in the Rust frame.
#[no_mangle]
pub extern "C" fn rs_read_past(n: usize) -> i32 {
    let v: Vec<i32> = (0..n as i32).collect();
    let p = v.as_ptr();
    unsafe { *p.add(n) } // one past the end
}
