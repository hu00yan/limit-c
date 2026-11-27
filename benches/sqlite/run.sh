#!/bin/bash
# usage: run.sh reps variant...   -> MIN wall ms of `speedtest1 --size 60 --memdb`
O=${OUT:-/tmp/sqlbench}; R=$1; shift
declare -A best
for i in $(seq $R); do for v in "$@"; do
  s=$(date +%s%N); $O/st_$v --size 60 --memdb >/dev/null; e=$(date +%s%N); t=$(( (e-s)/1000000 ))
  [ -z "${best[$v]}" ] || [ $t -lt ${best[$v]} ] && best[$v]=$t
done; done
for v in "$@"; do printf "%-18s %6d ms\n" $v ${best[$v]}; done
