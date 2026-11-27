#!/usr/bin/env bash
# Build kphp-kdb common/{crc32,md5,kdb-data-common}.c + smoke driver with
# limitc (whole-program, in-process libLLVM) and with gcc; compare outputs.
set -e
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
K="${KPHP:-$root/bench-src/kphp-kdb}"
L="$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")"
out="${TMPDIR:-/tmp}/limitc-kphp"; mkdir -p "$out"
FLAGS="-O2 -fcommon -fwrapv -fno-strict-aliasing -I $K/common -I $K/binlog -I $K/net -I $K/kfs -I $K/drinkless -I $K"
SRC="$K/common/crc32.c $K/common/md5.c $K/common/kdb-data-common.c $here/kphp_smoke.c"
gcc -w $FLAGS $SRC -o "$out/smoke.gcc" -lm
"$L" $FLAGS $SRC -o "$out/smoke.limitc"
"$out/smoke.gcc" > "$out/gcc.txt"
"$out/smoke.limitc" > "$out/limitc.txt"
cat "$out/limitc.txt"
if cmp -s "$out/gcc.txt" "$out/limitc.txt"; then echo "KPHP SMOKE: identical output (limitc vs gcc)"; else echo "KPHP SMOKE: MISMATCH"; diff "$out/gcc.txt" "$out/limitc.txt"; exit 1; fi
