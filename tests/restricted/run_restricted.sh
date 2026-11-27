#!/bin/bash
# Restricted C linking with ordinary C and C++:
#  1. whole project with limitc (restricted physics.c + plain app.c + part.cpp)
#  2. only physics.c with limitc (-c), the rest with gcc/g++ (separate compilation, C ABI)
#  3. reference: everything with gcc/g++
# All three outputs must match. Then: bad.c must be rejected with diagnostics.
set -e
H=$(cd "$(dirname "$0")" && pwd); R=$(cd "$H/../.." && pwd)
L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")
T=$(mktemp -d); cd $T
CF="-O2 -ffp-contract=off"
gcc $CF -std=gnu11 -c $H/physics.c -o ref_phys.o -Wno-unknown-pragmas
gcc $CF -std=gnu11 -c $H/app.c -o ref_app.o
g++ $CF -c $H/part.cpp -o ref_part.o
g++ ref_phys.o ref_app.o ref_part.o -o ref && ./ref > ref.txt
"$L" -O3 $H/physics.c $H/app.c $H/part.cpp -o all -v 2> all.log && ./all > all.txt
"$L" -O3 -c $H/physics.c -o lc_phys.o
g++ lc_phys.o ref_app.o ref_part.o -o mixed && ./mixed > mixed.txt
ok=1
cmp -s ref.txt all.txt   || { echo "MISMATCH limitc-all vs gcc"; diff ref.txt all.txt; ok=0; }
cmp -s ref.txt mixed.txt || { echo "MISMATCH limitc-physics.o + gcc/g++ vs gcc"; diff ref.txt mixed.txt; ok=0; }
grep -q "restricted: 7 function" all.log || { echo "expected 7 restricted functions"; cat all.log; ok=0; }
"$L" -O3 -S --emit-llvm $H/physics.c -o phys.ll
grep -q 'parts.soa.0 = internal' phys.ll && grep -q 'parts.soa.16 = internal' phys.ll || { echo "no SoA for parts[]"; ok=0; }
grep -qE 'define .*@saxpy\(ptr noalias' phys.ll || { echo "saxpy params not noalias"; ok=0; }
grep -qE 'define .*@checksum_bytes\(ptr noalias' phys.ll && { echo "unrestricted fn got noalias"; ok=0; }
cat ref.txt
# profile-selected restricted functions / files (no pragma in the source)
sed '/#pragma limitc/d' $H/physics.c > plain.c; cp $H/physics.h .
printf '[restricted]\nfunctions = ["saxpy"]\n' > fn.toml
"$L" -O3 -S --emit-llvm --profile fn.toml plain.c -o fn.ll
grep -qE 'define .*@saxpy\(ptr noalias' fn.ll && ! grep -qE 'define .*@dot\(ptr noalias' fn.ll || { echo "profile functions= not applied"; ok=0; }
printf '[restricted]\nfiles = ["plain.c"]\n' > file.toml
"$L" -O3 -S --emit-llvm --profile file.toml plain.c -o file.ll
grep -qE 'define .*@checksum_bytes\(ptr noalias' file.ll && grep -q 'parts.soa.0' file.ll || { echo "profile files= not applied"; ok=0; }
# violations
if "$L" -c $H/bad.c -o bad.o 2> bad.log; then echo "bad.c was accepted"; ok=0; fi
for r in no-dynamic-memory no-alias no-type-punning no-layout-tricks no-inline-asm; do
  grep -q "restricted/$r" bad.log || { echo "missing diagnostic $r"; ok=0; }
done
n=$(grep -c ": error: \[restricted/" bad.log); echo "bad.c: $n diagnostics"; grep "error:" bad.log | head -3
[ $ok = 1 ] && echo "restricted: PASS" || { echo "restricted: FAIL"; exit 1; }
rm -rf $T
