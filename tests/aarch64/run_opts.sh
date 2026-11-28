#!/usr/bin/env bash
# limitc's optional optimisations and toolchain features on AArch64:
# each program is built by limitc --target=aarch64-linux-gnu with the feature
# and by aarch64-linux-gnu-gcc/g++, run under qemu-user (or natively), and the
# outputs must match; IR-level effects are checked where the x86 tests do.
# Features refused on AArch64 must fail with a clear message.
root="$(cd "$(dirname "$0")/../.." && pwd)"
L="$(sh "$root/scripts/limitc-path.sh")"
. "$root/tests/aarch64/env.sh"
GCC="$LC_TARGET-gcc"; GXX="$LC_TARGET-g++"; TF="--target=$LC_TARGET"
T=$(mktemp -d); pass=0; fail=0
ok() { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1"; [ -f "$T/log" ] && tail -5 "$T/log"; }
same() { # name ref-bin lc-bin: lc-bin is an aarch64 executable that exits 0 and prints what gcc's does
  local e g
  file -L "$3" | grep -q "ARM aarch64" || { bad "$1 (not an aarch64 executable)"; return; }
  e=$($A64_RUN "$2" 2>&1) || { bad "$1 (reference failed)"; return; }
  g=$($A64_RUN "$3" 2>&1) || { bad "$1 (exit status $?)"; return; }
  if [ -n "$e" ] && [ "$e" = "$g" ]; then ok "$1"; else bad "$1 (output differs)"; fi
}
O=$root/tests/opt
$GCC -O2 $O/superopt_cases.c $O/superopt_main.c -o $T/so_g
"$L" $TF -v --superopt $O/superopt_cases.c $O/superopt_main.c -o $T/so_l 2>$T/log &&
  grep -q "rewrites=[1-9]" $T/log && same superopt $T/so_g $T/so_l || bad superopt
$GCC -O2 $O/mlgo_cw.c -o $T/ml_g
"$L" $TF -v --mlgo --closed-world $O/mlgo_cw.c -o $T/ml_l 2>$T/log && grep -q "mlgo: " $T/log && same mlgo+closed-world $T/ml_g $T/ml_l || bad mlgo
# instrumented PGO round trip (profraw written by the aarch64 binary)
cat > $T/app.c <<'C'
#include <stdio.h>
static int hot(int x) { return x % 7 == 0 ? x / 7 : x * 3 + 1; }
int main(void) { long s = 0; for (int i = 0; i < 2000000; i++) s += hot(i); printf("%ld\n", s); return 0; }
C
$GCC -O2 $T/app.c -o $T/app_g
if "$L" $TF -O2 -fprofile-generate=$T/prof $T/app.c -o $T/gen 2>$T/log && (cd $T && $A64_RUN ./gen >/dev/null) && ls $T/prof/*.profraw >/dev/null 2>&1 &&
   "$L" $TF -O2 -fprofile-use=$T/prof $T/app.c -o $T/use 2>$T/log &&
   "$L" $TF -O2 --emit-llvm -S -fprofile-use=$T/prof/default.profdata $T/app.c -o $T/app.ll 2>$T/log &&
   grep -q function_entry_count $T/app.ll; then same pgo-instr $T/app_g $T/use; else bad pgo-instr; fi
# sample profile (AutoFDO input format; collecting it needs perf on real hardware)
printf 'main:200000:1\n 1: 1000\n 2: 1000\n' > $T/s.prof
"$L" $TF -O2 -fprofile-sample-use=$T/s.prof $T/app.c -o $T/sp 2>$T/log && same sample-profile $T/app_g $T/sp || bad sample-profile
# Polly, hot/cold splitting, -O3/-Os/-Oz, --no-lto, -g
cat > $T/mm.c <<'C'
#include <stdio.h>
#define N 96
static double a[N][N], b[N][N], c[N][N];
int main(void) {
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) { a[i][j] = (i * 3 + j) % 17; b[i][j] = (i + j * 5) % 13; }
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) for (int k = 0; k < N; k++) c[i][j] += a[i][k] * b[k][j];
  double s = 0; for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) s += c[i][j] * (i + 1);
  printf("%.1f\n", s); return 0;
}
C
$GCC -O2 -ffp-contract=off $T/mm.c -o $T/mm_g
for f in "--polly -O3" "--hot-cold-split -O2" "-O3" "-Os" "-Oz" "--no-lto -O2" "-g -O2" "-O0" "-fuse-ld=bfd -O2" "-fuse-ld=lld -O2"; do
  if "$L" $TF $f $T/mm.c -o $T/mm_l 2>$T/log; then same "mm $f" $T/mm_g $T/mm_l; else bad "mm $f"; fi
done
# field split
F=$root/tests/fieldsplit
for f in fs escape; do
  $GCC -O2 $F/$f.c -o $T/${f}_g
  if "$L" $TF -O3 --field-split $F/$f.c -o $T/${f}_l 2>$T/log; then same "field-split $f" $T/${f}_g $T/${f}_l; else bad "field-split $f"; fi
done
"$L" $TF -O3 --field-split -S -emit-llvm $F/fs.c -o $T/fs.ll && grep -q '^@accts.cold ' $T/fs.ll && ok field-split-ir || bad field-split-ir
# restricted C mixed with gcc/g++ objects
H=$root/tests/restricted; CF="-O2 -ffp-contract=off"
$GCC $CF -std=gnu11 -c $H/physics.c -o $T/rp.o -Wno-unknown-pragmas && $GCC $CF -std=gnu11 -c $H/app.c -o $T/ra.o && $GXX $CF -c $H/part.cpp -o $T/rc.o
$GXX $T/rp.o $T/ra.o $T/rc.o -o $T/r_ref
"$L" $TF -O3 -v $H/physics.c $H/app.c $H/part.cpp -o $T/r_all 2>$T/log && grep -q "restricted: 7 function" $T/log && same restricted-all $T/r_ref $T/r_all || bad restricted-all
"$L" $TF -O3 -c $H/physics.c -o $T/lp.o 2>$T/log && $GXX $T/lp.o $T/ra.o $T/rc.o -o $T/r_mix && same restricted-mixed-link $T/r_ref $T/r_mix || bad restricted-mixed-link
# mixed C/C++ in one module set
M=$root/tests/mixed
$GXX -O2 $M/cpart.c -x c++ $M/cxxpart.cpp -o $T/mx_g 2>/dev/null || $GXX -O2 -x c $M/cpart.c -x c++ $M/cxxpart.cpp -o $T/mx_g
"$L" $TF -O2 $M/cpart.c $M/cxxpart.cpp -o $T/mx_l 2>$T/log && same mixed-c-cxx $T/mx_g $T/mx_l || bad mixed-c-cxx
# -Osuper (no profile: O3+LTO, MLGO, Polly, superopt, closed-world, splits)
"$L" $TF -Osuper $O/superopt_cases.c $O/superopt_main.c -o $T/os_l 2>$T/log && same Osuper $T/so_g $T/os_l || bad Osuper
# refused with a message, not miscompiled
refuse() { # name pattern args...
  local n=$1 p=$2; shift 2
  if "$L" $TF "$@" $T/app.c -o $T/x 2>$T/log; then bad "$n (accepted)"; elif grep -q "$p" $T/log; then ok "$n refused"; else bad "$n (wrong message)"; fi
}
refuse stoke "not available on AArch64" --stoke
refuse propeller "not available on AArch64" -fbasic-block-sections=all
refuse propeller-map "not available on AArch64" -fbasic-block-address-map
if [ -n "$A64_RUN" ]; then refuse bolt-cross "must run on an AArch64 host" --bolt-instrument; fi
echo "aarch64 opts: pass=$pass fail=$fail"; rm -rf $T; [ $fail = 0 ]
