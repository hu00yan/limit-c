#!/bin/bash
# Restricted-mode extension rules: off by default, warn, error; exact counts.
set -e
H=$(cd "$(dirname "$0")" && pwd); R=$(cd "$H/../.." && pwd)
L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")
T=$(mktemp -d); cd $T; ok=1
RULES="no-recursion no-function-pointers no-volatile-setjmp no-varargs no-global-writes"
# off (default): ext.c compiles cleanly (it is legal restricted code otherwise)
"$L" -O2 -c $H/ext.c -o off.o 2> off.log || { echo "default build failed"; cat off.log; ok=0; }
grep -q "restricted/no-recursion" off.log && { echo "rule active by default"; ok=0; }
# warn: compiles, every rule reported
{ echo "[rules]"; for r in $RULES; do echo "$r = \"warn\""; done; } > warn.toml
"$L" -O2 -c --profile warn.toml $H/ext.c -o warn.o 2> warn.log || { echo "warn level failed the build"; cat warn.log; ok=0; }
check() { # rule expected-count log
  n=$(grep -c "\[restricted/$1\]" $3 || true)
  [ "$n" = "$2" ] || { echo "$1: expected $2 diagnostics, got $n"; grep "restricted/$1" $3; ok=0; }
}
check no-recursion 3 warn.log; check no-function-pointers 2 warn.log
check no-volatile-setjmp 2 warn.log; check no-varargs 1 warn.log; check no-global-writes 2 warn.log
grep -q "warning: \[restricted/no-recursion\]" warn.log || { echo "not reported as warning"; ok=0; }
grep -E "clean|unrestricted_rec|'main'" warn.log && { echo "false positive"; ok=0; }
# error: one rule at error level fails the build
printf '[rules]\nno-varargs = "error"\n' > err.toml
if "$L" -O2 -c --profile err.toml $H/ext.c -o err.o 2> err.log; then echo "error level did not fail"; ok=0; fi
grep -q "error: \[restricted/no-varargs\] variadic function definition in restricted function 'sum'" err.log || { echo "bad error text"; cat err.log; ok=0; }
# clean restricted code passes every rule at error level
sed -n '/^int clean/,/^}/p' $H/ext.c > c2.c
{ echo '#include <stddef.h>'; echo 'const int table[4] = {1, 2, 3, 4};'; echo 'static int helper(int x) { return x + table[x & 3]; }'; echo '#pragma limitc restricted'; cat c2.c; } > clean.c
{ echo "[rules]"; for r in $RULES; do echo "$r = \"error\""; done; } > all.toml
"$L" -O2 -c --profile all.toml clean.c -o clean.o 2> clean.log || { echo "clean code rejected"; cat clean.log; ok=0; }
[ $ok = 1 ] && echo "restricted ext: PASS" || { echo "restricted ext: FAIL"; cat warn.log; exit 1; }
