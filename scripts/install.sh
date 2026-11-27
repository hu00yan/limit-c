#!/bin/sh
# limitc installer.
#   sh install.sh [--prefix DIR] [TARBALL|URL]   install a release tarball
#   sh install.sh [--prefix DIR] --from-source   build from this checkout (needs moon + llvm-19 dev)
# Default prefix: $HOME/.local (no root needed). Installs:
#   PREFIX/bin/limitc            single static-LLVM binary (glibc-only deps)
#   PREFIX/lib/limitc/{include,rt,third_party}  headers, compiler-rt, MLGO model
# Runtime requirements: a C toolchain for linking (cc + binutils + libc dev),
# like every compiler driver. Optional: mold/lld (faster link), llvm-19 tools
# (llvm-profdata for PGO merging, llvm-bolt, llvm-symbolizer), perf, libz3.
set -eu
PREFIX="${PREFIX:-$HOME/.local}"
SRC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2 ;;
    --prefix=*) PREFIX="${1#--prefix=}"; shift ;;
    --from-source) SRC="__source__"; shift ;;
    *) SRC="$1"; shift ;;
  esac
done
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
if [ "$SRC" = "__source__" ]; then
  root="$(cd "$here/.." && pwd)"
  "$root/scripts/build-release.sh" >/dev/null
  SRC="$(ls "$root"/release-out/limitc-*-linux-x86_64.tar.gz | tail -1)"
elif [ -z "$SRC" ]; then
  if [ -x "$here/bin/limitc" ]; then SRC="$here"; else
    SRC="https://github.com/${LIMITC_REPO:-limit-c/limitc}/releases/latest/download/limitc-linux-x86_64.tar.gz"; fi
fi
case "$SRC" in
  http*://*) curl -fsSL "$SRC" -o "$tmp/l.tgz"; SRC="$tmp/l.tgz" ;;
esac
if [ -d "$SRC" ]; then pkg="$SRC"; else tar -C "$tmp" -xzf "$SRC"; pkg="$(ls -d "$tmp"/limitc-*/ | head -1)"; fi
mkdir -p "$PREFIX/bin" "$PREFIX/lib"
cp "$pkg/bin/limitc" "$PREFIX/bin/limitc"
rm -rf "$PREFIX/lib/limitc"; cp -r "$pkg/lib/limitc" "$PREFIX/lib/limitc"
echo "installed: $("$PREFIX/bin/limitc" --version)"
case ":$PATH:" in *":$PREFIX/bin:"*) ;; *) echo "add to PATH: export PATH=\"$PREFIX/bin:\$PATH\"" ;; esac
