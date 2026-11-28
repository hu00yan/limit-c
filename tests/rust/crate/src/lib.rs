//! A small crate with dependencies, called from C (tests/rust/run_rust.sh).
use smallvec::SmallVec;

#[no_mangle]
pub extern "C" fn demo_crc(p: *const u8, n: usize) -> u32 {
    let s = unsafe { std::slice::from_raw_parts(p, n) };
    crc32fast::hash(s)
}

/// Writes the decimal digits of every value, comma separated, into out.
#[no_mangle]
pub extern "C" fn demo_join(xs: *const i64, n: usize, out: *mut u8, cap: usize) -> usize {
    let xs = unsafe { std::slice::from_raw_parts(xs, n) };
    let mut buf: SmallVec<[u8; 64]> = SmallVec::new();
    let mut f = itoa::Buffer::new();
    for (i, x) in xs.iter().enumerate() {
        if i > 0 {
            buf.push(b',');
        }
        buf.extend_from_slice(f.format(*x).as_bytes());
    }
    let m = buf.len().min(cap.saturating_sub(1));
    unsafe {
        std::ptr::copy_nonoverlapping(buf.as_ptr(), out, m);
        *out.add(m) = 0;
    }
    m
}

extern "C" {
    fn c_weight(x: u32) -> u32;
}

#[no_mangle]
pub extern "C" fn demo_weighted(seed: u32, rounds: u32) -> u64 {
    let mut s = seed;
    let mut acc = 0u64;
    for _ in 0..rounds {
        s = s.wrapping_mul(1664525).wrapping_add(1013904223);
        acc += unsafe { c_weight(s) } as u64;
    }
    acc
}
