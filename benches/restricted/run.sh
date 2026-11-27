#!/bin/bash
# restricted-mode layout bench: gcc/clang -O3 vs limitc plain vs limitc restricted (MIN of 5)
H=$(cd "$(dirname "$0")" && pwd); R=$(cd "$H/../.." && pwd)
L=$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh"); T=/tmp/rbench; mkdir -p $T
F="-O3 -march=native -ffp-contract=off"
gcc $F -Wno-unknown-pragmas $H/sim.c -o $T/gcc; clang $F -Wno-unknown-pragmas $H/sim.c -o $T/clang
$L $F -DPLAIN $H/sim.c -o $T/limitc_plain; $L $F $H/sim.c -o $T/limitc_restricted
for v in gcc clang limitc_plain limitc_restricted; do
  best=1e9; out=""
  for i in 1 2 3 4 5; do o=$($T/$v); t=${o##*time_ms=}; out=${o%% *}; best=$(echo "$t $best" | awk '{print ($1<$2)?$1:$2}'); done
  printf "%-18s %8s ms  %s\n" $v $best "$out"
done
