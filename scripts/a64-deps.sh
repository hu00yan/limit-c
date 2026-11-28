#!/bin/bash
# AArch64 build/test inputs that are not co-installable with the x86-64
# packages, extracted (not installed) into $A64_DEPS (default a64-deps/):
#   llvm/   llvm-19-dev:arm64 headers (building the aarch64 limitc)
#   rt/     libclang-rt-19-dev:arm64 (aarch64 compiler-rt: sanitizers, PGO)
#   bolt/   bolt-19 + libbolt-19-dev :arm64 (native-aarch64 BOLT test)
#   mimalloc-2.1.7/  sources (MoonBit runtime allocator)
# Needs: dpkg --add-architecture arm64 && apt update (apt-get download only).
# Prints nothing but errors; idempotent.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd)
D=${A64_DEPS:-$R/a64-deps}; mkdir -p "$D"; cd "$D"
get() { # dir pkgs...
  local dir=$1; shift
  [ -d "$dir" ] && return 0
  local t; t=$(mktemp -d "$D/dl.XXXX")
  (cd "$t" && apt-get download "$@" >/dev/null 2>&1) || { echo "a64-deps: apt-get download $* failed (dpkg --add-architecture arm64 && apt update?)" >&2; rm -rf "$t"; exit 1; }
  for f in "$t"/*.deb; do dpkg -x "$f" "$t/x"; done
  mv "$t/x" "$dir"; rm -rf "$t"
}
get llvm llvm-19-dev:arm64
grep -q 'LLVM_HOST_TRIPLE "aarch64' llvm/usr/lib/llvm-19/include/llvm/Config/llvm-config.h
get rt libclang-rt-19-dev:arm64
get bolt bolt-19:arm64 libbolt-19-dev:arm64
MI_VER=2.1.7; MI_SHA=0eed39319f139afde8515010ff59baf24de9e47ea316a315398e8027d198202d
if [ ! -d "mimalloc-$MI_VER" ]; then
  curl -fsSL "https://github.com/microsoft/mimalloc/archive/refs/tags/v$MI_VER.tar.gz" -o mi.tgz
  echo "$MI_SHA  mi.tgz" | sha256sum -c - >/dev/null
  tar -xzf mi.tgz && rm -f mi.tgz
fi
