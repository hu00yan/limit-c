#!/bin/bash
# usage: run_lua_bench.sh LUA_BINARY [reps]
# Prints per-benchmark MIN wall ms over reps (min is the most load-robust
# statistic on a shared box) and the sum.
L=$1; R=${2:-5}; cd "$(dirname "$0")"; tot=0
for b in fib binarytrees nbody spectral strings; do
  best=999999; for i in $(seq $R); do s=$(date +%s%N); "$L" $b.lua >/dev/null; e=$(date +%s%N); t=$(( (e-s)/1000000 )); [ $t -lt $best ] && best=$t; done
  tot=$((tot+best)); printf "%-12s %6d ms\n" $b $best
done
printf "%-12s %6d ms\n" TOTAL $tot
