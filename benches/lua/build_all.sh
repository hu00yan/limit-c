#!/bin/bash
# Build Lua 5.4.7 with gcc / clang / limitc in comparable configurations.
# All: -O3 -march=native, whole-program (gcc/clang: -flto; limitc: default LTO).
# PGO variants train on the official Lua test suite (all.lua), then are
# measured on benches/lua/*.lua (a different workload).
set -e
SRC_DIR=${LUA_SRC:-$(cd "$(dirname "$0")/../.." && pwd)/bench-src/lua-5.4.7/src}
TESTS=${LUA_TESTS:-$(cd "$(dirname "$0")/../.." && pwd)/bench-src/lua-5.4.7-tests}
L=${LIMITC:-$(cd "$(dirname "$0")/../.." && pwd)/release-out/limitc}; O=${OUT:-/tmp/luabench}; mkdir -p $O
cd $SRC_DIR; SRC="$(ls *.c | grep -v luac.c)"; F="-O3 -march=native -DLUA_COMPAT_5_3 -DLUA_USE_LINUX"
train() { (cd $TESTS && "$1" -e"_U=true" all.lua >/dev/null 2>&1 || true); }
gcc   $F -flto $SRC -o $O/lua_gcc -lm -ldl
clang $F -flto $SRC -o $O/lua_clang -lm -ldl
$L    $F $SRC -o $O/lua_limitc -ldl
# gcc PGO
rm -rf $O/gcda; gcc $F -flto -fprofile-generate -fprofile-dir=$O/gcda $SRC -o $O/lua_gcc_gen -lm -ldl; train $O/lua_gcc_gen
gcc $F -flto -fprofile-use -fprofile-dir=$O/gcda -fprofile-partial-training -Wno-missing-profile $SRC -o $O/lua_gcc_pgo -lm -ldl
# clang PGO
rm -rf $O/clprof; export LLVM_PROFILE_FILE=$O/clprof/%p.profraw; clang $F -flto -fprofile-instr-generate $SRC -o $O/lua_clang_gen -lm -ldl
train $O/lua_clang_gen; unset LLVM_PROFILE_FILE; llvm-profdata-19 merge -o $O/clang.profdata $O/clprof/*.profraw
clang $F -flto -fprofile-instr-use=$O/clang.profdata $SRC -o $O/lua_clang_pgo -lm -ldl
# limitc PGO
rm -rf $O/lcprof; $L $F -fprofile-generate=$O/lcprof $SRC -o $O/lua_limitc_gen -ldl; train $O/lua_limitc_gen
$L $F -fprofile-use=$O/lcprof $SRC -o $O/lua_limitc_pgo -ldl
# PGO + BOLT (same training run for the BOLT profile)
B=/usr/lib/llvm-19/bin
bolt_manual() { # $1 = input binary linked with --emit-relocs, $2 = output
  $B/llvm-bolt "$1" -instrument -instrumentation-file=$O/bolt.fdata -o $O/bolt_inst -skip-funcs=luaV_execute/1 >/dev/null 2>&1
  rm -f $O/bolt.fdata; train $O/bolt_inst
  $B/llvm-bolt "$1" -o "$2" -data=$O/bolt.fdata -reorder-blocks=ext-tsp -reorder-functions=cdsort \
    -split-functions -split-all-cold -split-eh -icf=1 -use-gnu-stack -skip-funcs=luaV_execute/1 >/dev/null 2>&1 || cp "$1" "$2"
}
gcc $F -flto -fprofile-use -fprofile-dir=$O/gcda -fprofile-partial-training -Wno-missing-profile $SRC -o $O/lua_gcc_pgo_relocs -lm -ldl -Wl,--emit-relocs
bolt_manual $O/lua_gcc_pgo_relocs $O/lua_gcc_pgo_bolt
clang $F -flto -fprofile-instr-use=$O/clang.profdata $SRC -o $O/lua_clang_pgo_relocs -lm -ldl -Wl,--emit-relocs
bolt_manual $O/lua_clang_pgo_relocs $O/lua_clang_pgo_bolt
$L $F -fprofile-use=$O/lcprof $SRC -o $O/lua_limitc_pgo_bolt -ldl --bolt-train="cd $TESTS && {} -e_U=true all.lua"
# -Osuper (no profile) and -Osuper with the PGO profile + BOLT
$L $F -Osuper $SRC -o $O/lua_limitc_super -ldl
$L $F -Osuper -fprofile-use=$O/lcprof $SRC -o $O/lua_limitc_super_pgo_bolt -ldl --bolt-train="cd $TESTS && {} -e_U=true all.lua"
ls -la $O | grep lua_
