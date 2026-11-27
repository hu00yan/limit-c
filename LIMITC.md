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
- `-Osuper` / `--superopt-all` (see "Super-optimize").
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
| `--polly` / `opt.polly` | Polly (tiling, stripmine vectorizer), in process from the system libLLVM-19 |
| `--hot-cold-split`, `-fsplit-machine-functions` | LLVM hot/cold IR splitting / MFS (MFS needs a profile) |
| `opt.field-reorder` | struct fields laid out by alignment (padding minimised; first field fixed; skipped for packed structs and system headers). **Changes struct layout**: only for programs whose structs are not shared with code built by another compiler; `-Osuper` never enables it |
| `--field-split` / `opt.field-split` | hot/cold **field splitting** of internal data: a `static` array of structs (no relocations, every use is `a[i].f…` or `a->f…`, address never escapes) is split by a static profile (each access weighs 8^loop-depth). Fields with ≥10% of the hottest field's weight get their own array (SoA); the rest stay together in one packed `<name>.cold` array. Initializers are transposed. Exported/escaping data keeps the C layout, so the ABI does not change (`tests/fieldsplit/run_fieldsplit.sh`) |
| `--superopt` | Souper-style: enumerative synthesis (cost ≤ 2, observational-equivalence pruning, constants from examples) over integer expression trees of depth ≤ 4 that may span basic blocks; proofs via z3 |
| `--stoke`, `-ffp-contract=fast`, `-ffast-math`, `-Ofast`, `opt.stoke-apply` | STOKE search reports; its FMA rewrite is applied only under an explicit contract/fast-math option |
| `-fno-strict-aliasing` | turns off the clang-compatible TBAA metadata cfront now emits |
| `--mlgo` | MLGO inliner (official `inlining-Oz-v1.2` model, run by a MoonBit TFLite interpreter). Its "inline" decisions are forced except inside recursive SCCs and beyond a transitive size budget (400 insts per callee, 4000 or 2× per caller) |
| `--mlgo-regalloc` | NOT available, see "Not done" |

## Super-optimize: `-Osuper`

One switch for every slow or extra-dependency optimisation that keeps the
program's semantics:

- always: `-O3`, whole-program LTO, the MLGO inliner, Polly, the z3
  superoptimizer, hot/cold function splitting, hot/cold field splitting of
  internal static struct arrays (ABI-neutral), and the restricted-mode
  optimisations wherever restricted code exists;
- closed-world internalisation when it is safe: an executable link whose
  inputs are all sources, no C++ (libstdc++ may call user replacements by
  name), and no `-shared`/`-rdynamic`/export-dynamic;
- a profile, if one exists: `-fprofile-use` from `./limitc-profile/` or
  `default.profdata`, a sample profile from `./limitc-profile/perf.prof`,
  plus machine-function splitting; BOLT if `<out>.fdata` exists (or with
  `--bolt-train=`);
- never implicitly: fast-math / FP contraction (STOKE's FMA rewrite needs
  `-ffast-math` or `-ffp-contract=fast`) and field reordering (layout change).

`-v` prints what was enabled. Example: `limitc -Osuper -v *.c -o app`;
with a profile: `limitc -fprofile-generate=limitc-profile *.c -o app && ./app
<training> && limitc -Osuper *.c -o app --bolt-train="./{} <training>"`.

## Restricted mode (restricted C)

Restricted C gives up some C freedoms per file or per function; the
frontend checks the restrictions (violations are errors) and the code
generator exploits them. It is selected by

- `#pragma limitc restricted` … `#pragma limitc unrestricted` (file scope;
  everything defined in between; gcc/clang ignore the pragma), or
- the profile: `[restricted] files = ["kernels/*.c"]`, `functions = ["step"]`.

| restriction (diagnostic) | what limitc does with it |
|---|---|
| no dynamic memory: malloc/free/realloc/…/mmap, `alloca`, VLAs (`restricted/no-dynamic-memory`) | static footprint; enables the layout change below |
| no pointer aliasing between pointer parameters (`restricted/no-alias`: same object reaching two pointer params of a restricted function, checked at every call in the TU) | pointer params are `noalias` |
| no type punning: pointer casts between incompatible object types, union member access (`restricted/no-type-punning`) | strict TBAA even under `-fno-strict-aliasing` |
| no layout tricks: integer-to-pointer casts (`restricted/no-layout-tricks`) | internal arrays of structs become SoA |
| no inline asm (`restricted/no-inline-asm`) | every access stays analysable |

Layout: a `static` array of structs (nested structs allowed, flattened to
their scalar leaves) that is only touched by restricted functions, only as
`a[i].f.g`, is stored as one 64-byte-aligned array per leaf (SoA). Nothing
outside the TU can see it, so no ABI changes.

