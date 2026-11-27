#!/bin/bash
# Build the single-binary release: libLLVM-19 (static), libstdc++/libgcc
# (static), zlib/zstd (static), headers + MLGO model embedded. Remaining
# dynamic deps: glibc only (libc, libm, libdl, libpthread, librt).
# Output: release-out/limitc-<ver>-linux-x86_64.tar.gz
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); cd "$R"
LLVM_CONFIG=${LLVM_CONFIG:-$(command -v llvm-config-19 || command -v llvm-config)}
export PATH="$HOME/.moon/bin:$PATH"
VER=$(sed -n 's/^pub let version : String = "\(.*\)"/\1/p' limitc/paths.mbt)
scripts/gen_embed.sh
moon build --target native --release
# Re-link limitc with static LLVM: reuse moon's link line, swap the LLVM flags.
LINK=$(moon build --target native --release --dry-run 2>/dev/null | grep -E "cc -o \S*limitc/limitc.exe" || true)
if [ -z "$LINK" ]; then  # moon prints nothing when up to date: force the line
  touch limitc/paths.mbt; LINK=$(moon build --target native --release --dry-run | grep -E "cc -o \S*limitc/limitc.exe")
fi
LINK=${LINK//\$MOON_HOME/$HOME/.moon}
LINK=${LINK//\'/}
COMPONENTS="x86 passes irreader bitreader bitwriter linker instrumentation ipo asmparser asmprinter codegen target analysis core support"
STATIC="$($LLVM_CONFIG --link-static --ldflags) $($LLVM_CONFIG --link-static --libs $COMPONENTS) -Wl,-Bstatic -lstdc++ -lz -lzstd -Wl,-Bdynamic -static-libgcc -lrt -ldl -lpthread -lm"
LINK=$(echo "$LINK" | sed -e "s# -L/usr/lib/llvm-19/lib -lLLVM-19 -lstdc++ -Wl,-rpath,/usr/lib/llvm-19/lib# $STATIC#" -e "s#-o ./_build/native/release/build/limitc/limitc.exe#-o release-out/limitc#")
mkdir -p release-out
eval "$LINK"
strip release-out/limitc
pkg=release-out/limitc-$VER-linux-x86_64
rm -rf $pkg; mkdir -p $pkg/bin
cp release-out/limitc $pkg/bin/
# installed data layout (the binary also carries headers + model embedded)
mkdir -p $pkg/lib/limitc/include $pkg/lib/limitc/third_party/mlgo/inlining-Oz-v1.2 $pkg/lib/limitc/rt
cp include/*.h $pkg/lib/limitc/include/
cp third_party/mlgo/inlining-Oz-v1.2/model.tflite $pkg/lib/limitc/third_party/mlgo/inlining-Oz-v1.2/
RT=${LIMITC_RT_SRC:-$($LLVM_CONFIG --libdir)/clang/19/lib/linux}
for r in asan asan_static asan_cxx tsan tsan_cxx msan msan_cxx ubsan_standalone ubsan_standalone_cxx profile builtins; do
  cp $RT/libclang_rt.$r-x86_64.a* $pkg/lib/limitc/rt/ 2>/dev/null || echo "warning: no $r runtime"
done
cp LIMITC.md LICENSE scripts/install.sh $pkg/ 2>/dev/null || true
tar -C release-out -czf $pkg.tar.gz $(basename $pkg)
ls -la release-out/limitc $pkg.tar.gz
echo "deps:"; ldd release-out/limitc
