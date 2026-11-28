#!/usr/bin/env bash
# Zig, Fortran (flang), D (LDC) and Swift merged with C into one LTO module.
# For each language present on the machine:
#  - output identical to a build with the language's own compiler + gcc, at
#    -O0/-O2/-O3/-Osuper/--no-lto;
#  - cross-language inlining both ways in the final binary (X_mix inlined
#    into C main, C c_square inlined into X_calls_c);
#  - a compiler with another LLVM major: warning, separate compilation, same output;
#  - aarch64: Zig cross-compiled and run under qemu; Fortran/D refused with
#    a message (their runtimes are per-target).
# A language whose compiler is missing is reported as skipped.
root="$(cd "$(dirname "$0")/../.." && pwd)"; H="$root/tests/langs"
L="$(sh "$root/scripts/limitc-path.sh")"
T=$(mktemp -d); pass=0; fail=0; skipped=""
ok() { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1"; [ -f "$T/log" ] && tail -5 "$T/log"; }
fn_dis() { objdump -d --no-show-raw-insn "$1" | awk -v f="<$2>:" '$2==f{p=1;next} p&&/^$/{exit} p'; }
check_lang() { # lang main.c src mixfn callsfn ref-bin [extra link args]
  local lang=$1 main=$2 src=$3 mix=$4 calls=$5 ref=$6; shift 6
  "$ref" > "$T/$lang.ref" 2>&1
  for o in -O0 -O2 -O3 -Osuper "--no-lto -O2"; do
    if "$L" $o "$H/$main" "$H/$src" -o "$T/$lang.l" "$@" 2>"$T/log" && "$T/$lang.l" > "$T/$lang.out" 2>&1 && cmp -s "$T/$lang.ref" "$T/$lang.out"; then ok "$lang $o"; else bad "$lang $o"; fi
  done
  "$L" -O2 "$H/$main" "$H/$src" -o "$T/$lang.inl" "$@" 2>"$T/log"
  if fn_dis "$T/$lang.inl" main | grep -q call && ! fn_dis "$T/$lang.inl" main | grep -q "call.*<$mix>"; then ok "$lang: $mix inlined into C main"; else bad "$lang: $mix inlined into C main"; fi
  if [ -n "$(fn_dis "$T/$lang.inl" $calls)" ] && ! fn_dis "$T/$lang.inl" $calls | grep -q "call.*<c_square>"; then ok "$lang: C c_square inlined into $calls"; else bad "$lang: c_square inlined into $calls"; fi
  if fn_dis "$ref" main | grep -q "call.*<$mix>"; then ok "$lang: reference build calls $mix"; else bad "$lang: reference build calls $mix"; fi
}
fake() { # name real-tool version-flag sed-expr: a wrapper reporting another LLVM major
  printf '#!/bin/sh\nif [ "$1" = "%s" ]; then %s "$@" | sed "%s"; else exec %s "$@"; fi\n' "$3" "$2" "$4" "$2" > "$T/$1"; chmod +x "$T/$1"
}
mismatch() { # lang env var fake main src ref [link args]
  local lang=$1 var=$2 tool=$3 main=$4 src=$5; shift 5
  if env "$var=$T/$tool" XDG_CACHE_HOME="$T/cache" "$L" -O2 "$H/$main" "$H/$src" -o "$T/$lang.mm" "$@" 2>"$T/log" && grep -q "uses LLVM 20, limitc uses LLVM 19" "$T/log" && "$T/$lang.mm" 2>&1 | cmp -s - "$T/$lang.ref"; then ok "$lang: LLVM 20 compiler -> warning, separate compilation, same output"; else bad "$lang: LLVM mismatch fallback"; fi
}
# --- Zig
if command -v zig >/dev/null && [ "$(zig version | cut -d. -f1-2)" = 0.14 ]; then
  zig build-obj -O ReleaseFast -lc -fPIC --cache-dir "$T/zc" "$H/zlib.zig" -femit-bin="$T/zref.o" 2>"$T/log" && gcc -O2 "$H/zmain.c" "$T/zref.o" -o "$T/zref"
  check_lang zig zmain.c zlib.zig zig_mix zig_calls_c "$T/zref"
  zig build-obj -O ReleaseFast -lc -fPIC --cache-dir "$T/zc" "$H/zrt.zig" -femit-bin="$T/zrt.o" 2>"$T/log" && zig cc -O2 "$H/zrtmain.c" "$T/zrt.o" -o "$T/zrtref" && "$T/zrtref" > "$T/zrt.ref"
  if "$L" -O2 "$H/zrtmain.c" "$H/zrt.zig" -o "$T/zrt" 2>"$T/log" && "$T/zrt" | cmp -s - "$T/zrt.ref" && ! nm "$T/zrt" | grep -qE " [TW] (memcpy|memset|sqrt|sin)$"; then ok "zig: compiler_rt helpers (i128/u256/f128) linked, libc memcpy not replaced"; else bad "zig compiler_rt"; fi
  fake zig20 zig version 's/^0\.14\./0.15./'
  mismatch zig LIMITC_ZIG zig20 zmain.c zlib.zig
  if command -v aarch64-linux-gnu-gcc >/dev/null; then
    . "$root/tests/aarch64/env.sh"
    if "$L" --target=aarch64-linux-gnu -O2 "$H/zmain.c" "$H/zlib.zig" -o "$T/za64" 2>"$T/log" && file "$T/za64" | grep -q aarch64 && $A64_RUN "$T/za64" 2>&1 | cmp -s - "$T/zig.ref"; then ok "zig: aarch64 cross, run under qemu"; else bad "zig aarch64"; fi
    if "$L" --target=aarch64-linux-gnu -O2 "$H/zrtmain.c" "$H/zrt.zig" -o "$T/zrta64" 2>"$T/log" && $A64_RUN "$T/zrta64" 2>&1 | cmp -s - "$T/zrt.ref"; then ok "zig: aarch64 compiler_rt helpers"; else bad "zig aarch64 compiler_rt"; fi
  fi
else skipped="$skipped zig(needs zig 0.14.x)"; fi
# --- Fortran
FL=$(command -v flang-new-19 || command -v flang-19 || true)
if [ -n "$FL" ]; then
  FRT="-L/usr/lib/llvm-19/lib -lFortranRuntime -lFortranDecimal -lstdc++ -lm"
  (cd "$T" && $FL -O2 -c "$H/flib.f90" -o fref.o) 2>"$T/log" && gcc -O2 "$H/fmain.c" "$T/fref.o" $FRT -o "$T/fref"
  check_lang fortran fmain.c flib.f90 f_scale f_calls_c "$T/fref"
  fake flang20 "$FL" --version 's/version 19\./version 20./'
  mismatch fortran LIMITC_FLANG flang20 fmain.c flib.f90
  if "$L" --target=aarch64-linux-gnu "$H/fmain.c" "$H/flib.f90" -o "$T/x" 2>"$T/log"; then bad "fortran aarch64 without runtime accepted"; elif grep -q "LIMITC_FLANG_RT" "$T/log"; then ok "fortran: aarch64 without a Flang runtime refused with a message"; else bad "fortran aarch64 message"; fi
else skipped="$skipped fortran(needs flang-19)"; fi
# --- D
if command -v ldc2 >/dev/null && ldc2 --version | grep -q "LLVM 19"; then
  ldc2 -O -c "$H/dlib.d" -of="$T/dref.o" 2>"$T/log" && gcc "$H/dmain.c" "$T/dref.o" -lphobos2-ldc -ldruntime-ldc -lpthread -ldl -lm -lz -o "$T/dref"
  check_lang d dmain.c dlib.d d_mix d_calls_c "$T/dref"
  fake ldc20 ldc2 --version 's/LLVM 19\./LLVM 20./'
  mismatch d LIMITC_LDC ldc20 dmain.c dlib.d
  if "$L" --target=aarch64-linux-gnu "$H/dmain.c" "$H/dlib.d" -o "$T/x" 2>"$T/log"; then bad "d aarch64 without runtime accepted"; elif grep -q "LIMITC_LDC_RT" "$T/log"; then ok "d: aarch64 without druntime refused with a message"; else bad "d aarch64 message"; fi
else skipped="$skipped d(needs ldc2 with LLVM 19)"; fi
# --- Swift (swift.org Linux toolchain 6.1/6.2, LLVM 19 based; PATH or $HOME/tools)
SW=$(command -v swiftc || ls -d "$HOME"/tools/swift-6.2*/usr/bin/swiftc 2>/dev/null | tail -1)
if [ -n "$SW" ] && "$SW" --version | grep -qE "Swift version 6\.[12]"; then
  export PATH="$(dirname "$SW"):$PATH"
  SX="-Xswiftc -import-objc-header -Xswiftc $H/sbridge.h"
  gcc -O2 -c "$H/smain.c" -o "$T/smain.o" && swiftc -O -parse-as-library -module-name slib -import-objc-header "$H/sbridge.h" "$H/slib.swift" "$T/smain.o" -o "$T/sref" 2>"$T/log"
  check_lang swift smain.c slib.swift sw_mix sw_calls_c "$T/sref" $SX
  printf '#!/bin/sh\nif [ "$1" = --version ]; then echo "Swift version 6.0.3 (swift-6.0.3-RELEASE)"; else exec %s "$@"; fi\n' "$SW" > "$T/swiftc60"; chmod +x "$T/swiftc60"
  if LIMITC_SWIFTC="$T/swiftc60" "$L" -O2 "$H/smain.c" "$H/slib.swift" $SX -o "$T/swift.mm" 2>"$T/log" && grep -q "is not built on LLVM 19" "$T/log" && "$T/swift.mm" 2>&1 | cmp -s - "$T/swift.ref"; then ok "swift: Swift 6.0 (LLVM 17) -> warning, separate compilation, same output"; else bad "swift: version fallback"; fi
  if "$L" --target=aarch64-linux-gnu "$H/smain.c" "$H/slib.swift" -o "$T/x" 2>"$T/log"; then bad "swift aarch64 accepted"; elif grep -q "needs a Swift SDK" "$T/log"; then ok "swift: aarch64 cross refused with a message"; else bad "swift aarch64 message"; fi
else skipped="$skipped swift(needs swiftc 6.1/6.2)"; fi
echo "langs (zig/fortran/d/swift): pass=$pass fail=$fail${skipped:+ skipped:$skipped}"; rm -rf "$T"; [ $fail = 0 ]
