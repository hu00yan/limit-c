#!/usr/bin/env bash
# Differential test: every ctest/ and ctest2/ program compiled by limitc and by
# gcc must print the same output and exit code.
root="$(cd "$(dirname "$0")/.." && pwd)"
L="$(sh "$(cd "$(dirname "$0")/.." && pwd)/scripts/limitc-path.sh")"
out="${TMPDIR:-/tmp}/limitc-ctest"
mkdir -p "$out"
pass=0; fail=0; failed=()
for f in "$root"/ctest/*.c "$root"/ctest2/*.c; do
  n=$(basename "$(dirname "$f")")_$(basename "$f" .c)
  rt=""
  [ -f "$root/runtime.c" ] && grep -q "runtime\|print_int\|printi" "$f" 2>/dev/null && rt="$root/runtime.c"
  if ! gcc -w -O0 "$f" $rt -o "$out/$n.gcc" -lm >/dev/null 2>&1; then continue; fi
  exp=$(timeout 10 "$out/$n.gcc" 2>&1; echo "rc=$?")
  if timeout 60 "$L" $LIMITC_FLAGS "$f" $rt -o "$out/$n" >"$out/$n.log" 2>&1; then
    got=$(timeout 10 "$out/$n" 2>&1; echo "rc=$?")
    if [ "$exp" == "$got" ]; then pass=$((pass+1)); continue; fi
    echo "--- expected" >>"$out/$n.log"; echo "$exp" >>"$out/$n.log"; echo "--- got" >>"$out/$n.log"; echo "$got" >>"$out/$n.log"
  fi
  fail=$((fail+1)); failed+=("$n")
done
echo "ctest (diff vs gcc): pass=$pass fail=$fail"
[ ${#failed[@]} -gt 0 ] && echo "failed: ${failed[*]}"
exit 0
