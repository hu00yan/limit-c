// D side of tests/langs: extern(C) functions using druntime (GC) and Phobos.
module dlib;
import std.algorithm : sort, sum;
import std.format : format;
import core.stdc.string : strlen;
extern (C) long c_square(long x);
extern (C) ulong d_mix(ulong x) { return ((x * 0x9E3779B97F4A7C15UL) << 17 | (x * 0x9E3779B97F4A7C15UL) >> 47) ^ (x >> 3); }
extern (C) long d_calls_c(long x) { return c_square(x) + 1; }
extern (C) size_t d_describe(int* p, size_t n, char* out_, size_t cap) {
    auto a = p[0 .. n].dup;   // GC allocation: needs druntime
    a.sort();
    string s = format("sorted=%s sum=%d", a, a.sum);
    auto m = s.length < cap - 1 ? s.length : cap - 1;
    out_[0 .. m] = s[0 .. m];
    out_[m] = 0;
    return m;
}
