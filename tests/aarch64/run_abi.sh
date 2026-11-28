#!/usr/bin/env bash
# AAPCS64 differential ABI test: randomised struct/union/scalar/HFA/varargs
# calls (tests/aarch64/abi_fuzz.py) compiled half by limitc and half by
# aarch64-linux-gnu-gcc, linked together and run (qemu-user on x86 hosts),
# in both directions, plus identical struct layouts.
#   bash tests/aarch64/run_abi.sh [NSEEDS] [NTESTS]
root="$(cd "$(dirname "$0")/../.." && pwd)"
L="$(sh "$root/scripts/limitc-path.sh")"
. "$root/tests/aarch64/env.sh"
NSEEDS=${1:-12}; NT=${2:-60}
out="${TMPDIR:-/tmp}/limitc-a64-abi"; rm -rf "$out"; mkdir -p "$out"
GCC="$LC_TARGET-gcc"; T="--target=$LC_TARGET"
pass=0; fail=0
for seed in $(seq 1 "$NSEEDS"); do
  d="$out/s$seed"; python3 "$root/tests/aarch64/abi_fuzz.py" "$seed" "$NT" "$d"
  for o in -O0 -O2; do
    $GCC $o -w -c "$d/callee.c" -o "$d/callee.gcc.o" -I"$d" && $GCC $o -w -c "$d/caller.c" -o "$d/caller.gcc.o" -I"$d" || { echo "seed $seed: gcc failed"; fail=$((fail+1)); continue; }
    if ! "$L" $T $o -c "$d/callee.c" -o "$d/callee.lc.o" -I"$d" >"$d/lc.log" 2>&1 || ! "$L" $T $o -c "$d/caller.c" -o "$d/caller.lc.o" -I"$d" >>"$d/lc.log" 2>&1; then
      echo "seed $seed $o: limitc failed: $(head -3 "$d/lc.log")"; fail=$((fail+1)); continue
    fi
    ok=1
    for combo in "gcc gcc" "lc gcc" "gcc lc" "lc lc"; do
      set -- $combo
      exe="$d/x.$1.$2$o"
      $GCC "$d/callee.$1.o" "$d/caller.$2.o" -o "$exe" || { ok=0; echo "seed $seed: link failed"; continue; }
      res=$(timeout 60 $A64_RUN "$exe" 2>&1); rc=$?
      echo "$res" > "$exe.out"
      if [ $rc != 0 ] || ! echo "$res" | grep -q "^ABI OK"; then
        ok=0; echo "seed $seed $o callee=$1 caller=$2: rc=$rc $(echo "$res" | grep -v '^layout' | head -5 | tr '\n' ' ')"
      fi
    done
    for x in "$d"/x.*$o.out; do
      if ! cmp -s <(grep '^layout' "$d/x.gcc.gcc$o.out") <(grep '^layout' "$x"); then ok=0; echo "seed $seed: layout differs in $x"; fi
    done
    [ $ok = 1 ] && pass=$((pass+1)) || fail=$((fail+1))
  done
done
echo "aarch64 ABI (limitc <-> $GCC, $NSEEDS seeds x $NT calls, -O0/-O2): pass=$pass fail=$fail"
[ $fail = 0 ]
