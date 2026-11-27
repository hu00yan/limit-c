#!/bin/bash
# Instrumented PGO round trip + profile-file key.
set -e
R=$(cd "$(dirname "$0")/../.." && pwd); L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")
T=$(mktemp -d); cd $T
cat > app.c <<'C'
#include <stdio.h>
static int hot(int x) { return x % 7 == 0 ? x / 7 : x * 3 + 1; }
int main(void) { long s = 0; for (int i = 0; i < 20000000; i++) s += hot(i); printf("%ld\n", s); return 0; }
C
"$L" -O2 -fprofile-generate=$T/prof app.c -o gen && ./gen >/dev/null && ls $T/prof/*.profraw >/dev/null
"$L" -O2 -fprofile-use=$T/prof app.c -o use
printf '[opt]\nlevel = 2\npgo-profile = "%s"\n' "$T/prof/default.profdata" > p.toml
"$L" --profile p.toml app.c -o use2
"$L" -O2 --emit-llvm -S -fprofile-use=$T/prof/default.profdata app.c -o app.ll
grep -q "function_entry_count" app.ll && grep -q "ProfileSummary" app.ll
[ "$(./gen)" = "$(./use)" ] && [ "$(./use)" = "$(./use2)" ] && echo "pgo: PASS"
rm -rf $T
