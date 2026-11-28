// Vala -> C (GLib/GObject) -> limitc.
int collatz_len(int64 n) {
    int c = 1;
    while (n != 1) { n = n % 2 == 0 ? n / 2 : 3 * n + 1; c++; }
    return c;
}
int main(string[] args) {
    int best = 0; int64 arg = 0;
    for (int64 i = 1; i < 300000; i++) {
        int l = collatz_len(i);
        if (l > best) { best = l; arg = i; }
    }
    var list = new GLib.List<string>();
    foreach (var w in "vala generates c for limitc".split(" ")) list.append(w);
    list.sort(GLib.strcmp);
    var sb = new GLib.StringBuilder();
    foreach (var s in list) sb.append(s + ",");
    var map = new GLib.HashTable<string, int>(str_hash, str_equal);
    for (int i = 0; i < 200000; i++) map.insert("k%d".printf(i % 5000), i);
    stdout.printf("%lld %d %s %u %d\n", arg, best, sb.str, map.size(), map.get("k42"));
    return 0;
}
