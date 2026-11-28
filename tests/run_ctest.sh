#!/usr/bin/env bash
# Differential test: every ctest/ and ctest2/ program compiled by limitc and by
# gcc must print the same output and exit code.
root="$(cd "$(dirname "$0")/.." && pwd)"
L="$(sh "$(cd "$(dirname "$0")/.." && pwd)/scripts/limitc-path.sh")"
out="${TMPDIR:-/tmp}/limitc-ctest${LC_TARGET:+-$LC_TARGET}"
mkdir -p "$out"
# LC_TARGET=aarch64-linux-gnu: cross-compile with limitc --target and with
# aarch64-linux-gnu-gcc, run both under qemu-user (tests/aarch64/env.sh)
CC_REF=gcc; RUN=; TFLAG=
if [ -n "${LC_TARGET:-}" ]; then
  . "$root/tests/aarch64/env.sh"
  CC_REF="$LC_TARGET-gcc"; RUN="$A64_RUN"; TFLAG="--target=$LC_TARGET"
  # dsa_graph_prim reads an uninitialized local (min_index) when the graph is
  # disconnected; it crashes under aarch64 gcc -O2 too (ASan confirms), so its
  # output is not a property of the compiler.
  SKIP=" ctest2_dsa_graph_prim "
fi
pass=0; fail=0; failed=()
for f in "$root"/ctest/*.c "$root"/ctest2/*.c; do
  n=$(basename "$(dirname "$f")")_$(basename "$f" .c)
  case "${SKIP:-}" in *" $n "*) continue;; esac
  rt=""
  [ -f "$root/runtime.c" ] && grep -q "runtime\|print_int\|printi" "$f" 2>/dev/null && rt="$root/runtime.c"
  if ! $CC_REF -w -O0 "$f" $rt -o "$out/$n.gcc" -lm >/dev/null 2>&1; then continue; fi
  exp=$(timeout 30 $RUN "$out/$n.gcc" 2>&1; echo "rc=$?")
  if timeout 60 "$L" $TFLAG $LIMITC_FLAGS "$f" $rt -o "$out/$n" >"$out/$n.log" 2>&1; then
    got=$(timeout 30 $RUN "$out/$n" 2>&1; echo "rc=$?")
    if [ "$exp" == "$got" ]; then pass=$((pass+1)); continue; fi
    echo "--- expected" >>"$out/$n.log"; echo "$exp" >>"$out/$n.log"; echo "--- got" >>"$out/$n.log"; echo "$got" >>"$out/$n.log"
  fi
  fail=$((fail+1)); failed+=("$n")
done
echo "ctest${LC_TARGET:+ $LC_TARGET} (diff vs $CC_REF): pass=$pass fail=$fail"
[ ${#failed[@]} -gt 0 ] && echo "failed: ${failed[*]}"
exit 0
