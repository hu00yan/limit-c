#!/bin/bash
# superopt / mlgo / closed-world end-to-end: output must match gcc.
set -e
R=$(cd "$(dirname "$0")/../.." && pwd); L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")
T=$(mktemp -d); cd "$R/tests/opt"; fail=0
gcc -O2 superopt_cases.c superopt_main.c -o $T/g
$L -v --superopt superopt_cases.c superopt_main.c -o $T/l 2>$T/log
grep -q "rewrites=[1-9]" $T/log || { echo "superopt: no rewrites"; fail=1; }
[ "$($T/g)" = "$($T/l)" ] && echo "superopt: PASS ($(grep -o 'rewrites=[0-9]*' $T/log))" || { echo "superopt: FAIL"; fail=1; }
gcc -O2 mlgo_cw.c -o $T/g2
$L -v --mlgo --closed-world mlgo_cw.c -o $T/l2 2>$T/log2
[ "$($T/g2)" = "$($T/l2)" ] && echo "mlgo+closed-world: PASS ($(grep -o 'mlgo: .*' $T/log2))" || { echo "mlgo: FAIL"; fail=1; }
rm -rf $T; exit $fail
