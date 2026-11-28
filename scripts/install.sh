#!/bin/sh
# limitc installer (Linux x86_64 / aarch64). Copies limitc + its small data files into a
# prefix and checks that the system LLVM 19 it depends on is present.
# It does NOT install LLVM; if something is missing it prints the one
# command to run (see README "Install dependencies").
#   sh install.sh [--prefix DIR] [TARBALL | --from-source]
# Default prefix: $HOME/.local  ->  PREFIX/bin/limitc, PREFIX/share/limitc/
set -eu
PREFIX="${PREFIX:-$HOME/.local}"; SRC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2 ;;
    --prefix=*) PREFIX="${1#--prefix=}"; shift ;;
    --from-source) SRC="__source__"; shift ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) SRC="$1"; shift ;;
  esac
done

deps_cmd() {
  if [ -r /etc/os-release ]; then . /etc/os-release; fi
  case "${ID:-} ${ID_LIKE:-}" in
    *debian*|*ubuntu*)
      if apt-cache show libllvm19 >/dev/null 2>&1; then
        echo "sudo apt-get install -y libllvm19 libclang-rt-19-dev llvm-19 gcc"
      else  # older releases: LLVM 19 from apt.llvm.org
        echo "wget -qO- https://apt.llvm.org/llvm.sh | sudo bash -s -- 19 && sudo apt-get install -y libllvm19 libclang-rt-19-dev llvm-19 gcc"
      fi ;;
    *fedora*|*rhel*) echo "sudo dnf install -y llvm19-libs compiler-rt19 llvm19 gcc" ;;
    *) echo "install LLVM 19 (libLLVM.so.19.1) and its compiler-rt, e.g. 'brew install llvm@19' (Linuxbrew)" ;;
  esac
}
missing=""
ARCH=${LIMITC_ARCH:-$(uname -m)}; [ "$ARCH" = arm64 ] && ARCH=aarch64
[ "$(uname -s)" = Linux ] && { [ "$ARCH" = x86_64 ] || [ "$ARCH" = aarch64 ]; } || { echo "limitc supports Linux x86_64 and aarch64 (macOS: not supported)"; exit 1; }
llvm_ok=0
for d in /usr/lib/llvm-19/lib /usr/lib/$ARCH-linux-gnu /usr/lib64/llvm19/lib /usr/lib64 /home/linuxbrew/.linuxbrew/opt/llvm@19/lib; do
  [ -e "$d/libLLVM.so.19.1" ] && llvm_ok=1
done
[ $llvm_ok = 1 ] || missing="$missing libLLVM-19"
rt_ok=0
for f in /usr/lib/llvm-19/lib/clang/19/lib/linux/libclang_rt.asan-$ARCH.a /usr/lib/clang/19/lib/*/libclang_rt.asan*.a \
         /usr/lib64/llvm19/lib/clang/19/lib/*/libclang_rt.asan*.a /home/linuxbrew/.linuxbrew/opt/llvm@19/lib/clang/19/lib/*/libclang_rt.asan*.a; do
  [ -e "$f" ] && rt_ok=1
done
[ $rt_ok = 1 ] || missing="$missing compiler-rt-19(sanitizers/PGO)"
command -v cc >/dev/null 2>&1 || missing="$missing cc(linker-driver)"
if [ $llvm_ok = 0 ]; then
  echo "error: LLVM 19 is required but was not found. Install the dependencies with:"
  echo "  $(deps_cmd)"
  exit 1
fi
[ -z "$missing" ] || { echo "warning: missing:$missing"; echo "  install with: $(deps_cmd)"; }

here="$(cd "$(dirname "$0")" && pwd)"; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
if [ "$SRC" = "__source__" ]; then
  root="$(cd "$here/.." && pwd)"; bash "$root/scripts/build-release.sh" >/dev/null
  [ "$ARCH" = x86_64 ] || { echo "--from-source builds x86_64; for aarch64 use scripts/build-release-aarch64.sh"; exit 1; }
  SRC="$(ls "$root"/release-out/limitc-*-linux-x86_64.tar.gz | tail -1)"
elif [ -z "$SRC" ]; then
  [ -x "$here/bin/limitc" ] && SRC="$here" || { echo "usage: install.sh [--prefix DIR] TARBALL|--from-source"; exit 1; }
fi
if [ -d "$SRC" ]; then pkg="$SRC"; else tar -C "$tmp" -xzf "$SRC"; pkg="$(ls -d "$tmp"/limitc-*/ | head -1)"; fi
mkdir -p "$PREFIX/bin" "$PREFIX/share"
cp "$pkg/bin/limitc" "$PREFIX/bin/limitc"
rm -rf "$PREFIX/share/limitc"; cp -r "$pkg/share/limitc" "$PREFIX/share/limitc"
echo "installed: $("$PREFIX/bin/limitc" --version)"
case ":$PATH:" in *":$PREFIX/bin:"*) ;; *) echo "add to PATH: export PATH=\"$PREFIX/bin:\$PATH\"" ;; esac
