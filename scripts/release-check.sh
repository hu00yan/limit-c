#!/bin/bash
# Local release gate (replaces CI). Run before tagging a release:
#   bash scripts/release-check.sh            # log: release-check.log
# 1. full regression: unit tests, moon prove, every end-to-end suite;
# 2. release build (tarball + get.sh + SHA256SUMS);
# 3. the README one-liner (get.sh) in a fresh bubblewrap sandbox: no source
#    tree, no MoonBit, empty $HOME, only the system's LLVM 19, release files
#    served over HTTP exactly as GitHub serves them.
# 3b. Rust/Zig/Fortran/D/Swift inputs and Nim/V/Cython/Vala generated C
#    (tests/rust, tests/langs, tests/transpiled), and a mixed C+Rust build in
#    the sandbox.
# 4. AArch64: cross-compiled tests run under qemu-user (ctest, ABI fuzz vs
#    aarch64-linux-gnu-gcc, sanitizers, optimisation matrix, Lua + sqlite),
#    the cross-built aarch64 release tarball, and its get.sh install in the
#    sandbox, run through binfmt qemu. Needs: qemu-user(-binfmt),
#    gcc/g++-aarch64-linux-gnu, arm64 multiarch libllvm19 + libbacktrace-dev.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); cd "$R"
export PATH="$HOME/.moon/bin:$PATH"
step() { echo; echo "=== $* ($(date '+%H:%M:%S'))"; }
step "unit tests"; sh scripts/unpack-models.sh; moon test --target native 2>&1 | tail -1
step "builds"; moon build --target native >/dev/null 2>&1; moon build --target native --release >/dev/null 2>&1
step "formal verification"
if command -v why3 >/dev/null; then moon prove vlayout 2>&1 | tail -2; else echo "why3 missing: apt-get install why3 z3"; exit 1; fi
step "end-to-end (debug and release compilers)"
for mode in debug release; do
  export LIMITC=$R/_build/native/$mode/build/limitc/limitc.exe; echo "-- $mode"
  bash tests/run_ctest.sh | tail -1
  for t in san/run_san pgo/run_pgo pgo/periodic_autofdo bolt/run_bolt opt/run_opt mixed/run_mixed \
           restricted/run_restricted restricted/run_ext fieldsplit/run_fieldsplit propeller/run_propeller neg/run_neg; do
    bash tests/$t.sh 2>&1 | tail -1
  done
  [ -d bench-src/kphp-kdb ] && bash tests/kphp/run_kphp.sh | tail -1 || echo "kphp: skipped (sh scripts/fetch-bench-sources.sh)"
  bash tests/bench/run_diff.sh
