// Rust part of the C/Rust/C++ test: exported C ABI functions that use std
// (collections, formatting, iterators, catch_unwind) and call back into C.
use std::collections::BTreeMap;

#[no_mangle]
pub extern "C" fn rs_mix(x: u64) -> u64 {
    x.wrapping_mul(0x9E37_79B9_7F4A_7C15).rotate_left(17) ^ (x >> 3)
}

extern "C" {
    fn c_square(x: i64) -> i64;
    fn cxx_median(xs: *const i32, n: usize) -> i32;
}

#[no_mangle]
pub extern "C" fn rs_calls_c(x: i64) -> i64 {
    unsafe { c_square(x) + 1 }
}

#[repr(C)]
pub struct Pair {
    pub a: i32,
    pub b: f64,
}

#[no_mangle]
pub extern "C" fn rs_pair(p: Pair, k: i32) -> Pair {
    Pair { a: p.a * k, b: p.b / k as f64 }
}

#[no_mangle]
pub extern "C" fn rs_word_stats(text: *const u8, len: usize, out: *mut u8, cap: usize) -> usize {
    let s = unsafe { std::slice::from_raw_parts(text, len) };
    let s = std::str::from_utf8(s).unwrap_or("");
    let mut m: BTreeMap<&str, u32> = BTreeMap::new();
    for w in s.split_whitespace() {
        *m.entry(w).or_insert(0) += 1;
    }
    let mut v: Vec<i32> = m.values().map(|&c| c as i32).collect();
    let med = unsafe { cxx_median(v.as_mut_ptr(), v.len()) };
    let r = format!("{} distinct, top={:?}, median={}", m.len(), m.iter().max_by_key(|(k, c)| (**c, std::cmp::Reverse(**k))).map(|(k, _)| *k).unwrap_or(""), med);
    let n = r.len().min(cap.saturating_sub(1));
    unsafe {
        std::ptr::copy_nonoverlapping(r.as_ptr(), out, n);
        *out.add(n) = 0;
    }
    n
}

#[no_mangle]
pub extern "C" fn rs_checked_div(a: i32, b: i32) -> i32 {
    // a panic inside Rust is caught inside Rust; C sees -1
    std::panic::catch_unwind(|| {
        if b == 0 {
            panic!("division by zero");
        }
        a / b
    })
    .unwrap_or(-1)
}

#[no_mangle]
pub extern "C" fn rs_sum_sq(xs: *const f64, n: usize) -> f64 {
    let s = unsafe { std::slice::from_raw_parts(xs, n) };
    s.iter().map(|x| x * x).sum()
}
