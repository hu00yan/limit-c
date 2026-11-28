// Swift side of tests/langs: @_cdecl exports using the Swift runtime
// (arrays, closures, String, print), and a call into C through a header.
@_cdecl("sw_mix")
public func sw_mix(_ x: UInt64) -> UInt64 {
    var h = (x ^ (x >> 31)) &* 0x9E3779B97F4A7C15
    h ^= h >> 29
    return h
}

@_cdecl("sw_calls_c")
public func sw_calls_c(_ x: Int) -> Int {
    return c_square(x) + 1
}

@_cdecl("sw_describe")
public func sw_describe(_ n: Int32) -> Int32 {
    let a = (0..<Int(n)).map { $0 * 7 % 11 }.sorted()
    let words = ["swift", "c", "limitc"].sorted().joined(separator: ",")
    print("swift sorted:", Array(a.prefix(4)), words)
    return Int32(a.reduce(0, +))
}
