#!/bin/bash
# Build Lua 5.4.7 with gcc / clang / limitc in comparable configurations.
# All: -O3 -march=native, whole-program (gcc/clang: -flto; limitc: default LTO).
# PGO variants train on the official Lua test suite (all.lua), then are
# measured on benches/lua/*.lua (a different workload).
set -e
SRC_DIR=${LUA_SRC:-/workspace/limitc-bench-src/lua-5.4.7/src}
TESTS=${LUA_TESTS:-/workspace/limitc-bench-src/lua-5.4.7-tests}
L=${LIMITC:-/tmp/limitc-rel}; O=${OUT:-/tmp/luabench}; mkdir -p $O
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
ls -la $O | grep lua_
