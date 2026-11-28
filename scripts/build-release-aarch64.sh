#!/bin/bash
# Cross-build the aarch64 Linux release of limitc on an x86-64 Debian/Ubuntu
# host. MoonBit's native backend emits portable C (limitc.c); this compiles
# it, the MoonBit C runtime, limitc's C/C++ stubs and mimalloc with
# aarch64-linux-gnu-gcc/g++ and links against the aarch64 libLLVM-19 (from
# the arm64 multiarch packages). LLVM is not bundled, as on x86-64.
# Output: release-out/limitc-<ver>-linux-aarch64.tar.gz (+ SHA256SUMS entry)
#
# Needs (once):
#   dpkg --add-architecture arm64 && apt update
#   apt install gcc-aarch64-linux-gnu g++-aarch64-linux-gnu libllvm19:arm64 libbacktrace-dev:arm64
# llvm-19-dev:arm64 (headers; not co-installable with the amd64 one) and the
# mimalloc sources are fetched into $A64_DEPS (default a64-deps/, gitignored).
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); cd "$R"
export PATH="$HOME/.moon/bin:$PATH"
M=$HOME/.moon
CC=${A64_CC:-aarch64-linux-gnu-gcc}; CXX=${A64_CXX:-aarch64-linux-gnu-g++}
D=${A64_DEPS:-$R/a64-deps}; mkdir -p "$D"
VER=$(sed -n 's/^pub let version : String = "\(.*\)"/\1/p' limitc/paths.mbt)
MI_VER=2.1.7; MI_SHA=0eed39319f139afde8515010ff59baf24de9e47ea316a315398e8027d198202d
A64LIB=/usr/lib/aarch64-linux-gnu
[ -e $A64LIB/libLLVM.so.19.1 ] || { echo "need libllvm19:arm64 (apt install libllvm19:arm64)"; exit 1; }
[ -e $A64LIB/libbacktrace.a ] || { echo "need libbacktrace-dev:arm64"; exit 1; }
if [ ! -e "$D/llvm/usr/lib/llvm-19/include/llvm/Config/llvm-config.h" ]; then
  (cd "$D" && apt-get download llvm-19-dev:arm64 && dpkg -x llvm-19-dev_*_arm64.deb llvm && rm -f llvm-19-dev_*_arm64.deb)
fi
grep -q 'LLVM_HOST_TRIPLE "aarch64' "$D/llvm/usr/lib/llvm-19/include/llvm/Config/llvm-config.h"
if [ ! -d "$D/mimalloc-$MI_VER" ]; then
  curl -fsSL "https://github.com/microsoft/mimalloc/archive/refs/tags/v$MI_VER.tar.gz" -o "$D/mi.tgz"
  echo "$MI_SHA  $D/mi.tgz" | sha256sum -c -
  tar -C "$D" -xzf "$D/mi.tgz" && rm -f "$D/mi.tgz"
fi
sh scripts/unpack-models.sh
# MoonBit -> C (the same limitc.c the x86-64 build compiles)
moon build --target native --release limitc >/dev/null
B=_build/native/release/build
O="$D/obj"; rm -rf "$O"; mkdir -p "$O"
F="-I$M/include -fwrapv -fno-strict-aliasing -ffp-contract=off -O2"
LLI="-I$D/llvm/usr/lib/llvm-19/include -D_GNU_SOURCE -D__STDC_CONSTANT_MACROS -D__STDC_FORMAT_MACROS -D__STDC_LIMIT_MACROS -fno-exceptions"
pids=()
$CC $F -DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_MIMALLOC -c $B/limitc/limitc.c -o "$O/limitc.o" & pids+=($!)
for f in backtrace c_buffer dir env epoll event_bus fd_util fs io_unix openssl process runtime signal socket stdio sync_io thread_pool tty utf watch_inotify; do
  $CC $F -DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_MIMALLOC -c "$M/lib/runtime/$f.c" -o "$O/rt-$f.o" & pids+=($!)
done
$CC $F $LLI -c llvm/llvm_stub.c -o "$O/llvm_stub.o" & pids+=($!)
$CXX $F $LLI -c llvm/llvm_pb.cpp -o "$O/llvm_pb.o" & pids+=($!)
$CC $F -idirafter /usr/include -c superopt/z3_stub.c -o "$O/z3_stub.o" & pids+=($!)
$CC $F -c limitc/self_stub.c -o "$O/self_stub.o" & pids+=($!)
$CC $F -c cfront/cfront_stub.c -o "$O/cfront_stub.o" & pids+=($!)
$CC $F -c .mooncakes/moonbitlang/x/fs/fs_native.c -o "$O/fs_native.o" & pids+=($!)
$CC -O2 -DNDEBUG -DMI_SECURE=0 -I"$D/mimalloc-$MI_VER/include" -c "$D/mimalloc-$MI_VER/src/static.c" -o "$O/mimalloc.o" & pids+=($!)
for p in "${pids[@]}"; do wait "$p"; done
RPATH="/usr/lib/llvm-19/lib:/usr/lib/aarch64-linux-gnu:/usr/lib64/llvm19/lib:/usr/lib/llvm19/lib:/home/linuxbrew/.linuxbrew/opt/llvm@19/lib"
mkdir -p release-out
$CXX -O2 -o release-out/limitc-aarch64 "$O"/*.o -L$A64LIB -Wl,-rpath-link,$A64LIB -l:libLLVM.so.19.1 \
  $A64LIB/libbacktrace.a -lm -ldl -lpthread -Wl,--enable-new-dtags,-rpath,$RPATH
aarch64-linux-gnu-strip release-out/limitc-aarch64
pkg=release-out/limitc-$VER-linux-aarch64
rm -rf $pkg; mkdir -p $pkg/bin $pkg/share/limitc/include $pkg/share/limitc/third_party/mlgo/inlining-Oz-v1.2
cp release-out/limitc-aarch64 $pkg/bin/limitc
cp include/*.h $pkg/share/limitc/include/
cp third_party/mlgo/inlining-Oz-v1.2/model.tflite $pkg/share/limitc/third_party/mlgo/inlining-Oz-v1.2/
cp LIMITC.md README.md LICENSE NOTICE THIRD_PARTY.md scripts/install.sh $pkg/
cp chibicc/LICENSE $pkg/LICENSE.chibicc
cp third_party/mlgo/README.md $pkg/share/limitc/third_party/mlgo/
tar -C release-out -czf $pkg.tar.gz $(basename $pkg)
ls -la release-out/limitc-aarch64 $pkg.tar.gz
echo "NEEDED:"; aarch64-linux-gnu-readelf -d release-out/limitc-aarch64 | grep -E "NEEDED|RUNPATH"
