// Zig side of tests/langs: exported C ABI functions using std (sort, print).
const std = @import("std");
export fn zig_mix(x: u64) u64 {
    return std.math.rotl(u64, x *% 0x9E3779B97F4A7C15, 17) ^ (x >> 3);
}
extern fn c_square(x: i64) i64;
export fn zig_calls_c(x: i64) i64 {
    return c_square(x) + 1;
}
export fn zig_sort_sum(p: [*]i32, n: usize) i64 {
    const s = p[0..n];
    std.mem.sort(i32, s, {}, std.sort.asc(i32));
    var t: i64 = 0;
    for (s, 0..) |v, i| t += @as(i64, v) * @as(i64, @intCast(i + 1));
    std.debug.print("zig sorted {d} items, first {d}\n", .{ n, s[0] });
    return t;
}
