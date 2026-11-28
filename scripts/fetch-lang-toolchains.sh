#!/bin/sh
# Toolchains for tests/transpiled and the Swift part of tests/langs that are
# not in Debian: Nim 2.2.4, V 0.5.2 and the swift.org Swift 6.2.3 toolchain
# (about 1 GB; LLVM 19 based), unpacked into $HOME/tools, checksums pinned.
# Zig 0.14.x, flang-19, LDC, Cython and Vala come from apt or ziglang.org.
#   sh scripts/fetch-lang-toolchains.sh          # Nim + V
#   sh scripts/fetch-lang-toolchains.sh swift    # + Swift
set -eu
d="$HOME/tools"; mkdir -p "$d"; cd "$d"
get() { # url file sha256
  [ -f "$2" ] || curl -fsSL "$1" -o "$2"
  echo "$3  $2" | sha256sum -c - >/dev/null
}
get https://nim-lang.org/download/nim-2.2.4-linux_x64.tar.xz nim.tar.xz 791802138aaf19c8579232c50b4998ce2ae2928b791127ce5b4ef3c7af53fb46
[ -x nim-2.2.4/bin/nim ] || tar xf nim.tar.xz
get https://github.com/vlang/v/releases/download/0.5.2/v_linux.zip v.zip 86caf9e70c3342d48ef19eb4f6c47b709f18c90ae86255520d5c29df6b482e23
[ -x v/v ] || unzip -q v.zip
echo "nim: $d/nim-2.2.4/bin/nim  v: $d/v/v"
if [ "${1:-}" = swift ]; then
  get https://download.swift.org/swift-6.2.3-release/debian12/swift-6.2.3-RELEASE/swift-6.2.3-RELEASE-debian12.tar.gz swift.tgz d47b7416f68e75b3b8ed538c939dc6e5a9e9a8de2d605389661d2ef31e75b772
  [ -x swift-6.2.3-RELEASE-debian12/usr/bin/swiftc ] || tar xzf swift.tgz
  echo "swift: $d/swift-6.2.3-RELEASE-debian12/usr/bin/swiftc"
fi
