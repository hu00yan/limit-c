# limitc — Limit-C on mbtcc

`limitc` is a C compiler driver written in MoonBit. It is a fork of
[mbtcc](https://github.com/Kaida-Amethyst/mbtcc). The upstream packages
(`lexer`, `parser`, `codegen`, `main`, …) are kept unchanged.

The working compiler lives in these packages:

| package | what it is |
|---|---|
| `cfront/` | C frontend. It is a MoonBit port of the chibicc architecture: preprocessor, tokenizer, parser and types. It emits LLVM IR text and also contains the profile linter (`lint.mbt`). |
| `include/` | Compiler headers: `stddef.h`, `stdarg.h`, `stdbool.h`, `stdalign.h`, `stdnoreturn.h`, `limits.h`, `float.h`. glibc supplies everything else. |
| `llvm/` | Native FFI to libLLVM-19 through its C API. It parses IR in process, links modules (LTO), runs the new pass manager, internalizes symbols and emits objects or assembly. |
| `profile/` | Reader for `limitc.toml`, written in MoonBit as a TOML subset. Each rule is set to `off`, `warn` or `error`. |
| `superopt/` | Souper-style integer superoptimizer in MoonBit. Equivalence is proved through z3's C API (`dlopen("libz3.so.4")`), not by running a z3 subprocess. |
| `mlgo/` | MLGO inlining advisor. It includes a TFLite flatbuffer reader and interpreter written in pure MoonBit, and it runs the official `inlining-Oz-v1.2` model. |
| `stoke/` | STOKE-style search over x86 XMM fragments, using exhaustive search plus MCMC. |
| `limitc/` | The driver executable. |

Python is not used anywhere in the compiler or the optimizer. The v0
prototype is still in `/workspace/limit-c`, and its `scripts/opt/*.py` were
ported into `superopt/`, `mlgo/` and `stoke/`.

## Pipeline

```
 .c  --cfront (MoonBit)--> LLVM IR text --+
                                          +-- LLVMParseIR --> LLVMLinkModules2 (one module = LTO)
 .cpp --clang++ -emit-llvm (interim)--> .bc

   --> [closed-world: internalize all but main]
   --> [--mlgo: sroa/early-cse/instcombine, MoonBit TFLite policy annotates
        every call site alwaysinline/noinline]
   --> LLVMRunPasses default<O2> (or the profile's opt.pipeline)
   --> [--superopt: harvest integer DAGs, test, prove with z3, rewrite,
        then instcombine/adce/simplifycfg]
   --> [--stoke: emit asm, search XMM fragments, report]
   --> TargetMachine emit .o  --> cc / c++ (system linker, interim)
```

C and C++ go through one optimize-and-link path. Their code meets in a
single LLVM module through `extern "C"`, so inlining crosses the language
boundary. The test for this is `tests/mixed/run_mixed.sh`.

## Driver flags

The usual compiler flags are supported: `-E -S -c -o -I -D -U -O0..3/s/z -l
-L -Wl, -pthread -march= -fwrapv -fcommon -fno-pic --emit-llvm`.

Limit-C adds these flags:

- `--profile F.toml`
- `--passes PIPE`
- `--no-lto`, which compiles each file separately.
- `--mlgo`
- `--superopt`
- `--stoke`
- `--closed-world`
- `-v`, which prints per-phase timings and optimizer stats.

## Profile (`limitc.toml`)

```toml
[profile]
name = "limit"
[rules]                       # each: "off" | "warn" | "error"
no-pointer-aliasing = "error" # pointer params get noalias; the linter flags aliasing calls
soa = "error"                 # AoS->SoA for [soa].structs; the linter rejects uses it can't transform
arena-only = "warn"           # flags malloc/calloc/realloc/free
const-globals = "warn"        # never-written globals become constant
closed-world = "error"        # internalize every symbol except main
[soa]
structs = ["Agent"]
[opt]
level = 3
pipeline = ""                 # optional custom new-PM pipeline
superopt = "off"              # same as --superopt
mlgo-inliner = "off"          # same as --mlgo
pgo-profile = ""              # parsed but NOT used yet
```

How the rule levels work:

- `warn` prints a diagnostic and still applies the transformation where it is safe.
- `error` makes a violation stop the compile.
- `off`, the default, means plain standard C.

The frontend acts as the linter. Each rule that passes becomes an assumption
that the optimizer is allowed to use.

## Measured results

Measurements were taken on 2026-11-26 at 18:11–18:15 PST. The box is shared:
the load average was about 12 on 8 cores, so the timings are noisy.

- `moon test --target native`: 179/179 pass. The count includes 4 profile
  tests, 3 superopt tests, 3 mlgo tests, 4 stoke tests and the upstream
  suites.
- `tests/run_ctest.sh` (107 C programs, output compared with gcc): 107/107.
- `tests/run_chibicc.sh` (chibicc's own test suite): 26/41. The remaining
  failures:
  - test chibicc-specific stack layout, `__va_area__`, inline asm against
    its own frame layout, or `#line` (gcc agrees with us on `#line`);
  - rely on float UB;
  - or need `stdatomic.h`, `&&label` static initializers, or complex
    designators.
- kphp-kdb:
  - `common/crc32.c`, `common/md5.c` and `common/kdb-data-common.c` with a
    smoke `main` compile, link and run. Their output is identical to gcc's
    (`tests/kphp/run_kphp.sh`).
  - `tests/kphp/compile_all.sh` compiles every kphp-kdb `*.c` at `-O2 -c`,
    one file at a time, sequentially. Of 320 files, limitc compiles 273, gcc
    267 and clang 267.
  - No file compiles with gcc but fails with limitc.
  - Over the 267 files that all three compile, the summed wall time is:
    limitc 60.7 s, gcc 60.8 s, clang 48.7 s. That makes limitc 1.00× gcc
    and 1.25× clang.
  - limitc does not compile the other 47 files either. They fail with gcc
    as well, because of missing generated headers (`TL/constants.h`, …).
  - The per-file numbers are in `tests/kphp/compile_all_times.csv`.
- Benchmark A (`benches/run_bench.sh`): 1e6 agents, 50 iterations; the
  numbers are medians from the second of two runs.
  - Hand-written AoS with gcc -O3 -march=native: 0.375 ms.
  - limitc with the default profile: 0.325 ms.
  - limitc with `limit.toml` (SoA + noalias): 0.252 ms.
  - aos/limit = 1.49×. Max absolute error is 0 in both variants.
  - In the first run the gcc median was noisy (0.490 ms), which gave
    aos/limit = 1.92×. Read the 1.49× figure as the representative one.
- Optimizers:
  - The superoptimizer proves and applies 2 rewrites that `default<O2>`
    missed in `tests/opt/superopt_cases.c`:
    `((x&y)<<1)+(x^y)-y` becomes `x`, and a 6-op expression becomes `0`.
    The program's output matches gcc's.
  - MLGO runs the official model on every call site. Its decisions are
    shown with `-v`.
  - STOKE finds `vmulss`+`vaddss` → `vfmadd231ss` in a leaf
    `x + v*dt` function.

## Interim and not done

- **Final link** uses the system `cc`/`c++` (GNU ld). This is interim: libLLD
  has no C API, so linking in process would need a C++ shim.
- **C++** is compiled by a `clang++ -emit-llvm` subprocess. This is by
  design, because clang++ is the C++ frontend. The bitcode is then optimized
  and linked in process with the C IR.
- **STOKE** only reports what it finds and does not rewrite code. FMA
  contraction changes rounding, so it matches only within a tolerance.
  The search space is the v0 one: 8 XMM ops, compared over random tests.
- **MLGO** applies its decisions as `alwaysinline`/`noinline` attributes
  before the standard pipeline runs. It does not replace LLVM's internal
  InlineAdvisor. The regalloc model is vendored but not used.
- **pgo-profile** is parsed but has no effect.
- **The superoptimizer** works on integer DAGs of depth ≤3 inside one basic
  block, and its candidate set is enumerated rather than synthesized
  (unlike Souper's CEGIS).
- **SoA** rewrites only `T *p` parameters indexed as `p[i].f`. The linter
  rejects other uses when the level is `error`.
