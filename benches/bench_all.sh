#!/bin/bash
# Full benchmark sweep (sequential, one benchmark process at a time).
# Lua + sqlite binaries must already be built (benches/{lua,sqlite}/build_all.sh).
# Usage: nohup benches/bench_all.sh > /tmp/bench_all.log 2>&1 &
R=$(cd "$(dirname "$0")/.." && pwd); L=${LIMITC:-$R/release-out/limitc}
LD=${LIMITC_DEV:-$R/_build/native/debug/build/limitc/limitc.exe}  # system-LLVM build (has Polly)
K=${KPHP:-$R/bench-src/kphp-kdb}; T=/tmp/benchall; mkdir -p $T
mintime() { local n=$1; shift; local b=999999999; for i in $(seq $n); do s=$(date +%s%N); "$@" >/dev/null; e=$(date +%s%N); t=$(( (e-s)/1000000 )); [ $t -lt $b ] && b=$t; done; echo $b; }
echo "== start $(date) load: $(cut -d' ' -f1-3 /proc/loadavg) nproc=$(nproc)"
echo "== lua (MIN of 7, interleaved rounds, ms)"
VARS="gcc clang limitc gcc_pgo clang_pgo limitc_pgo gcc_pgo_bolt clang_pgo_bolt limitc_pgo_bolt limitc_super limitc_super_pgo_bolt"
declare -A best
for r in 1 2 3 4 5 6 7; do for v in $VARS; do for b in fib binarytrees nbody spectral strings; do
  s=$(date +%s%N); (cd $R/benches/lua && /tmp/luabench/lua_$v $b.lua >/dev/null); e=$(date +%s%N); t=$(( (e-s)/1000000 ))
  k=$v.$b; [ -z "${best[$k]}" ] || [ $t -lt ${best[$k]} ] && best[$k]=$t
done; done; done
printf "%-16s %6s %6s %6s %6s %6s %7s\n" variant fib btrees nbody spectr string TOTAL
for v in $VARS; do tot=0; line=""; for b in fib binarytrees nbody spectral strings; do x=${best[$v.$b]}; tot=$((tot+x)); line="$line $(printf %6d $x)"; done; printf "%-16s%s %7d\n" $v "$line" $tot; done
echo "== sqlite speedtest1 --size 60 --memdb (MIN of 5, interleaved, ms)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
bash $R/benches/sqlite/run.sh 7 gcc clang limitc gcc_pgo clang_pgo limitc_pgo limitc_pgo_bolt limitc_super limitc_super_pgo_bolt
echo "== kphp micro (crc32/crc64/md5 from kphp-kdb common/, -O3 -march=native, MIN of 5)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
KF="-O3 -march=native -fwrapv -fno-strict-aliasing -fcommon -I $K/common"
KS="$R/benches/kphp/micro.c $K/common/crc32.c $K/common/md5.c"
gcc -w $KF $KS -o $T/k_gcc -lm; clang -w $KF $KS -o $T/k_clang -lm; $L $KF $KS -o $T/k_limitc -lm
for v in gcc clang limitc; do
  bc=999999; b6=999999; bm=999999
  for i in 1 2 3 4 5; do out=$($T/k_$v); c=$(echo "$out" | awk '/^crc32/{print $2}'); d=$(echo "$out" | awk '/^crc64/{print $2}'); m=$(echo "$out" | awk '/^md5/{print $2}')
    [ $c -lt $bc ] && bc=$c; [ $d -lt $b6 ] && b6=$d; [ $m -lt $bm ] && bm=$m; done
  echo "$v crc32=${bc}ms crc64=${b6}ms md5=${bm}ms $(echo "$out" | grep checksum)"
done
echo "== Bench A (env-step, 1e6 agents)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
LIMITC=$L bash $R/benches/run_bench.sh 2>&1 | tail -8
echo "== matmul N=1024 (MIN of 3, ms)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
M=$R/benches/matmul/mm.c
gcc -O3 -march=native $M -o $T/mm_gcc; clang -O3 -march=native $M -o $T/mm_clang; $L -O3 -march=native $M -o $T/mm_limitc
$L -O3 -march=native --polly $M -o $T/mm_limitc_polly; $L -march=native -Osuper $M -o $T/mm_limitc_super
for v in gcc clang limitc limitc_polly limitc_super; do echo "$v $(mintime 3 $T/mm_$v) ms out=$($T/mm_$v)"; done
echo "== restricted-mode layout (benches/restricted)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
LIMITC=$L bash $R/benches/restricted/run.sh
echo "== compile time: kphp-kdb all files -O2 -c (sum over files all three compile)"
[ -f $R/tests/kphp/compile_all.sh ] && LIMITC=$L bash $R/tests/kphp/compile_all.sh 2>&1 | tail -4
echo "== end $(date) load: $(cut -d' ' -f1-3 /proc/loadavg)"