**ABI rules at the boundary.** Restricted code links with ordinary C and
C++:
- exported functions keep their C signature and calling convention;
- structs in signatures keep their C layout;
- SoA is applied only to internal data. Parameter SoA (`[rules] soa`)
  changes a function's ABI and needs the explicit opt-in `[soa] abi =
  "params"`;
- `noalias` is a declared contract. Callers in the same TU are checked;
  callers in other TUs (C or C++) must honour it, like C's `restrict`.

Tests (`tests/restricted/run_restricted.sh`):
- a project mixing restricted `physics.c`, plain `app.c` (malloc,
  byte-level access) and `part.cpp` (std::vector) gives output identical
  to gcc/g++ in two builds:
  - entirely with limitc;
  - only `physics.c` with limitc `-c`, linked with gcc/g++ objects;
- the IR is checked for SoA on the internal array, `noalias` on restricted
  exports and none on unrestricted functions, and for profile-selected
  files/functions;
- `bad.c` must be rejected with all five diagnostic kinds (8 errors), for
  example:
  `bad.c:6: error: [restricted/no-alias] 'v' reaches two pointer parameters of restricted function 'add' (its parameters are declared non-aliasing; #pragma limitc restricted at bad.c:3)`.

## Profile (`limitc.toml`)

```toml
[profile]
name = "limit"
[rules]                       # each: "off" | "warn" | "error"
no-pointer-aliasing = "error" # pointer params get noalias; the linter flags aliasing calls
soa = "error"                 # AoS->SoA for [soa].structs; the linter rejects uses it can't transform
arena-only = "warn"           # flags malloc/calloc/realloc/free
const-globals = "warn"        # never-written static globals become constant
closed-world = "error"        # internalize every symbol except main
[soa]
structs = ["Agent"]
abi = "params"                # required for parameter SoA: it changes the ABI
[restricted]
files = []                    # globs of files that are entirely restricted C
functions = []                # individual restricted functions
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

limitc does **not** bundle LLVM. It is a small binary (1.3 MB stripped), and
its dynamic dependencies are `libLLVM.so.19.1`, libstdc++ and glibc. Its
RUNPATH covers the LLVM 19 locations used by Debian/Ubuntu (incl.
apt.llvm.org), Fedora (`llvm19`) and Linuxbrew (`llvm@19`).

- **LLVM tools and runtimes come from the system LLVM 19.** limitc asks
  `dladdr` where the loaded libLLVM lives, then uses `<libdir>/../bin` for
  `llvm-bolt`/`llvm-symbolizer` and `<libdir>/clang/19/lib/...` for
  compiler-rt. Both the old (`linux/libclang_rt.X-x86_64.a`) and the
  per-target (`<triple>/libclang_rt.X.a`) layouts are found.
  `LIMITC_LLVM_BIN` and `LIMITC_RT` override this.
- **Polly works in the shipped build.** Debian's libLLVM-19 contains it.
- **z3 is optional.** It is loaded with dlopen for `--superopt`.
- **Data files** (compiler headers, the MLGO inliner model, about 430 KB) go
  in `PREFIX/share/limitc`.
- **Still external,** as for any driver: `cc` + binutils for the final link.

Files:
- `scripts/build-release.sh` → `release-out/limitc-<ver>-linux-x86_64.tar.gz` (750 KB).
- `scripts/install.sh [--prefix DIR] TARBALL|--from-source` checks LLVM 19,
  compiler-rt and cc. If one is missing it prints the platform's one-line
  install command (README "Install dependencies"); it does not install LLVM
  itself.
- `scripts/package-deb.sh` builds the `.deb`, which `Depends: libllvm19,
  libclang-rt-19-dev, libstdc++6, gcc | clang`.
- `packaging/homebrew/limitc.rb` (`depends_on "llvm@19"`, Linux only) and
  `packaging/nix/default.nix` (llvmPackages_19). URLs and sha256 are
  placeholders.
- `.github/workflows/ci.yml` uses apt.llvm.org LLVM 19 and MoonBit, and runs
  the tests, the release build, the .deb and an install check. It has never
  run, because nothing has been pushed. **No release has been made.**

Verified on 2026-11-27 in bubblewrap sandboxes with `/workspace`, `$HOME`
and `~/.moon` hidden:
- **Without LLVM** (`/usr/lib/llvm-19` and `libLLVM*`/`libclang*` hidden):
  `install.sh` exits 1 with "LLVM 19 is required but was not found" and the
  apt command. The bare binary fails with the loader's `libLLVM.so.19.1`
  error.
- **With the system LLVM 19:** install to `/opt/pfx`, then:
  - `--version` reports the libLLVM dir, the data dir and the compiler-rt dir;
  - Lua 5.4.7 builds and runs;
  - the sqlite speedtest1 `--verify` hash is identical to gcc's;
  - ASan, UBSan and TSan each catch their bug;
  - a PGO generate → use cycle works;
  - `--polly` matmul gives the correct result.

**macOS / Apple Silicon is not supported.** cfront lowers calls with the
x86-64 SysV ABI, and the driver emits ELF/glibc link lines. Supporting it
needs AArch64/Darwin ABI lowering and a Mach-O link line.

Note: the default `-march` is `native`. Use `-march=x86-64-v2` for portable
binaries.

## Measured results

Measurements were taken on 2026-11-26 at 18:11–18:15 PST. The box is shared:
the load average was about 12 on 8 cores, so the timings are noisy.

- `moon test --target native`: 180/180 pass. The count includes 4 profile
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
limitc uses. limitc = the 0.2.0 release binary (static LLVM 19 at the time; same LLVM version as the current dynamic build).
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
limitc 4121, limitc `--polly` 207. Without Polly limitc ≈ clang
and gcc is 8× faster on this loop nest (gcc interchanges/vectorizes it;
LLVM does not). Polly beats gcc 2.4× (works in the shipped dynamic build).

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

Optimisation status (2026-11-27):

| item | status |
|---|---|
| sanitizers (ASan/TSan/MSan/UBSan) | done (14/14 tests) |
| PGO (instrumented), AutoFDO (sample) | done; AutoFDO gives no gain here because the VM has no LBR |
| BOLT | done (instrument → train → optimise; mold avoided for BOLT links) |
| `-fuse-ld` | done (mold > lld > gold > bfd) |
| Polly | done, and it works in the shipped build: Debian/Ubuntu's `libLLVM.so.19.1` contains Polly, which limitc registers in process (`dlsym(getPollyPluginInfo)`); matmul 3.9 s → 0.18 s |
| hot/cold function splitting, MFS | done |
| hot/cold field splitting | done for internal static struct arrays (`--field-split`, in `-Osuper`); restricted mode does full SoA. Heap-allocated or exported structs are NOT split: that needs whole-program escape analysis and changes the C ABI |
| field reordering | done (opt-in, layout change, never in `-Osuper`) |
| MLGO inliner | done (MoonBit TFLite interpreter, official model, safety budgets) |
| Souper-style superopt | done for integer DAGs of depth ≤4 across basic blocks, z3-proved; no select/min/max/FP ops; the candidate set is enumerated (not CEGIS) |
| FP/SIMD superopt | partial: STOKE finds `mul+add → fma` and similar 8-op XMM sequences, but only *reports* them; under `-ffast-math`/`-ffp-contract=fast`/`opt.stoke-apply` the same rewrites are made by setting LLVM's FP fast-math/contract flags, which LLVM's instcombine/DAG then applies. No FP rewrite is synthesized by limitc's own z3 superoptimizer (z3 FP proofs under fast-math have no exact semantics to prove against) |
| Propeller | NOT feasible on this VM: Propeller needs LBR/branch-stack samples (`perf record -b`) and `create_llvm_prof`; this VM exposes no hardware PMU (`perf list hw` is empty) and the tool is not packaged in Debian. BOLT covers the same layout optimisation from instrumentation |
| MLGO regalloc | NOT feasible without a custom LLVM: `llc-19 -regalloc-enable-advisor=release` and `=development` both print "Requested regalloc eviction advisor analysis could not be created. Using default" — Debian's LLVM 19 is built without the AOT model and without TFLite. The model is vendored but unused |
| `-march=native` | passed through to the LLVM target machine |

Other interim items:

- **Final link** uses the system `cc`/`c++` (GNU ld). This is interim: libLLD
  has no C API, so linking in process would need a C++ shim.
- **C++** is compiled by a `clang++ -emit-llvm` subprocess. This is by
  design, because clang++ is the C++ frontend. The bitcode is then optimized
  and linked in process with the C IR.
- **MLGO** applies its decisions as `alwaysinline`/`noinline` attributes
  before the standard pipeline runs; it does not replace LLVM's
  InlineAdvisor. With an instrumented profile `-Osuper` turns MLGO and
  closed-world off (they would change CFG hashes and discard counts).
- **macOS/M1** unsupported (see Distribution).
- **CI and packaging recipes** are written but never run on GitHub; release
  URLs/sha256 are placeholders. Nothing has been released or pushed.
- **SoA of parameters** (`limit.toml` `rules.soa`, `abi = "params"`)
  rewrites only `T *p` parameters indexed as `p[i].f`.
