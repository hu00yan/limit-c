#!/bin/sh
# Build a .deb from the release tree produced by scripts/build-release.sh.
set -eu
cd "$(dirname "$0")/.."
ver=$(sed -n 's/^pub let version : String = "\(.*\)"/\1/p' limitc/paths.mbt)
src=release-out/limitc-$ver-linux-x86_64
[ -d "$src" ] || scripts/build-release.sh
d=release-out/deb/limitc_${ver}_amd64
rm -rf "$d"; mkdir -p "$d/DEBIAN" "$d/usr/bin" "$d/usr/share/doc/limitc"
cp "$src/bin/limitc" "$d/usr/bin/"
cp -r "$src/share/limitc" "$d/usr/share/limitc"
cp LIMITC.md "$d/usr/share/doc/limitc/" 2>/dev/null || true
size=$(du -sk "$d" | cut -f1)
cat > "$d/DEBIAN/control" <<CTL
Package: limitc
Version: $ver
Architecture: amd64
Maintainer: limitc developers <limitc@localhost>
Installed-Size: $size
Depends: libllvm19, libclang-rt-19-dev, libstdc++6, gcc | clang
Recommends: llvm-19, mold | lld-19
Suggests: bolt-19, linux-perf, libz3-4
Section: devel
Priority: optional
Description: limitc optimizing C/C++ compiler (MoonBit frontend, system LLVM 19)
 Single-binary C compiler with sanitizers (address, thread, memory,
 undefined), PGO/AutoFDO, BOLT post-link, Polly (with system LLVM),
 hot/cold splitting and an MLGO inliner. C++ sources go through clang++
 when it is installed.
CTL
dpkg-deb --root-owner-group --build "$d" release-out/ >/dev/null
ls -la release-out/limitc_${ver}_amd64.deb
