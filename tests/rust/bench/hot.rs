// Small Rust functions called per element from C hot loops, and a Rust loop
// calling a small C function per element.
#[no_mangle]
pub extern "C" fn rs_scale(x: f32) -> f32 {
    x * 1.5 + 0.25
}
#[no_mangle]
pub extern "C" fn rs_clamp(x: i32, lo: i32, hi: i32) -> i32 {
    x.max(lo).min(hi)
}
extern "C" {
    fn c_score(x: u32) -> u32;
}
#[no_mangle]
pub extern "C" fn rs_total(xs: *const u32, n: usize) -> u64 {
    let s = unsafe { std::slice::from_raw_parts(xs, n) };
    s.iter().map(|&x| unsafe { c_score(x) } as u64).sum()
}
