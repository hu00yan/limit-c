#!/bin/bash
# Local release gate (replaces CI). Run before tagging a release:
#   bash scripts/release-check.sh            # log: release-check.log
# 1. full regression: unit tests, moon prove, every end-to-end suite;
# 2. release build (tarball + get.sh + SHA256SUMS);
# 3. the README one-liner (get.sh) in a fresh bubblewrap sandbox: no source
#    tree, no MoonBit, empty $HOME, only the system's LLVM 19, release files
#    served over HTTP exactly as GitHub serves them.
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
unset LIMITC
step "release build"; bash scripts/build-release.sh | tail -3; cat release-out/SHA256SUMS
step "fresh-sandbox install via get.sh"
VER=$(sed -n 's/^pub let version : String = "\(.*\)"/\1/p' limitc/paths.mbt)
srv=$(mktemp -d); cp release-out/limitc-$VER-linux-x86_64.tar.gz release-out/get.sh release-out/SHA256SUMS "$srv/"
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
    test ! -e /workspace && echo 'sandbox: no source tree, no MoonBit'"
echo; echo "RELEASE CHECK: PASS ($(date))"
