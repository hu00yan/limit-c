#!/usr/bin/env bash
# C<->Rust hot-loop benchmark: separate compilation vs limitc's merged
# module vs rustc+clang cross-language LTO (rustc -Clinker-plugin-lto +
# clang -flto / -flto=thin + lld, the setup rustc documents). Prints the best of 5 runs.
H="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$H/../../.." && pwd)"
L="$(sh "$root/scripts/limitc-path.sh")"; T=$(mktemp -d); REPS=${REPS:-100000}
NSL=$(rustc --edition 2021 --crate-type=staticlib -Copt-level=3 -Ctarget-cpu=native -Ccodegen-units=1 --print native-static-libs "$H/hot.rs" -o "$T/libhot.a" 2>&1 | sed -n 's/.*native-static-libs: //p')
clang-19 -O3 -march=native "$H/hot.c" "$T/libhot.a" $NSL -o "$T/sep_clang"
"$L" -O3 "$H/hot.c" "$T/libhot.a" $NSL -o "$T/sep_limitc"
"$L" -O3 "$H/hot.c" "$H/hot.rs" -o "$T/merged_limitc"
rustc --edition 2021 --crate-type=staticlib -Copt-level=3 -Ctarget-cpu=native -Ccodegen-units=1 -Clinker-plugin-lto "$H/hot.rs" -o "$T/libhotlto.a" 2>/dev/null
clang-19 -O3 -march=native -flto -fuse-ld=lld "$H/hot.c" "$T/libhotlto.a" $NSL -o "$T/xlto_full" 2>/dev/null
clang-19 -O3 -march=native -flto=thin -fuse-ld=lld "$H/hot.c" "$T/libhotlto.a" $NSL -o "$T/xlto_thin" 2>/dev/null
for b in sep_clang sep_limitc xlto_full xlto_thin merged_limitc; do
  out=$("$T/$b" 1 2>/dev/null); best=""
  for i in 1 2 3 4 5; do
    l=$("$T/$b" $REPS 2>&1 >/dev/null)
    best=$(printf '%s\n%s\n' "$best" "$l" | awk 'NF{for(k=1;k<=NF;k++) if($k=="s"){v[k]=$(k-1)}; tot=v[3]+v[6]+v[9]; if(min==""||tot<min){min=tot;line=$0}} END{print line}')
  done
  printf '%-14s %s   (check: %s)\n' "$b" "$best" "$out"
done
rm -rf "$T"
