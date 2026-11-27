#!/bin/bash
# Propeller vs BOLT (same instrumentation profile, same training run) and
# MLGO regalloc (custom LLVM 19.1.7 with regalloc-evict-v1.1 AOT) vs the
# default eviction advisor, on Lua, sqlite and the kphp micro benchmark.
# Usage: nohup benches/prop_regalloc.sh > LOG 2>&1 &
R=$(cd "$(dirname "$0")/.." && pwd); L=${LIMITC:-$R/release-out/limitc}
MLLIB=${MLGO_LLVM_LIB:?set MLGO_LLVM_LIB to the custom LLVM lib dir}
K=${KPHP:-$R/bench-src/kphp-kdb}; T=/tmp/propra; mkdir -p $T
S=${BENCH_SRC:-$R/bench-src}; TESTS=$S/lua-5.4.7-tests
echo "== start $(date) load: $(cut -d' ' -f1-3 /proc/loadavg)"
# ---- Lua
LS=$S/lua-5.4.7/src; cd $LS; SRC="$(ls *.c | grep -v luac.c)"; F="-O3 -march=native -DLUA_COMPAT_5_3 -DLUA_USE_LINUX"
TR="cd $TESTS && {} -e_U=true all.lua >/dev/null 2>&1; true"
rm -rf $T/lcprof; $L $F -fprofile-generate=$T/lcprof $SRC -o $T/lua_gen -ldl; (cd $TESTS && $T/lua_gen -e_U=true all.lua >/dev/null 2>&1)
$L $F -fprofile-use=$T/lcprof $SRC -o $T/lua_pgo -ldl
$L $F -fprofile-use=$T/lcprof $SRC -o $T/lua_pgo_bolt -ldl --bolt-train="$TR"
/usr/bin/time -f "propeller-train lua: %e s, max RSS %M KB" $L $F -fprofile-use=$T/lcprof $SRC -o $T/lua_pgo_prop -ldl --propeller-train="$TR"
LD_LIBRARY_PATH=$MLLIB $L $F $SRC -o $T/lua_cust -ldl
LD_LIBRARY_PATH=$MLLIB $L $F $SRC -o $T/lua_ra -ldl --mlgo-regalloc
LD_LIBRARY_PATH=$MLLIB $L $F -fprofile-use=$T/lcprof $SRC -o $T/lua_pgo_ra -ldl --mlgo-regalloc
$L $F $SRC -o $T/lua_plain -ldl
for v in plain cust ra pgo pgo_ra pgo_bolt pgo_prop; do echo "lua_$v suite: $(cd $TESTS && $T/lua_$v -e_U=true all.lua 2>&1 | grep -c 'final OK')"; done
cmp -s $T/lua_plain $T/lua_cust && echo "lua: custom LLVM default advisor == system LLVM (identical binary)" || echo "lua: custom LLVM default advisor binary differs from system LLVM"
cmp -s $T/lua_cust $T/lua_ra && echo "lua: regalloc model produced IDENTICAL code" || echo "lua: regalloc model changed code"
echo "== lua (MIN of 9 interleaved, ms)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
VARS="plain cust ra pgo pgo_ra pgo_bolt pgo_prop"
declare -A best
for r in 1 2 3 4 5 6 7 8 9; do for v in $VARS; do for b in fib binarytrees nbody spectral strings; do
  s=$(date +%s%N); (cd $R/benches/lua && $T/lua_$v $b.lua >/dev/null); e=$(date +%s%N); t=$(( (e-s)/1000000 ))
  k=$v.$b; [ -z "${best[$k]}" ] || [ $t -lt ${best[$k]} ] && best[$k]=$t
done; done; done
printf "%-12s %6s %6s %6s %6s %6s %7s\n" variant fib btrees nbody spectr string TOTAL
for v in $VARS; do tot=0; line=""; for b in fib binarytrees nbody spectral strings; do x=${best[$v.$b]}; tot=$((tot+x)); line="$line $(printf %6d $x)"; done; printf "%-12s%s %7d\n" $v "$line" $tot; done
# ---- sqlite
SS="$S/speedtest1.c $S/sqlite-amalgamation-3460100/sqlite3.c"
SF="-O3 -march=native -I$S/sqlite-amalgamation-3460100 -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION"
cd $T; rm -rf $T/sqprof; $L $SF -fprofile-generate=$T/sqprof $SS -o $T/st_gen; $T/st_gen --size 10 --memdb >/dev/null
$L $SF $SS -o $T/st_plain
$L $SF -fprofile-use=$T/sqprof $SS -o $T/st_pgo
$L $SF -fprofile-use=$T/sqprof $SS -o $T/st_pgo_bolt --bolt-train="{} --size 10 --memdb"
/usr/bin/time -f "propeller-train sqlite: %e s, max RSS %M KB" $L $SF -fprofile-use=$T/sqprof $SS -o $T/st_pgo_prop --propeller-train="{} --size 10 --memdb >/dev/null"
LD_LIBRARY_PATH=$MLLIB $L $SF $SS -o $T/st_cust
LD_LIBRARY_PATH=$MLLIB $L $SF $SS -o $T/st_ra --mlgo-regalloc
LD_LIBRARY_PATH=$MLLIB $L $SF -fprofile-use=$T/sqprof $SS -o $T/st_pgo_ra --mlgo-regalloc
for v in plain cust ra pgo pgo_ra pgo_bolt pgo_prop; do echo "st_$v $($T/st_$v --verify --size 5 --memdb | tail -n1)"; done
echo "== sqlite --size 60 --memdb (MIN of 7 interleaved, ms)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
declare -A sb
for i in 1 2 3 4 5 6 7; do for v in plain cust ra pgo pgo_ra pgo_bolt pgo_prop; do
  s=$(date +%s%N); $T/st_$v --size 60 --memdb >/dev/null; e=$(date +%s%N); t=$(( (e-s)/1000000 ))
  [ -z "${sb[$v]}" ] || [ $t -lt ${sb[$v]} ] && sb[$v]=$t
done; done
for v in plain cust ra pgo pgo_ra pgo_bolt pgo_prop; do printf "%-12s %6d ms\n" $v ${sb[$v]}; done
# ---- kphp micro
echo "== kphp micro (MIN of 7)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
KF="-O3 -march=native -fwrapv -fno-strict-aliasing -fcommon -I $K/common"
KS="$R/benches/kphp/micro.c $K/common/crc32.c $K/common/md5.c"
$L $KF $KS -o $T/k_plain -lm; LD_LIBRARY_PATH=$MLLIB $L $KF $KS -o $T/k_cust -lm; LD_LIBRARY_PATH=$MLLIB $L $KF $KS -o $T/k_ra -lm --mlgo-regalloc
cmp -s $T/k_cust $T/k_ra && echo "kphp: regalloc model produced IDENTICAL code" || echo "kphp: regalloc model changed code"
for v in plain cust ra; do
  bc=999999; b6=999999; bm=999999
  for i in 1 2 3 4 5 6 7; do out=$($T/k_$v); c=$(echo "$out" | awk '/^crc32/{print $2}'); d=$(echo "$out" | awk '/^crc64/{print $2}'); m=$(echo "$out" | awk '/^md5/{print $2}')
    [ $c -lt $bc ] && bc=$c; [ $d -lt $b6 ] && b6=$d; [ $m -lt $bm ] && bm=$m; done
  echo "$v crc32=${bc}ms crc64=${b6}ms md5=${bm}ms $(echo "$out" | grep checksum)"
done
echo "== end $(date) load: $(cut -d' ' -f1-3 /proc/loadavg)"
