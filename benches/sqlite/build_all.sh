#!/bin/bash
# sqlite 3.46.1 speedtest1 with gcc / clang / limitc, -O3 -march=native.
# PGO trains on `speedtest1 --size 10`; measured at --size 60 (benches/sqlite/run.sh).
set -e
R=$(cd "$(dirname "$0")/../.." && pwd)
S=${SQLITE_SRC:-/workspace/limitc-bench-src}; L=${LIMITC:-$R/release-out/limitc}; O=${OUT:-/tmp/sqlbench}; mkdir -p $O
SRC="$S/speedtest1.c $S/sqlite-amalgamation-3460100/sqlite3.c"
F="-O3 -march=native -I$S/sqlite-amalgamation-3460100 -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION"
train() { (cd $O && "$1" --size 10 --memdb >/dev/null 2>&1 || true); }
gcc $F $SRC -o $O/st_gcc -lm
clang $F $SRC -o $O/st_clang -lm
$L $F $SRC -o $O/st_limitc
rm -rf $O/gcda; gcc $F -fprofile-generate -fprofile-dir=$O/gcda $SRC -o $O/st_gcc_gen -lm; train $O/st_gcc_gen
gcc $F -fprofile-use -fprofile-dir=$O/gcda -fprofile-partial-training -Wno-missing-profile $SRC -o $O/st_gcc_pgo -lm
rm -rf $O/clprof; LLVM_PROFILE_FILE=$O/clprof/%p.profraw clang $F -fprofile-instr-generate $SRC -o $O/st_clang_gen -lm
LLVM_PROFILE_FILE=$O/clprof/%p.profraw train $O/st_clang_gen; llvm-profdata-19 merge -o $O/clang.profdata $O/clprof/*.profraw
clang $F -fprofile-instr-use=$O/clang.profdata $SRC -o $O/st_clang_pgo -lm
rm -rf $O/lcprof; $L $F -fprofile-generate=$O/lcprof $SRC -o $O/st_limitc_gen; train $O/st_limitc_gen
$L $F -fprofile-use=$O/lcprof $SRC -o $O/st_limitc_pgo
$L $F -fprofile-use=$O/lcprof $SRC -o $O/st_limitc_pgo_bolt --bolt-train="{} --size 10 --memdb"
$L $F -Osuper $SRC -o $O/st_limitc_super
$L $F -Osuper -fprofile-use=$O/lcprof $SRC -o $O/st_limitc_super_pgo_bolt --bolt-train="{} --size 10 --memdb"
for b in $O/st_*; do case $b in *_gen|*.fdata) ;; *) echo "$(basename $b) $($b --verify --size 5 --memdb | tail -n1)";; esac; done
