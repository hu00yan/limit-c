#!/bin/bash
# usage: run_lua_bench.sh LUA_BINARY [reps]  -> prints per-benchmark median seconds and the sum
L=$1; R=${2:-5}; cd "$(dirname "$0")"; tot=0
for b in fib binarytrees nbody spectral strings; do
  ts=(); for i in $(seq $R); do s=$(date +%s%N); "$L" $b.lua >/dev/null; e=$(date +%s%N); ts+=($(( (e-s)/1000000 ))); done
  med=$(printf "%s\n" "${ts[@]}" | sort -n | sed -n "$(( (R+1)/2 ))p"); tot=$((tot+med)); printf "%-12s %6d ms\n" $b $med
done
printf "%-12s %6d ms\n" TOTAL $tot
