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

Toolchain features (all driven by limitc flags, in-process where LLVM allows):

| flag | what happens |
|---|---|
| `-g`, `-g1`, `-gline-tables-only` | DWARF (DICompileUnit/DISubprogram/`!dbg` on every instruction) from cfront |
| `-fsanitize=address,thread,memory,undefined` (+`-fno-sanitize-recover`) | ASan/TSan/MSan are LLVM passes run in process; UBSan checks (signed overflow, div/rem, shifts) are emitted by cfront with clang-ABI handler data; compiler-rt runtimes linked like clang does (`tests/san/run_san.sh`, 14/14) |
| `-fprofile-generate[=DIR]` / `-fprofile-use[=DIR\|F.profdata]` | IR instrumentation PGO through `PassBuilder` + `PGOOptions` (clang-equivalent placement); `.profraw` merging is done in process (`llvm/llvm_pb.cpp`, no `llvm-profdata` needed) |
| `-fprofile-sample-use=F` / `-fauto-profile=F`, `limitc --perf2prof` | AutoFDO. `--perf2prof` is a MoonBit converter from `perf script` (cpu-clock samples, no LBR needed) to an LLVM sample profile; `tests/pgo/periodic_autofdo.sh` shows the periodic collect → recompile loop |
| profile `opt.pgo-profile = "x.profdata"\|"x.prof"` | now effective (instrumented or sample profile) |
| `--bolt-train="CMD {}"`, `--bolt-instrument`, `--bolt-profile=F` | post-link BOLT (`llvm-bolt`): instrument, train, optimise (ext-tsp, cdsort, function splitting, ICF). Functions BOLT cannot rewrite (computed goto) are skipped automatically |
| `-fuse-ld=mold\|lld\|gold\|bfd` | default: the fastest installed (mold > lld > gold > bfd); with BOLT, lld/bfd (BOLT can't parse mold's PLT) |
| `--polly` / `opt.polly` | Polly (tiling, stripmine vectorizer) — only with the system-libLLVM build, see below |
| `--hot-cold-split`, `-fsplit-machine-functions` | LLVM hot/cold IR splitting / MFS (MFS needs a profile) |
| `opt.field-reorder` | struct fields laid out by alignment (padding minimised; first field fixed; skipped for packed structs and system headers) |
| `--superopt` | Souper-style: enumerative synthesis (cost ≤ 2, observational-equivalence pruning, constants from examples), proofs via z3 |
| `--stoke`, `-ffp-contract=fast`, `-ffast-math`, `-Ofast`, `opt.stoke-apply` | STOKE search reports; its FMA rewrite is applied only under an explicit contract/fast-math option |
| `-fno-strict-aliasing` | turns off the clang-compatible TBAA metadata cfront now emits |
| `--mlgo-regalloc` | NOT available: needs an LLVM built with the TFLite/AOT regalloc advisor; prints that |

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
pgo-profile = ""              # .profdata (instrumented) or sample profile
polly = "off"                 # also: hot-cold-split, split-machine-functions,
field-reorder = "off"         #       fast-math, stoke-apply
```

How the rule levels work:

- `warn` prints a diagnostic and still applies the transformation where it is safe.
- `error` makes a violation stop the compile.
- `off`, the default, means plain standard C.

The frontend acts as the linter. Each rule that passes becomes an assumption
that the optimizer is allowed to use.


## Distribution

Architecture (decided by what actually links):

- **One static binary** `limitc` (≈49 MB stripped; dynamic deps: glibc only).
  libLLVM 19 (x86 target, passes, instrumentation, ProfileData) is linked
  statically from `llvm-config --link-static`; libstdc++/zlib/zstd static.
  The compiler headers and the MLGO model are embedded in the binary and
  unpacked once to `~/.cache/limitc-<ver>` when no installed data dir exists.
- **Installed layout** (`PREFIX/bin/limitc`, `PREFIX/lib/limitc/{include,rt,third_party}`):
  `rt/` carries the compiler-rt archives (asan/tsan/msan/ubsan/profile, 12 MB),
  so sanitizers and PGO work with no LLVM installed.
- **Still external** (like any compiler driver): `cc` + binutils + libc dev
  files for the final link; optional mold/lld, `llvm-bolt` and
  `llvm-symbolizer` (from LLVM 19) for BOLT/AutoFDO, `perf`, `libz3.so.4`
  (`--superopt`, dlopen'ed). Polly has no static library in Debian's LLVM, so
  the static release has no Polly; the dev build (`moon build`, links the
  system libLLVM-19.so) does.
- Data dir search: `$LIMITC_ROOT`, `<exe>/../lib/limitc`, embedded copy,
  then the source tree.

Files:

- `scripts/build-release.sh` → `release-out/limitc` and
  `release-out/limitc-<ver>-linux-x86_64.tar.gz`.
- `scripts/install.sh [--prefix DIR] [TARBALL|URL|--from-source]` (default `~/.local`).
- `scripts/package-deb.sh` → `release-out/limitc_<ver>_amd64.deb`.
- `packaging/homebrew/limitc.rb` (Linux x86_64; `--HEAD` builds from source),
  `packaging/nix/default.nix`. URLs/sha256 are placeholders until a GitHub
  release exists (nothing has been pushed).
- `.github/workflows/ci.yml`: ubuntu-24.04 + apt.llvm.org LLVM 19 + MoonBit,
  `moon test`, the e2e suites, release tarball + .deb, a clean-prefix install
  check with `/usr/lib/llvm-19` moved away, artifacts attached to releases.
  It has not run (no push).

Verified clean install: in a bubblewrap sandbox with `/usr/lib/llvm-19`,
`/workspace`, `$HOME` and `~/.moon` hidden, `install.sh --prefix /opt/pfx`
from the tarball, then: `--version`; Lua 5.4.7 built and run; sqlite
speedtest1 `--verify` hash identical to gcc's; ASan, UBSan and TSan each catch
their bug; `-fprofile-generate` → run → `-fprofile-use=DIR` works.
The `.deb` was checked with `dpkg-deb --info/-x` (not installed system-wide on
the shared box).

**macOS / Apple Silicon: not supported.** cfront lowers calls with the
x86-64 SysV ABI and the driver emits ELF/glibc link lines. A port needs
AArch64 (AAPCS64/Darwin) ABI lowering, a Mach-O link line (ld64 +
`xcrun --show-sdk-path`) and an arm64 static LLVM. The Homebrew formula is
therefore `depends_on :linux`.

Note: limitc's default `-march` is `native` (gcc/clang default to x86-64).
Pass `-march=x86-64-v2` (or similar) for binaries meant for other machines.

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

## Benchmarks vs gcc 14 / clang 19 (2026-11-26, 19:28–19:40 PST)

Shared box, 8 cores, load average 4.8 at the start rising to 10–12 (other
jobs). One benchmark process at a time, variants interleaved per round,
MIN wall time reported. Differences under ~5% are within noise here.
All builds `-O3 -march=native`; Lua gcc/clang use `-flto` (limitc is always
whole-program). PGO trains on a different workload than the one measured.
BOLT for gcc/clang was applied by hand with the same llvm-bolt options
limitc uses. limitc = the shipped static release binary.
Scripts: `benches/lua/build_all.sh`, `benches/sqlite/build_all.sh`,
`benches/bench_all.sh` (log of this run: numbers below).

Lua 5.4.7 (trained on the official test suite; all variants pass it), ms:

| variant | fib | binarytrees | nbody | spectral | strings | total |
|---|---|---|---|---|---|---|
| gcc | 97 | 1664 | 645 | 338 | 153 | 2897 |
| clang | 110 | 1557 | 464 | 343 | 148 | 2622 |
| limitc | 110 | 1622 | 449 | 324 | 168 | 2673 |
| gcc PGO | 103 | 1671 | 513 | 295 | 171 | 2753 |
| clang PGO | 109 | 1689 | 517 | 367 | 147 | 2829 |
| limitc PGO | 110 | 1571 | 506 | 333 | 150 | 2670 |
| gcc PGO+BOLT | 99 | 1556 | 499 | 286 | 149 | 2589 |
| clang PGO+BOLT | 109 | 1636 | 518 | 365 | 141 | 2769 |
| **limitc PGO+BOLT** | 112 | 1534 | 439 | 326 | 143 | **2554** |

limitc PGO+BOLT is the fastest total, but only 1.4% ahead of gcc PGO+BOLT
(noise level). Without profiles clang is 2% ahead of limitc; gcc wins `fib`.

sqlite 3.46.1 speedtest1 `--size 60 --memdb` (PGO trained at `--size 10`;
all `--verify` hashes identical), MIN of 7, ms (second run; first run in
parentheses, at higher load):

| gcc | clang | limitc | gcc PGO | clang PGO | limitc PGO | limitc PGO+BOLT |
|---|---|---|---|---|---|---|
| 968 (1042) | 932 (1044) | 977 (1082) | 964 (1066) | 846 (939) | **817** (865) | **813** (873) |

Without a profile limitc is 1–5% behind gcc/clang; with PGO it is ~3–8%
ahead of clang PGO and ~15% ahead of gcc PGO in both runs.

kphp-kdb `common/crc32.c` + `md5.c` microbench (`benches/kphp/micro.c`), ms:
crc32 gcc 483 / clang 543 / limitc 530; crc64 753 / 710 / 709;
md5 686 / 611 / 591. Same checksums. gcc wins crc32; limitc wins md5.

Benchmark A (1e6-agent env-step): gcc AoS 0.398 ms median, limitc default
0.374, limitc `limit.toml` (SoA + noalias) 0.269 → 1.48× over gcc.

matmul N=1024 naive (`benches/matmul/mm.c`), ms: gcc 503, clang 4090,
limitc 4121, limitc `--polly` (dev build) 207. Without Polly limitc ≈ clang
and gcc is 8× faster on this loop nest (gcc interchanges/vectorizes it;
LLVM does not). Polly beats gcc 2.4×, but Polly is not in the static release.

Compile time, kphp-kdb, every file `-O2 -c`, sequential: over the 267 files
all three compile, limitc 61.8 s, gcc 66.2 s, clang 53.9 s (limitc 0.93× gcc,
1.15× clang). limitc compiles 273/320, gcc and clang 267.

Other measurements (earlier this session, same box):
- AutoFDO (perf cpu-clock, no LBR) on Lua: no measurable gain
  (2792/2828 ms vs ≈2600 ms without) — the pipeline works, the profile
  quality without LBR is not good enough here.
- `opt.field-reorder`: synthetic struct 48 → 32 bytes, 0.258 → 0.125 s.
- Synthesis superoptimizer: 5 rewrites on `tests/opt/superopt_cases.c`;
  on Lua 1344 roots, 0 rewrites (5.4 s) — LLVM's O3 already covers them.

Summary: limitc does **not** beat every compiler everywhere. With PGO it was
fastest on sqlite (clearly) and Lua (marginally); with the Limit-C profile it
wins Benchmark A; without profiles it is on par with clang and sometimes
behind gcc (e.g. matmul, fib, crc32).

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
- **MLGO regalloc** cannot run: Debian's LLVM 19 is built without the
  TFLite/AOT regalloc advisor; it would require shipping a custom LLVM build.
- **Propeller** is not done (BOLT is); hot/cold *field* splitting by profile
  is not done (field reordering by alignment is).
- **AutoFDO** works end to end but showed no gain without LBR.
- **Polly** is only in the dev build (no static Polly library).
- **macOS/M1** unsupported (see Distribution).
- **CI and packaging recipes** are written but never run on GitHub; release
  URLs/sha256 are placeholders.
- **The superoptimizer** works on integer DAGs of depth ≤3 inside one basic
  block, and its candidate set is enumerated rather than synthesized
  (unlike Souper's CEGIS).
- **SoA** rewrites only `T *p` parameters indexed as `p[i].f`. The linter
  rejects other uses when the level is `error`.
