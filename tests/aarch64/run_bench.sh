#!/usr/bin/env bash
# AArch64 differential test on real programs (sources: scripts/fetch-bench-sources.sh),
# cross-compiled by limitc --target=aarch64-linux-gnu and by aarch64-linux-gnu-gcc,
# run under qemu-user (or natively on an aarch64 host):
#  - Lua 5.4.7 at -O2 and -O3 runs the official test suite (all.lua, portable mode);
#  - sqlite 3.46.1 speedtest1 --verify prints the same checksum as gcc's build.
set -e
root="$(cd "$(dirname "$0")/../.." && pwd)"
L="$(sh "$root/scripts/limitc-path.sh")"
. "$root/tests/aarch64/env.sh"
S="${BENCH_SRC:-$root/bench-src}"
out="${TMPDIR:-/tmp}/limitc-a64-bench"; mkdir -p "$out"
if [ ! -d "$S/lua-5.4.7" ] || [ ! -d "$S/sqlite-amalgamation-3460100" ]; then
  echo "aarch64 bench: skipped (sh scripts/fetch-bench-sources.sh)"; exit 0
fi
GCC="$LC_TARGET-gcc"; T="--target=$LC_TARGET"; fail=0
LSRC=$(ls "$S"/lua-5.4.7/src/*.c | grep -v luac.c)
LF="-DLUA_COMPAT_5_3 -DLUA_USE_LINUX"
lua_ok() { (cd "$S/lua-5.4.7-tests" && timeout 1800 $A64_RUN "$1" -e"_U=true" all.lua 2>&1 | grep -o "final OK !!!" || echo "no final OK"); }
$GCC -w -O2 $LF $LSRC -o "$out/lua_gcc" -lm -ldl
ref=$(lua_ok "$out/lua_gcc")
for o in ${A64_OPTS:--O2 -O3}; do
  "$L" $T $o $LF $LSRC -o "$out/lua_lc$o" -ldl
  got=$(lua_ok "$out/lua_lc$o")
  if [ "$got" = "$ref" ] && echo "$got" | grep -q "final OK"; then echo "aarch64 lua $o: $got"; else echo "aarch64 lua $o: FAIL ($got vs gcc $ref)"; fail=1; fi
done
SQ="$S/speedtest1.c $S/sqlite-amalgamation-3460100/sqlite3.c"
SF="-I$S/sqlite-amalgamation-3460100 -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION"
$GCC -w -O2 $SF $SQ -o "$out/st_gcc" -lm
ref=$($A64_RUN "$out/st_gcc" --verify --size 5 --memdb | tail -n1)
for o in ${A64_OPTS:--O2 -O3}; do
  "$L" $T $o $SF $SQ -o "$out/st_lc$o"
  got=$($A64_RUN "$out/st_lc$o" --verify --size 5 --memdb | tail -n1)
  if [ "$got" = "$ref" ]; then echo "aarch64 sqlite $o: $got"; else echo "aarch64 sqlite $o: FAIL ($got vs gcc $ref)"; fail=1; fi
done
[ $fail = 0 ] && echo "AARCH64 BENCH DIFF: lua test suite + sqlite verify identical to aarch64-linux-gnu-gcc" || { echo "AARCH64 BENCH DIFF: FAIL"; exit 1; }
