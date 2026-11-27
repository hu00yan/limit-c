#!/usr/bin/env bash
# Mixed C/C++: one module set, one optimisation pipeline, one link.
set -e
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/../.." && pwd)"
L="$(sh "$(cd "$(dirname "$0")/../.." && pwd)/scripts/limitc-path.sh")"
"$L" -v -O2 "$here/cpart.c" "$here/cxxpart.cpp" -o /tmp/limitc-mixed
/tmp/limitc-mixed
