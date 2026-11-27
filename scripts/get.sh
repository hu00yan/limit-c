#!/bin/sh
# One-line installer for a limitc release (Linux x86_64, needs LLVM 19):
#   curl -fsSL https://github.com/hu00yan/limit-c/releases/download/v0.1.0/get.sh | sh
# Downloads the release tarball, checks its SHA-256, installs into $PREFIX
# (default ~/.local). LLVM 19 itself is not downloaded; install.sh tells you
# the one command to install it if it is missing.
set -eu
REPO=${LIMITC_REPO:-hu00yan/limit-c}; VER=${LIMITC_VERSION:-0.1.0}; PREFIX=${PREFIX:-$HOME/.local}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
base="${LIMITC_BASE_URL:-https://github.com/$REPO/releases/download/v$VER}"; f="limitc-$VER-linux-x86_64.tar.gz"
curl -fsSL "$base/$f" -o "$t/$f"
curl -fsSL "$base/SHA256SUMS" -o "$t/SHA256SUMS"
(cd "$t" && grep " $f\$" SHA256SUMS | sha256sum -c -)
tar -C "$t" -xzf "$t/$f"
sh "$t/limitc-$VER-linux-x86_64/install.sh" --prefix "$PREFIX" "$t/limitc-$VER-linux-x86_64"
