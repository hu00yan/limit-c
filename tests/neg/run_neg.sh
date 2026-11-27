#!/usr/bin/env bash
# Invalid programs must be rejected, as gcc rejects them; ok_*.c must compile
# and run like gcc's build.
here="$(cd "$(dirname "$0")" && pwd)"
L="$(sh "$here/../../scripts/limitc-path.sh")"
out="${TMPDIR:-/tmp}/limitc-neg"; mkdir -p "$out"; pass=0; fail=0
for f in "$here"/*.c; do
  n=$(basename "$f" .c)
  case $n in
  ok_*)
    gcc -w "$f" -o "$out/$n.gcc"; "$out/$n.gcc"; e=$?
    if "$L" -O2 "$f" -o "$out/$n" 2>"$out/$n.log"; then "$out/$n"; g=$?; else g=compile-error; fi
    [ "$e" = "$g" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL $n: gcc rc=$e limitc $g"; } ;;
  *)
    gcc -w -c "$f" -o /dev/null 2>/dev/null && { echo "FAIL $n: gcc accepts it, test is wrong"; fail=$((fail+1)); continue; }
    if "$L" -c "$f" -o "$out/$n.o" 2>"$out/$n.log"; then fail=$((fail+1)); echo "FAIL $n: accepted"; else pass=$((pass+1)); fi ;;
  esac
done
echo "neg: pass=$pass fail=$fail"; [ $fail = 0 ]
