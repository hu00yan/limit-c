#!/usr/bin/env bash
# Runs chibicc's test suite through limitc (common helper compiled by gcc).
root="$(cd "$(dirname "$0")/.." && pwd)"
L="$(sh "$(cd "$(dirname "$0")/.." && pwd)/scripts/limitc-path.sh")"
T="$root/chibicc/test"
out="${TMPDIR:-/tmp}/limitc-chibicc"
mkdir -p "$out"
gcc -c -x c "$T/common" -o "$out/common.o" -w
pass=0; fail=0; failed=()
for f in "$T"/*.c; do
  n=$(basename "$f" .c)
  extra=""
  case "$n" in
    commonsym) extra="-fcommon";;
  esac
  if (cd "$root/chibicc" && timeout 60 "$L" $extra -I"$T" "test/$n.c" "$out/common.o" -o "$out/$n" -pthread) >"$out/$n.log" 2>&1 \
     && (cd "$root/chibicc" && timeout 30 "$out/$n") >>"$out/$n.log" 2>&1; then
    pass=$((pass+1))
  else
    fail=$((fail+1)); failed+=("$n")
  fi
done
echo "chibicc tests: pass=$pass fail=$fail"
[ ${#failed[@]} -gt 0 ] && echo "failed: ${failed[*]}"
exit 0
