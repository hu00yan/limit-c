#!/usr/bin/env bash
# Differential test on real programs (sources from scripts/fetch-bench-sources.sh):
#  - Lua 5.4.7 built by limitc at -O2 and -O3 runs the official test suite
#    (all.lua, portable mode) to "final OK", like the gcc build;
#  - sqlite 3.46.1 speedtest1 --verify prints the same checksum as gcc's build.
set -e
root="$(cd "$(dirname "$0")/../.." && pwd)"
L="$(sh "$root/scripts/limitc-path.sh")"
S="${BENCH_SRC:-$root/bench-src}"
out="${TMPDIR:-/tmp}/limitc-benchdiff"; mkdir -p "$out"
if [ ! -d "$S/lua-5.4.7" ] || [ ! -d "$S/sqlite-amalgamation-3460100" ]; then
  echo "bench diff: skipped (sh scripts/fetch-bench-sources.sh)"; exit 0
fi
fail=0
LSRC=$(ls "$S"/lua-5.4.7/src/*.c | grep -v luac.c)
LF="-DLUA_COMPAT_5_3 -DLUA_USE_LINUX"
lua_ok() { (cd "$S/lua-5.4.7-tests" && timeout 600 "$1" -e"_U=true" all.lua 2>&1 | grep -o "final OK !!!" || echo "no final OK"); }
gcc -w -O2 $LF $LSRC -o "$out/lua_gcc" -lm -ldl
ref=$(lua_ok "$out/lua_gcc")
for o in -O2 -O3; do
  "$L" $o $LF $LSRC -o "$out/lua_lc$o" -ldl
  got=$(lua_ok "$out/lua_lc$o")
  if [ "$got" = "$ref" ] && echo "$got" | grep -q "final OK"; then echo "lua $o: $got"; else echo "lua $o: FAIL ($got vs gcc $ref)"; fail=1; fi
done
SQ="$S/speedtest1.c $S/sqlite-amalgamation-3460100/sqlite3.c"
SF="-I$S/sqlite-amalgamation-3460100 -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION"
gcc -w -O2 $SF $SQ -o "$out/st_gcc" -lm
ref=$("$out/st_gcc" --verify --size 5 --memdb | tail -n1)
for o in -O2 -O3; do
  "$L" $o $SF $SQ -o "$out/st_lc$o"
  got=$("$out/st_lc$o" --verify --size 5 --memdb | tail -n1)
  if [ "$got" = "$ref" ]; then echo "sqlite $o: $got"; else echo "sqlite $o: FAIL ($got vs gcc $ref)"; fail=1; fi
done
[ $fail = 0 ] && echo "BENCH DIFF: lua test suite + sqlite verify identical to gcc" || { echo "BENCH DIFF: FAIL"; exit 1; }
