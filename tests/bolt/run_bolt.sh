#!/bin/bash
# Post-link BOLT driven by limitc flags: --bolt-train="CMD with {} = binary".
set -e
R=$(cd "$(dirname "$0")/../.." && pwd); L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")
command -v llvm-bolt >/dev/null || [ -x /usr/lib/llvm-19/bin/llvm-bolt ] || { echo "llvm-bolt missing: skip"; exit 0; }
T=$(mktemp -d); cd $T
cat > app.c <<'C'
#include <stdio.h>
static int f(int x) { switch (x & 7) { case 0: return x * 3; case 1: return x - 1; case 5: return x ^ 9; default: return x; } }
int main(int argc, char **argv) { long s = 0; for (int i = 0; i < 30000000; i++) s += f(i * argc); printf("%ld\n", s); return 0; }
C
"$L" -O2 app.c -o plain
"$L" -O2 app.c -o bolted --bolt-train="{}"
[ "$(./plain)" = "$(./bolted)" ] && readelf -S bolted | grep -q "\.bolt\|bolt" && echo "bolt: PASS"
rm -rf $T
