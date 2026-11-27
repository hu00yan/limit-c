#!/bin/bash
# Propeller: basic-block sections + symbol ordering, from (a) a hand-made
# cluster profile, (b) the --propeller-train loop (BOLT instrumentation as the
# profiler, so it runs without LBR hardware). LBR/perf input is unit-tested in
# limitc/propeller_wbtest.mbt (synthetic brstack).
set -e
cd "$(dirname "$0")"
L=${LIMITC:-../../_build/native/debug/build/limitc/limitc.exe}
T=$(mktemp -d)
gcc -O2 prop.c -o $T/ref && $T/ref 1000020 > $T/ref.out 2>&1
# (a) address map
$L -O2 -fbasic-block-address-map prop.c -o $T/lab
llvm-readobj-19 --bb-addr-map $T/lab | grep -q "Name: compute" || { echo "FAIL: no bb-addr-map"; exit 1; }
# (b) hand-made profile: cold path of compute split out, symbol order applied
$L -O2 -c --propeller-profile=prof prop.c -o $T/p.o
readelf -SW $T/p.o | grep -q '\.text\.split\.compute' || { echo "FAIL: no cold section"; exit 1; }
$L -O2 --propeller-profile=prof prop.c -o $T/p
$T/p 1000020 > $T/p.out 2>&1; cmp $T/ref.out $T/p.out || { echo "FAIL: output differs"; exit 1; }
order=$(nm -n $T/p | awk '$3=="compute"||$3=="main"||$3=="compute.cold"||$3=="rarely"{print $3}' | tr '\n' ' ')
[ "$order" = "compute main compute.cold rarely " ] || { echo "FAIL: symbol order: $order"; exit 1; }
# (c) whole loop without LBR
$L -O2 prop.c -o $T/t --propeller-train="{} 2000000 >/dev/null 2>&1"
grep -q '^f compute' $T/t.propeller/cc_profile.txt || { echo "FAIL: trained profile"; exit 1; }
$T/t 1000020 > $T/t.out 2>&1; cmp $T/ref.out $T/t.out || { echo "FAIL: trained output differs"; exit 1; }
nm $T/t | grep -q ' compute.cold$' || { echo "FAIL: trained cold split"; exit 1; }
rm -rf $T
echo "propeller: PASS"
