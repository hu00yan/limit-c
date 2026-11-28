#!/bin/bash
# Each sanitizer must catch its planted bug and stay silent on clean.c.
R=$(cd "$(dirname "$0")/../.." && pwd); L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")
T=$(mktemp -d); cd "$R/tests/san"; pass=0; fail=0
# LC_TARGET=aarch64-linux-gnu: cross-compile, run under qemu-user (needs the
# aarch64 compiler-rt, e.g. LIMITC_RT=<extracted libclang-rt-19-dev:arm64>)
RUN=; TFLAG=
if [ -n "${LC_TARGET:-}" ]; then . "$R/tests/aarch64/env.sh"; RUN="$A64_RUN"; TFLAG="--target=$LC_TARGET"; fi
# Under qemu-user, LSan cannot run (ptrace-like), and TSan/MSan cannot map
# their shadow (qemu gives a 47-bit VA; clang-built binaries fail the same
# way), so those are checked as build+link only there.
[ -n "$RUN" ] && export ASAN_OPTIONS=detect_leaks=0
built=0
check() { # name flags src pattern
  if [ -n "$RUN" ] && [[ $2 == *thread* || $2 == *memory* ]]; then
    if "$L" $TFLAG $2 "$3" -o "$T/$1" 2>"$T/$1.clog" && [ -x "$T/$1" ]; then built=$((built+1)); echo "BUILT $1 (not runnable under qemu-user)"; else fail=$((fail+1)); echo "FAIL $1"; head -5 "$T/$1.clog"; fi
    return
  fi
  if "$L" $TFLAG $2 "$3" -o "$T/$1" 2>"$T/$1.clog"; then
    $RUN "$T/$1" >"$T/$1.out" 2>&1
    if grep -qE "$4" "$T/$1.out"; then pass=$((pass+1)); echo "PASS $1"; return; fi
  fi
  fail=$((fail+1)); echo "FAIL $1"; head -5 "$T/$1.clog" "$T/$1.out"
}
check asan_heap  -fsanitize=address   asan_heap.c   "heap-buffer-overflow.*|asan_heap.c:5"
check asan_uaf   -fsanitize=address   asan_uaf.c    "heap-use-after-free"
check asan_stack -fsanitize=address   asan_stack.c  "stack-buffer-overflow"
check tsan_race  -fsanitize=thread    tsan_race.c   "ThreadSanitizer: data race"
check msan       -fsanitize=memory    msan_uninit.c "use-of-uninitialized-value"
check ub_add     -fsanitize=undefined ubsan_ops.c   "ubsan_ops.c:6:.*2147483647 \+ 1 cannot be represented in type 'int'"
check ub_div     -fsanitize=undefined ubsan_ops.c   "ubsan_ops.c:8:.*division by zero"
check ub_shift   -fsanitize=undefined ubsan_ops.c   "shift exponent 32 is too large"
check ub_mul     -fsanitize=undefined ubsan_ops.c   "9223372036854775807 \* 2 cannot be represented in type 'long'"
check asan_ub    -fsanitize=address,undefined asan_heap.c "heap-buffer-overflow"
for s in address thread memory undefined; do
  check clean_$s -fsanitize=$s clean.c "^1240 2000$"
  if [ -f "$T/clean_$s.out" ] && grep -qE "Sanitizer|runtime error" "$T/clean_$s.out"; then echo "FAIL clean_$s: false positive"; fail=$((fail+1)); fi
done
echo "sanitizers${LC_TARGET:+ $LC_TARGET}: pass=$pass fail=$fail${RUN:+ built-only=$built}"; rm -rf "$T"; [ $fail = 0 ]
