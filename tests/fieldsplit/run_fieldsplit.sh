#!/bin/bash
# Hot/cold field split of internal static struct arrays (--field-split / opt.field-split / -Osuper).
set -e
cd "$(dirname "$0")"
L=${LIMITC:-../../_build/native/debug/build/limitc/limitc.exe}
T=$(mktemp -d)
for f in fs escape; do
  gcc -O2 $f.c -o $T/${f}_gcc
  $L -O3 --field-split $f.c -o $T/${f}_lc
  $T/${f}_gcc > $T/${f}.ref; $T/${f}_lc > $T/${f}.out
  cmp $T/${f}.ref $T/${f}.out || { echo "FAIL: $f output differs"; exit 1; }
done
$L -O3 --field-split -S -emit-llvm fs.c -o $T/fs.ll
grep -q '^@accts.soa.0 ' $T/fs.ll   || { echo "FAIL: hot field bal not split"; exit 1; }
grep -q '^@accts.soa.40 ' $T/fs.ll  || { echo "FAIL: hot field rate not split"; exit 1; }
grep -q '^@accts.cold ' $T/fs.ll    || { echo "FAIL: cold fields not grouped"; exit 1; }
$L -O3 --field-split -S -emit-llvm escape.c -o $T/esc.ll
if grep -qE '^@(ps|qs)\.(soa|cold)' $T/esc.ll; then echo "FAIL: escaping array was split"; exit 1; fi
$L -O3 -S -emit-llvm fs.c -o $T/plain.ll
if grep -q 'accts.cold' $T/plain.ll; then echo "FAIL: split without the flag"; exit 1; fi
rm -rf $T
echo "fieldsplit: PASS"
