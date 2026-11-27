#!/usr/bin/env bash
# Compile every kphp-kdb C file with limitc, gcc and clang (-O2 -c, same flags,
# sequential, one process at a time). Reports which compile and the wall time
# summed over files that all three compile.
root="$(cd "$(dirname "$0")/../.." && pwd)"
K="${KPHP:-$root/bench-src/kphp-kdb}"
L="$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")"
out="${TMPDIR:-/tmp}/limitc-kall"; mkdir -p "$out"
OPT="${OPT:--O2}"
FLAGS="$OPT -fwrapv -fno-strict-aliasing -fcommon -DCOMMIT=\"limitc\" -I common -I binlog -I net -I kfs -I drinkless -I skat -I vv -I ."
cd "$K"
csv="$out/times.csv"; echo "file,limitc_ok,limitc_ms,gcc_ok,gcc_ms,clang_ok,clang_ms" > "$csv"
now() { date +%s%N; }
for f in $(ls */*.c | grep -v '^KPHP/\|^TL/' | sort); do
  o="$out/$(echo "$f" | tr / _)"
  t0=$(now); timeout 120 "$L" $FLAGS -c "$f" -o "$o.l.o" >"$o.l.log" 2>&1; lr=$?; t1=$(now)
  timeout 120 gcc -w $FLAGS -c "$f" -o "$o.g.o" >"$o.g.log" 2>&1; gr=$?; t2=$(now)
  timeout 120 clang -w $FLAGS -c "$f" -o "$o.c.o" >"$o.c.log" 2>&1; cr=$?; t3=$(now)
  echo "$f,$((lr==0)),$(((t1-t0)/1000000)),$((gr==0)),$(((t2-t1)/1000000)),$((cr==0)),$(((t3-t2)/1000000))" >> "$csv"
done
awk -F, 'NR>1 { n++; if($2) l++; if($4) g++; if($6) c++;
  if($2&&$4&&$6){ both++; lt+=$3; gt+=$5; ct+=$7 }
  if(!$2&&$4) lonly++ ; if($2&&!$4) gfail++ }
  END { printf "files=%d limitc_ok=%d gcc_ok=%d clang_ok=%d\n", n, l, g, c;
        printf "gcc compiles but limitc fails: %d; limitc compiles but gcc fails: %d\n", lonly, gfail;
        printf "all-three-ok files=%d  total ms: limitc=%d gcc=%d clang=%d  (limitc/gcc=%.2fx limitc/clang=%.2fx)\n", both, lt, gt, ct, lt/gt, lt/ct }' "$csv"
echo "per-file CSV: $csv"
