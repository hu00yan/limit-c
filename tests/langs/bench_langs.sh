#!/usr/bin/env bash
# Runtime of the cross-language hot loop (C main calling a small Zig/Fortran/
# D/Swift function ITERS times): the language's own compiler + gcc -O2 (two
# separately optimised objects) vs limitc -O2 (one LTO module). Best of 5.
root="$(cd "$(dirname "$0")/../.." && pwd)"; H="$root/tests/langs"
L="$(sh "$root/scripts/limitc-path.sh")"; T=$(mktemp -d); N=${ITERS:-200000000}
best() { python3 -c 'import subprocess,sys,time
b=1e9
for _ in range(5):
    t=time.perf_counter(); subprocess.run([sys.argv[1]],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL); b=min(b,time.perf_counter()-t)
print("%.3f"%b)' "$1"; }
row() { printf "%-8s separate %s s   limitc %s s\n" "$1" "$(best "$2")" "$(best "$3")"; }
D="-DITERS=$N"
zig build-obj -O ReleaseFast -lc -fPIC --cache-dir "$T/zc" "$H/zlib.zig" -femit-bin="$T/z.o" && gcc -O2 $D "$H/zmain.c" "$T/z.o" -o "$T/zs" && "$L" -O2 $D "$H/zmain.c" "$H/zlib.zig" -o "$T/zl" && row zig "$T/zs" "$T/zl"
FL=$(command -v flang-new-19); FRT="-L/usr/lib/llvm-19/lib -lFortranRuntime -lFortranDecimal -lstdc++ -lm"
(cd "$T" && $FL -O2 -c "$H/flib.f90" -o f.o) && gcc -O2 $D "$H/fmain.c" "$T/f.o" $FRT -o "$T/fs" && "$L" -O2 $D "$H/fmain.c" "$H/flib.f90" -o "$T/fl" && row fortran "$T/fs" "$T/fl"
ldc2 -O3 -c "$H/dlib.d" -of="$T/d.o" && gcc -O2 $D "$H/dmain.c" "$T/d.o" -lphobos2-ldc -ldruntime-ldc -lpthread -ldl -lm -lz -o "$T/ds" && "$L" -O2 $D "$H/dmain.c" "$H/dlib.d" -o "$T/dl" && row d "$T/ds" "$T/dl"
SW=$(command -v swiftc || ls -d "$HOME"/tools/swift-6.2*/usr/bin/swiftc 2>/dev/null | tail -1)
if [ -n "$SW" ]; then export PATH="$(dirname "$SW"):$PATH"
  gcc -O2 $D -c "$H/smain.c" -o "$T/sm.o" && swiftc -O -parse-as-library -module-name slib -import-objc-header "$H/sbridge.h" "$H/slib.swift" "$T/sm.o" -o "$T/ss" &&
  "$L" -O2 $D "$H/smain.c" "$H/slib.swift" -Xswiftc -import-objc-header -Xswiftc "$H/sbridge.h" -o "$T/sl" && row swift "$T/ss" "$T/sl"; fi
rm -rf "$T"
