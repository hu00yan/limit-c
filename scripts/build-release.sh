#!/bin/bash
# Build the release: limitc dynamically linked against the system LLVM 19
# (libLLVM.so.19.1). LLVM is NOT bundled; users install it (README "Install dependencies";
# install.sh checks it). compiler-rt is taken from the system LLVM install at run time.
# Output: release-out/limitc-<ver>-linux-x86_64.tar.gz
#   bin/limitc  share/limitc/{include,third_party/mlgo/...}  install.sh
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); cd "$R"
LLVM_CONFIG=${LLVM_CONFIG:-$(command -v llvm-config-19 || command -v /usr/lib/llvm-19/bin/llvm-config || command -v llvm-config)}
[ "$($LLVM_CONFIG --version | cut -d. -f1)" = 19 ] || { echo "need LLVM 19 (llvm-config: $LLVM_CONFIG)"; exit 1; }
LIBDIR=$($LLVM_CONFIG --libdir)
export PATH="$HOME/.moon/bin:$PATH"
VER=$(sed -n 's/^pub let version : String = "\(.*\)"/\1/p' limitc/paths.mbt)
sh scripts/unpack-models.sh
# only the limitc package and its dependencies (the repo also holds the
# upstream mbtcc packages, which the release does not ship): 33 s -> 21 s clean
moon build --target native --release limitc
# Re-link limitc with an rpath covering the common LLVM 19 locations, so one
# binary works with Debian/Ubuntu (apt.llvm.org), Fedora and Linuxbrew LLVM 19.
LINK=$(moon build --target native --release limitc --dry-run 2>/dev/null | grep -E "cc -o \S*limitc/limitc.exe" || true)
if [ -z "$LINK" ]; then touch limitc/paths.mbt; LINK=$(moon build --target native --release limitc --dry-run | grep -E "cc -o \S*limitc/limitc.exe"); fi
LINK=${LINK//\$MOON_HOME/$HOME/.moon}
LINK=${LINK//\'/}
RPATH="$LIBDIR:/usr/lib/llvm-19/lib:/usr/lib64/llvm19/lib:/usr/lib/llvm19/lib:/home/linuxbrew/.linuxbrew/opt/llvm@19/lib"
DYN="-L$LIBDIR -lLLVM-19 -lstdc++ -Wl,--enable-new-dtags,-rpath,$RPATH"
LINK=$(echo "$LINK" | sed -e "s# -L/usr/lib/llvm-19/lib -lLLVM-19 -lstdc++ -Wl,-rpath,/usr/lib/llvm-19/lib# $DYN#" -e "s#-o ./_build/native/release/build/limitc/limitc.exe#-o release-out/limitc#")
mkdir -p release-out
eval "$LINK"
strip release-out/limitc
pkg=release-out/limitc-$VER-linux-x86_64
rm -rf $pkg; mkdir -p $pkg/bin $pkg/share/limitc/include $pkg/share/limitc/third_party/mlgo/inlining-Oz-v1.2
cp release-out/limitc $pkg/bin/
cp include/*.h $pkg/share/limitc/include/
cp third_party/mlgo/inlining-Oz-v1.2/model.tflite $pkg/share/limitc/third_party/mlgo/inlining-Oz-v1.2/
cp LIMITC.md README.md LICENSE NOTICE THIRD_PARTY.md scripts/install.sh $pkg/
cp chibicc/LICENSE $pkg/LICENSE.chibicc
cp third_party/mlgo/README.md $pkg/share/limitc/third_party/mlgo/
tar -C release-out -czf $pkg.tar.gz $(basename $pkg)
cp scripts/get.sh release-out/get.sh
(cd release-out && sha256sum $(basename $pkg.tar.gz) get.sh > SHA256SUMS)
ls -la release-out/limitc $pkg.tar.gz
echo "NEEDED:"; readelf -d release-out/limitc | grep -E "NEEDED|RUNPATH"
