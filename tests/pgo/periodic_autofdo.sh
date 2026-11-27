#!/bin/bash
# Periodic recompile with sampled production profiles (AutoFDO, no LBR needed):
#   1. ship a binary built with -g (line tables; codegen unchanged)
#   2. record the production workload with `perf record -e cpu-clock`
#   3. limitc --perf2prof BIN perf.data -o app.prof
#   4. rebuild with -fprofile-sample-use=app.prof (or [opt] pgo-profile = "app.prof")
#   repeat 2-4 on a schedule (cron / CI), keeping the newest profile in the repo.
# Demo on a small C program; asserts the pipeline runs and output is unchanged.
set -e
R=$(cd "$(dirname "$0")/../.." && pwd); L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")
T=$(mktemp -d); cd $T
cat > app.c <<'C'
#include <stdio.h>
#include <stdlib.h>
static int classify(int x) { if (x % 97 == 0) return 3; if (x & 1) return 1; return 2; }
int main(int argc, char **argv) { long n = argc > 1 ? atol(argv[1]) : 30000000, s = 0;
  for (long i = 0; i < n; i++) s += classify((int)(i * 2654435761u >> 7));
  printf("%ld\n", s); return 0; }
C
"$L" -O2 -g app.c -o app
if ! command -v perf >/dev/null; then echo "perf not available: use -fprofile-generate/-fprofile-use instead"; exit 0; fi
perf record -q -e cpu-clock -F 4999 -o perf.data -- ./app >/dev/null 2>&1
"$L" --perf2prof ./app perf.data -o app.prof
grep -q "^main:" app.prof || grep -q "classify" app.prof
"$L" -O2 -fprofile-sample-use=app.prof app.c -o app2
[ "$(./app)" = "$(./app2)" ] && echo "autofdo periodic: PASS ($(wc -l < app.prof) profile lines)"
rm -rf $T