done
step "Rust, Zig, Fortran, D, Swift merged with C/C++; Nim/V/Cython/Vala generated C (release compiler)"
# needs rustc/cargo with LLVM 19, libstd-rust-dev:arm64, zig 0.14, flang-19, ldc,
# cython3 python3-dev valac libglib2.0-dev, and sh scripts/fetch-lang-toolchains.sh swift
export LIMITC=$R/_build/native/release/build/limitc/limitc.exe
bash tests/rust/run_rust.sh | tail -1
bash tests/langs/run_langs.sh | tail -1
bash tests/transpiled/run_transpiled.sh | tail -1
unset LIMITC
step "aarch64 (cross from x86-64, run under qemu-user)"
export LIMITC=$R/_build/native/release/build/limitc/limitc.exe
bash scripts/a64-deps.sh
a64=$(LC_TARGET=aarch64-linux-gnu bash tests/run_ctest.sh | tail -2); echo "$a64"; echo "$a64" | grep -q "fail=0"
bash tests/aarch64/run_abi.sh 20 60 2>&1 | tail -1
LIMITC_RT=$R/a64-deps/rt/usr/lib/llvm-19/lib/clang/19/lib/linux LC_TARGET=aarch64-linux-gnu bash tests/san/run_san.sh | tail -1
bash tests/aarch64/run_opts.sh | tail -1
bash tests/aarch64/run_bench.sh | tail -5
unset LIMITC
step "release build"; bash scripts/build-release.sh | tail -3
bash scripts/build-release-aarch64.sh | tail -3; cat release-out/SHA256SUMS
step "fresh-sandbox install via get.sh"
VER=$(sed -n 's/^pub let version : String = "\(.*\)"/\1/p' limitc/paths.mbt)
srv=$(mktemp -d); cp release-out/limitc-$VER-linux-x86_64.tar.gz release-out/limitc-$VER-linux-aarch64.tar.gz release-out/get.sh release-out/SHA256SUMS "$srv/"
port=$((20000 + RANDOM % 20000))
python3 -m http.server -d "$srv" -b 127.0.0.1 $port >/dev/null 2>&1 & pid=$!; trap 'kill $pid 2>/dev/null' EXIT; sleep 1
home=$(mktemp -d)
bwrap --ro-bind /usr /usr --ro-bind /etc /etc --symlink usr/lib /lib --symlink usr/lib64 /lib64 --symlink usr/bin /bin \
  --proc /proc --dev /dev --tmpfs /tmp --bind "$home" /home/u --setenv HOME /home/u --setenv PATH /usr/bin \
  --unsetenv LIMITC --chdir /home/u --die-with-parent \
  sh -c "set -e
    curl -fsSL http://127.0.0.1:$port/get.sh | LIMITC_BASE_URL=http://127.0.0.1:$port LIMITC_VERSION=$VER sh
    export PATH=/home/u/.local/bin:\$PATH
    limitc --version
    printf '#include <stdio.h>\nint main(void){puts(\"hello from limitc\");return 0;}\n' > h.c
    limitc -O2 h.c -o h && ./h
    limitc -Osuper h.c -o h2 && ./h2
    printf '#include <stdlib.h>\nint main(void){int*p=malloc(4);free(p);return p[0];}\n' > a.c
    limitc -fsanitize=address a.c -o a && ! ./a 2>/dev/null && echo 'asan: caught use-after-free'
    printf '#[no_mangle] pub extern \"C\" fn rs_add(a: i64, b: i64) -> i64 { a + b }\n' > lib.rs
    printf '#include <stdio.h>\nlong rs_add(long, long);\nint main(void){printf(\"rust says %%ld\\\\n\", rs_add(40, 2));return 0;}\n' > m.c
    limitc -O2 m.c lib.rs -o mr && ./mr
    test ! -e /workspace && echo 'sandbox: no source tree, no MoonBit'"
step "fresh-sandbox install via get.sh: aarch64 tarball, run through binfmt qemu-aarch64"
[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || { echo "binfmt qemu-aarch64 not registered (apt install qemu-user-binfmt)"; exit 1; }
home=$(mktemp -d); mkdir -p "$home/shim"
printf '#!/bin/sh\nexec aarch64-linux-gnu-gcc "$@"\n' > "$home/shim/cc"; chmod +x "$home/shim/cc"
cat > "$home/h.c" <<'C'
#include <stdio.h>
struct H { double a, b, c; };   /* HFA + variadic + binary128 long double */
static double f(struct H h, ...) { return h.a + h.b + h.c; }
int main(void) { struct H h = {1, 2, 3}; long double x = 1.0L / 3;
  printf("hello from aarch64 limitc %g %d %.30Lf\n", f(h, 1), (int)sizeof(long double), x); return 0; }
C
bwrap --ro-bind /usr /usr --ro-bind /etc /etc --symlink usr/lib /lib --symlink usr/lib64 /lib64 --symlink usr/bin /bin \
  --proc /proc --dev /dev --tmpfs /tmp --bind "$home" /home/u --setenv HOME /home/u --setenv PATH /home/u/shim:/usr/bin \
  --unsetenv LIMITC --unsetenv QEMU_LD_PREFIX --chdir /home/u --die-with-parent \
  sh -c "set -e
    curl -fsSL http://127.0.0.1:$port/get.sh | LIMITC_ARCH=aarch64 LIMITC_BASE_URL=http://127.0.0.1:$port LIMITC_VERSION=$VER sh
    export PATH=/home/u/.local/bin:\$PATH
    file -L /home/u/.local/bin/limitc | grep -o 'ARM aarch64'
    limitc --version
    limitc -O2 h.c -o h && file h | grep -o 'ARM aarch64' && ./h
    limitc -Osuper h.c -o h2 && ./h2
    test ! -e /workspace && echo 'sandbox: no source tree, no MoonBit'"
echo; echo "RELEASE CHECK: PASS ($(date))"
