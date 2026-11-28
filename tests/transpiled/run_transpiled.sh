#!/usr/bin/env bash
# Languages that compile to C: their generated C built by limitc must print
# what the language's own build prints. Nim and V are looked up in PATH, then
# in $HOME/tools (sh scripts/fetch-lang-toolchains.sh); Cython and Vala come from apt
# (cython3 python3-dev, valac libglib2.0-dev). Missing toolchains are skipped.
root="$(cd "$(dirname "$0")/../.." && pwd)"; H="$root/tests/transpiled"
L="$(sh "$root/scripts/limitc-path.sh")"
T=$(mktemp -d); pass=0; fail=0; skipped=""
tool() { command -v "$1" 2>/dev/null || { [ -x "$2" ] && echo "$2"; }; }
cmp_run() { # name ref-binary limitc-args...
  local n=$1 ref=$2; shift 2
  "$ref" > "$T/$n.ref" 2>&1
  for o in -O2 -Osuper; do
    if "$L" $o "$@" -o "$T/$n.l" 2>"$T/log" && "$T/$n.l" > "$T/$n.out" 2>&1 && cmp -s "$T/$n.ref" "$T/$n.out"; then
      pass=$((pass+1)); echo "PASS $n $o"
    else fail=$((fail+1)); echo "FAIL $n $o"; tail -3 "$T/log"; diff "$T/$n.ref" "$T/$n.out" | head -4; fi
  done
}
NIM=$(tool nim "$HOME/tools/nim-2.2.4/bin/nim")
if [ -n "$NIM" ]; then
  cp "$H/prog.nim" "$T/" && (cd "$T" && "$NIM" c -d:release --hints:off --nimcache:"$T/nimref" -o:"$T/nim.ref.bin" prog.nim >/dev/null &&
    "$NIM" c --compileOnly -d:release --hints:off --nimcache:"$T/nimc" prog.nim >/dev/null)
  cmp_run nim "$T/nim.ref.bin" -fno-strict-aliasing -I"$(dirname "$(dirname "$NIM")")/lib" "$T"/nimc/*.c
else skipped="$skipped nim"; fi
V=$(tool v "$HOME/tools/v/v")
if [ -n "$V" ]; then
  VR=$(dirname "$(readlink -f "$V")")
  "$V" -prod -o "$T/v.ref.bin" "$H/prog.v" >/dev/null && "$V" -prod -o "$T/v.c" "$H/prog.v" >/dev/null
  cmp_run v "$T/v.ref.bin" -fwrapv -fno-strict-aliasing -w -DGC_THREADS=1 -DTHREAD_LOCAL_ALLOC=1 -DGC_BUILTIN_ATOMIC=1 \
    -DALL_INTERIOR_POINTERS=1 -D_DEFAULT_SOURCE -I"$VR/thirdparty/libgc/include" "$T/v.c" "$VR/thirdparty/libgc/gc.c" -ldl -lpthread -lm
else skipped="$skipped v"; fi
if command -v cython3 >/dev/null && command -v python3-config >/dev/null; then
  cython3 --embed -3 "$H/prog.pyx" -o "$T/cy.c" && gcc -O2 "$T/cy.c" $(python3-config --includes) $(python3-config --embed --ldflags) -o "$T/cy.ref.bin"
  # Python 3.13's headers pick their GCC atomics only for GCC >= 4.8; limitc
  # reports 4.2 but implements those __atomic builtins.
  cmp_run cython "$T/cy.ref.bin" -D_Py_USE_GCC_BUILTIN_ATOMICS=1 "$T/cy.c" $(python3-config --includes) $(python3-config --embed --ldflags)
else skipped="$skipped cython"; fi
if command -v valac >/dev/null && pkg-config --exists glib-2.0 gobject-2.0; then
  (cd "$T" && cp "$H/prog.vala" . && valac -C prog.vala && valac -X -O2 -o vala.ref.bin prog.vala) >/dev/null 2>&1
  cmp_run vala "$T/vala.ref.bin" "$T/prog.c" $(pkg-config --cflags --libs glib-2.0 gobject-2.0)
else skipped="$skipped vala"; fi
echo "transpiled (nim/v/cython/vala -> C): pass=$pass fail=$fail${skipped:+ skipped:$skipped}"; rm -rf "$T"; [ $fail = 0 ]
