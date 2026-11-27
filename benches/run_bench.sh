#!/usr/bin/env bash
# Benchmark A: 1e6-agent env-step.
#   aos_gcc        : handwritten AoS, gcc -O3 -march=native
#   limitc_default : env_step.c through limitc, default profile (plain C), -O3
#   limitc_limit   : same source through limitc --profile limit.toml (SoA + noalias)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
L="$(sh "$(cd "$(dirname "$0")/.." && pwd)/scripts/limitc-path.sh")"
run="${TMPDIR:-/tmp}/limitc-bench"; mkdir -p "$run"
N="${N_AGENTS:-1000000}"; ITERS="${N_ITERS:-50}"
"$L" -O3 -c "$here/env_step.c" -Denv_step=env_step_default -o "$run/default.o"
"$L" --profile "$here/limit.toml" -c "$here/env_step.c" -Denv_step=env_step_limit -o "$run/limit.o"
gcc -O3 -std=c11 -march=native -c "$here/env_step_aos.c" -o "$run/aos.o"
gcc -O3 -std=c11 -march=native -c "$here/harness.c" -o "$run/harness.o" -DN_AGENTS="$N" -DN_ITERS="$ITERS"
gcc -o "$run/bench_a" "$run/harness.o" "$run/default.o" "$run/limit.o" "$run/aos.o" -lm
nm "$run/limit.o" | grep env_step
objdump -d --no-show-raw-insn "$run/limit.o" | grep -cE "vmulps|vfmadd...ps" | sed 's/^/limit: packed-float SIMD instrs: /'
objdump -d --no-show-raw-insn "$run/default.o" | grep -cE "vmulps|vfmadd...ps" | sed 's/^/default: packed-float SIMD instrs: /'
"$run/bench_a" | tee "$run/bench_a.txt"
