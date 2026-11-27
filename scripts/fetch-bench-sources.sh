#!/bin/sh
# Download the third-party benchmark sources into bench-src/ (git-ignored).
# Nothing here is vendored in the repository:
#   Lua 5.4.7 + test suite (MIT), sqlite 3.46.1 amalgamation + speedtest1.c
#   (public domain), kphp-kdb (GPL-2.0 / LGPL-2.1; only used as compile-time
#   test input, never distributed with limitc).
set -e
D=${BENCH_SRC:-$(cd "$(dirname "$0")/.." && pwd)/bench-src}
mkdir -p "$D" && cd "$D"
get() { [ -f "$2" ] || curl -fsSL "$1" -o "$2"; }
get https://www.lua.org/ftp/lua-5.4.7.tar.gz lua-5.4.7.tar.gz
get https://www.lua.org/tests/lua-5.4.7-tests.tar.gz lua-5.4.7-tests.tar.gz
[ -d lua-5.4.7 ] || tar xzf lua-5.4.7.tar.gz
[ -d lua-5.4.7-tests ] || tar xzf lua-5.4.7-tests.tar.gz
get https://www.sqlite.org/2024/sqlite-amalgamation-3460100.zip sqlite-amalgamation-3460100.zip
[ -d sqlite-amalgamation-3460100 ] || unzip -q sqlite-amalgamation-3460100.zip
get https://raw.githubusercontent.com/sqlite/sqlite/version-3.46.1/test/speedtest1.c speedtest1.c
[ -d kphp-kdb ] || git clone --depth 1 https://github.com/VKCOM/kphp-kdb.git kphp-kdb
echo "benchmark sources in $D"
