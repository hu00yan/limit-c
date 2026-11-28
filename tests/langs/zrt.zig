// Needs Zig compiler_rt helpers libgcc lacks: i128 overflow multiply (__muloti4), u256 division (__udivei4), f128 sqrt (sqrtq).
const std = @import("std");
export fn zmul(a: i64, b: i64) i64 {
    const x: i128 = @as(i128, a) * 0x1234567890abcdef;
    const r = @mulWithOverflow(x, @as(i128, b));
    const big: u256 = @as(u256, @intCast(@as(u128, @bitCast(r[0])))) * 77777777777;
    const q = big / 12345678901;
    const f: f128 = @floatFromInt(a);
    return @as(i64, @truncate(r[0])) +% @as(i64, @truncate(@as(i256, @intCast(q)))) +% @as(i64, r[1]) +% @as(i64, @intFromFloat(@sqrt(f)));
}
