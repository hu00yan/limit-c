#!/bin/sh
# Nim 2.2.4 and V 0.5.2 for tests/transpiled (not in Debian): unpacked into
# $HOME/tools, checksums pinned. Cython and Vala come from apt.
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
