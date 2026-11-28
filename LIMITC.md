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
prototype (Python, not in this repository) had `scripts/opt/*.py`, which were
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
| `--mlgo-regalloc` | LLVM's learned eviction advisor (`-regalloc-enable-advisor=release`). Needs a libLLVM built with the model; see README "Guide: MLGO register allocation". Stock libLLVM warns and uses the default |
| `-fbasic-block-address-map`, `-fbasic-block-sections=all\|list=F`, `--propeller-profile=DIR` | **Propeller**: block-address map for profiling, block clusters (`cc_profile.txt`) + symbol order (`ld_profile.txt`, linked with lld `--symbol-ordering-file`). Profiles from `create_llvm_prof` on an LBR machine, or from limitc itself (below) |
| `limitc --propeller-convert BIN PROF -o DIR` | MoonBit profile converter: BOLT instrumentation `.fdata` **or** `perf script -F ip,brstack` LBR text + BIN's bb-address map → `cc_profile.txt`/`ld_profile.txt` (greedy chain layout of executed blocks, unexecuted blocks → `.cold`, functions by hotness density) |
| `--propeller-train="CMD {}"` | the whole loop on a machine without LBR: labels build → BOLT instrumentation used only as the profiler → run CMD → convert → final build with block sections |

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

### Extension rules (opt-in, `off` / `warn` / `error`)

Five more restrictions are implemented as profile rules. They are off by
default and apply only to restricted functions:

```toml
[rules]
no-recursion = "error"          # also: "warn", "off"
no-function-pointers = "error"
no-volatile-setjmp = "warn"
no-varargs = "error"
no-global-writes = "warn"
```

`warn` reports and compiles; `error` fails the build. Tests:
`tests/restricted/run_ext.sh` (every rule at `warn` with exact diagnostic
counts, no false positives on clean or unrestricted code, `error` failing
the build, clean code passing all five at `error`) and a profile unit test.
Today these rules are **checks only**: they make a promise visible and
enforced; the optimisations in the table below are what they make
possible, and only the ones marked "LLVM already" happen without more work.

All restrictions considered, with what each one unlocks and an honest
estimate of its value:

| restriction | status | what the compiler gets | estimated value |
|---|---|---|---|
| no dynamic memory | implemented (core rule) | static footprint; SoA layout of internal data | high (1.5–1.9× gcc measured, together with the rows below) |
| no aliasing between pointer parameters | implemented (core) | `noalias` → vectorisation, load/store reordering | high in loops over arrays |
| no type punning | implemented (core) | strict TBAA even with `-fno-strict-aliasing` | medium |
| no integer→pointer casts | implemented (core) | layout changes are safe | enabler for SoA |
| no inline asm | implemented (core) | every access analysable | enabler |
| **no recursion** | implemented (`no-recursion`) | acyclic call graph → static worst-case stack bound, no stack-overflow checks needed, every callee can be inlined | high for embedded/real-time and for proving memory bounds; ~0 % speed by itself |
| **no function pointers** | implemented (`no-function-pointers`) | closed call graph: exact call-graph facts for the other rules, no indirect-branch cost, devirtualisation | medium: small speed gain (indirect calls are rare in kernels), large gain in what can be proved |
| **no volatile / setjmp / longjmp** | implemented (`no-volatile-setjmp`) | all loads/stores may be merged, reordered or removed; no abnormal control-flow edges | low for speed (LLVM already handles code without them well); high for verification simplicity |
| **no varargs** | implemented (`no-varargs`) | every call has a fixed signature → specialisation, cheaper calls | low |
| **no writes to mutable global state** | implemented (`no-global-writes`) | function reads only its arguments and globals → calls can be CSE'd, hoisted out of loops, run in parallel (`memory(read)` once external calls are also known) | medium–high for parallelisation; small for single-thread speed |
| const by default | proposal | every unannotated pointer/global is read-only unless marked `mut` → `readonly`/`noalias` everywhere | medium, but it is a source-language change (needs a new keyword or attribute) |
| no reliance on signed overflow | proposal: compile with UBSan trap in debug, no `-fwrapv` | loop induction variables can be widened, trip counts computed | low: standard C already makes overflow UB, LLVM already exploits it (LLVM already) |
| bounded loops (trip count known or bounded by a constant/parameter) | proposal | worst-case execution time, full unrolling, exact Polly modelling | high for real-time/verification; medium for speed; checking it needs a small loop analysis (affine induction variable + constant or parameter bound) |
| pointer arithmetic only within arrays (indices instead of free pointers) | proposal | bounds can be checked or proved per access; every access is `base[i]` → exact dependence analysis | medium–high; overlaps with SoA (already requires `a[i].f`) |
| fixed-size arrays only (sizes known at compile time) | partly (VLAs are already banned) | exact footprints, static allocation of everything, exact Polly models | medium; strongest together with bounded loops |

**Who would write restricted C?** Honestly, few people would write a
whole program in it, and nobody should have to. The realistic users are
the ones who already write C under rules like these and get nothing from
the compiler for it: embedded and safety-critical teams (MISRA C and
JPL's "Power of Ten" already ban recursion, dynamic memory after
initialisation, function pointers and unbounded loops), game-engine and
simulation programmers with hand-made SoA data, and numeric/ML kernel
authors who write `restrict` everywhere by hand. For them the pragma is a
cheap deal: mark the 5 % of files that are the hot kernels, keep ordinary
C everywhere else, and get either a guarantee (stack bound, no aliasing)
or speed (SoA, `noalias`) for rules they already follow. I would use it in
exactly that way: for the inner loops of a simulation, an inference
kernel or a parser's hot path, not for application code. Code generated
by other tools (ML compilers, DSLs) is the other natural source, because a
generator can promise these properties for free.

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

limitc does **not** bundle LLVM. It is a small binary (1.4 MB stripped), and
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
- `scripts/build-release-aarch64.sh` → `release-out/limitc-<ver>-linux-aarch64.tar.gz`
  (cross-built on x86-64; see "AArch64"). `get.sh` picks the tarball by `uname -m`.
- `scripts/install.sh [--prefix DIR] TARBALL|--from-source` checks LLVM 19,
  compiler-rt and cc. If one is missing it prints the platform's one-line
  install command (README "Install dependencies"); it does not install LLVM
  itself.
- `scripts/package-deb.sh` builds the `.deb`, which `Depends: libllvm19,
  libclang-rt-19-dev, libstdc++6, gcc | clang`.
- `packaging/homebrew/limitc.rb` (`depends_on "llvm@19"`, Linux only) and
  `packaging/nix/default.nix` (llvmPackages_19). URLs and sha256 are
  placeholders.
- No hosted CI. A release is gated by `scripts/release-check.sh`, run
  locally before tagging: unit tests, `moon prove`, every end-to-end suite
  with both the debug and the release compiler, the release build, and the
  README one-liner (`get.sh`) in a fresh bubblewrap sandbox (empty `$HOME`,
  no source tree, no MoonBit, only the system LLVM 19, release files served
  over HTTP like GitHub serves them).
- Lessons from the one GitHub Actions run (fresh Ubuntu 24.04, apt.llvm.org
  LLVM 19), both fixed in the code, not in the CI recipe:
  - the test scripts assumed a particular `moon build` output (some used
    the debug, some the release binary) and failed with "No such file" on a
    machine that had built only one: they now ask `scripts/limitc-path.sh`
    (`$LIMITC`, else the newest build, else a clear error);
  - lld was only found as `/usr/bin/ld.lld` (Debian's `lld` package);
    apt.llvm.org's `lld-19` installs only `ld.lld-19` and
    `/usr/lib/llvm-19/bin/ld.lld`, so Propeller died with "needs lld". The
    driver now finds that one too and passes `-B/usr/lib/llvm-19/bin` to gcc.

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

**macOS (Intel or Apple Silicon) is not supported.** The driver emits
ELF/glibc link lines, and Darwin's arm64 ABI differs from AAPCS64
(variadic arguments on the stack, signed `char`, 64-bit `long double`).
Supporting it needs that ABI variant and a Mach-O link line.

Note: the default `-march` is `native`. Use `-march=x86-64-v2` (x86-64) or
`-march=armv8-a` (AArch64) for portable binaries.

## Code size and testing

Non-blank lines in the repository (2026-11-27, `git ls-files`):

| component | lines | language |
|---|---|---|
| cfront: C frontend → LLVM IR, restricted-mode linter, SoA / field split | 11,611 | MoonBit |
| limitc driver: toolchain, PGO/AutoFDO/BOLT/Propeller, `-Osuper` | 2,112 (+12 C) | MoonBit |
| MLGO inliner + TFLite flatbuffer interpreter | 989 | MoonBit |
| superoptimizer (z3 synthesis) | 632 + 136 C (z3 FFI) | MoonBit |
| STOKE (x86 FP/SIMD search) | 448 | MoonBit |
| profile (TOML) / AutoFDO converter / vlayout (verified) | 433 / 250 / 139 | MoonBit |
| LLVM FFI: bindings + C/C++ shim | 352 + 218 C + 135 C++ | |
| unit tests (`*_test.mbt`) | 619 | MoonBit |
| upstream mbtcc (RISC-V chibicc port; only ported to the current toolchain) | 24,855 | MoonBit + C |
| test programs: ctest/ctest2, tests/*, vendored chibicc suite | 7,048 + 616 + 10,369 | C |
| benches, packaging, scripts | ~2,400 | sh/C/yml/toml |
| total | 63,545 (41,064 MoonBit) | |

The limitc work itself (from the first port commit to now) adds about
23,300 lines, 19,100 of them MoonBit.

How it is tested:
- **unit tests** (`moon test`, 185): MoonBit tests for the profile parser,
  superoptimizer, MLGO model/interpreter, STOKE, AutoFDO and Propeller
  converters, vlayout, and the upstream suites;
- **formal proof** (`moon prove vlayout`);
- **differential C tests** (`tests/run_ctest.sh`, 107 programs): compile with
  limitc and gcc, run both, compare output; chibicc's own suite 27/41;
- **differential real programs**: Lua 5.4.7 (official test suite must print
  "final OK" for every variant: -O3, PGO, BOLT, Propeller, `-Osuper`,
  regalloc), sqlite speedtest1 (`--verify` hash must equal gcc's), kphp-kdb
  (smoke program output vs gcc; 320-file compile sweep; crc/md5 checksums);
- **sanitizers** (`tests/san`, 14): each of ASan/TSan/MSan/UBSan must catch
  its seeded bug and stay quiet on clean code;
- **toolchain loops**: `tests/pgo` (instrumented PGO, periodic AutoFDO),
  `tests/bolt`, `tests/propeller` (hand-made cluster profile, symbol order,
  trained loop), `tests/opt` (superopt rewrites proved and applied, MLGO +
  closed-world);
- **mixed-language link** (`tests/mixed`, `tests/restricted`): restricted .c
  + normal .c + .cpp in one program, built by limitc alone and mixed with
  gcc/g++ objects; outputs must equal the gcc/g++ build; plus 8 expected
  restricted-mode diagnostics; `tests/fieldsplit` (split applied, escaping
  arrays untouched, output equal to gcc);
- **install/packaging**: clean-sandbox install with and without LLVM.

## Measured results

Full regression on 2026-11-27, 03:17–03:31 PST (load < 1), log in
`benches/results/2026-11-27-regression.log`:

- `moon test --target native`: 182/182 (185 after the Propeller/vlayout tests, 04:43 PST: `benches/results/2026-11-27-regression2.log`).
- `tests/run_ctest.sh` (107 C programs, output compared with gcc): 107/107.
- sanitizers 14/14; PGO PASS; periodic AutoFDO PASS; BOLT PASS; superopt
  PASS (5 rewrites) and MLGO + closed-world PASS; kphp smoke identical to gcc;
  mixed C/C++ PASS; restricted mode PASS (debug and release binary); field
  split PASS (debug and release binary).
- `tests/run_chibicc.sh` (chibicc's own test suite): 27/41. The remaining
  failures:
  - test chibicc-specific stack layout, `__va_area__`, inline asm against
    its own frame layout, or `#line` (gcc agrees with us on `#line`);
  - rely on float UB;
  - or need `stdatomic.h`, `&&label` static initializers, or complex
    designators.
- Release build (numbered 0.3.0 at the time; the first public release is 0.1.0): `bin/limitc` 1,398,112 bytes (1.4 MB), tarball 790 KB;
  NEEDED `libm`, `libLLVM.so.19.1`, `libstdc++`, `libc`. Installed with
  `install.sh` and ran `-Osuper` successfully; with libLLVM hidden the
  binary refuses to start ("libLLVM.so.19.1: cannot open shared object").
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

## Benchmarks vs gcc 14 / clang 19 (2026-11-27, 02:54–03:09 PST)

Final sweep with the release binary (then numbered 0.3.0, same code as public 0.1.0 for these benchmarks) (system LLVM 19), log in
`benches/results/2026-11-27-final.log`. The box was quiet this time: load
average 0.9–1.3 on 8 cores, one benchmark process at a time, variants
interleaved per round, MIN wall time. Differences under ~3% are noise.
All builds `-O3 -march=native`; Lua gcc/clang use `-flto` (limitc is always
whole-program). PGO trains on a different workload than the one measured.
BOLT for gcc/clang was applied by hand with the same llvm-bolt options limitc
uses. Scripts: `benches/lua/build_all.sh`, `benches/sqlite/build_all.sh`,
`benches/bench_all.sh`. `-Osuper` = every extra optimisation (see above).

Lua 5.4.7 (trained on the official test suite; all variants, including both
`-Osuper` builds, pass it), ms:

| variant | fib | binarytrees | nbody | spectral | strings | total |
|---|---|---|---|---|---|---|
| gcc | 95 | 1548 | 600 | 329 | 154 | 2726 |
| clang | 108 | 1512 | 477 | 332 | 143 | 2572 |
| limitc -O3 | 105 | 1528 | 419 | 304 | 155 | 2511 |
| limitc -Osuper | 108 | 1562 | 425 | 292 | 150 | 2537 |
| gcc PGO | 93 | 1529 | 476 | 278 | 145 | 2521 |
| clang PGO | 101 | 1581 | 546 | 327 | 132 | 2687 |
| **limitc PGO** | 102 | 1400 | 417 | 318 | 134 | **2371** |
| gcc PGO+BOLT | 94 | 1465 | 470 | 275 | 143 | 2447 |
| clang PGO+BOLT | 102 | 1562 | 549 | 336 | 131 | 2680 |
| limitc PGO+BOLT | 102 | 1429 | 444 | 293 | 132 | 2400 |
| limitc -Osuper PGO+BOLT | 101 | 1424 | 437 | 301 | 135 | 2398 |

An earlier sweep the same night (02:24 PST, load 1.1) gave the same ranking
(limitc PGO 2338, gcc PGO+BOLT 2469, gcc PGO 2528). Without profiles limitc
is ~2% ahead of clang and ~8% ahead of gcc; gcc still wins `fib` and
`spectral` with a profile. `-Osuper` without a profile does not beat `-O3` on
Lua (MLGO/Polly/superopt find nothing on an interpreter loop).

sqlite 3.46.1 speedtest1 `--size 60 --memdb` (PGO trained at `--size 10`;
all `--verify` hashes identical), MIN of 5, ms:

| gcc | clang | limitc | limitc -Osuper | gcc PGO | clang PGO | limitc PGO | limitc PGO+BOLT | limitc -Osuper PGO+BOLT |
|---|---|---|---|---|---|---|---|---|
| 951 | 914 | 955 | 951 | 953 | 836 | 809 | 805 | **799** |

Without a profile limitc ties gcc and is 4% behind clang; with a profile it
is 3–4% ahead of clang PGO and 15–16% ahead of gcc PGO.

kphp-kdb `common/crc32.c` + `md5.c` (`benches/kphp/micro.c`), ms (no PGO):
crc32 gcc 428 / clang 481 / limitc 481; crc64 648 / 643 / 642; md5 598 /
545 / 544. Same checksums. limitc = clang here (same backend); gcc wins crc32.

Benchmark A (1e6-agent env-step, median): gcc AoS 0.393 ms, limitc default
0.386, limitc `limit.toml` (SoA + noalias) 0.259 → 1.52× over gcc.

matmul N=1024 naive (`benches/matmul/mm.c`), ms: gcc 497, clang 3948,
limitc 3831, limitc `--polly` 179, limitc `-Osuper` 188. Without Polly gcc is
8× faster (it interchanges the loop nest; LLVM does not); with Polly (shipped
build) limitc is 2.6–2.8× faster than gcc.

Restricted-mode layout (`benches/restricted`, 200k particles, nested
hot/cold struct, 500 steps), ms: gcc 144.3, clang 348.6, limitc (no pragma)
300.1, limitc `#pragma limitc restricted` 75.5 → 1.9× gcc. Same energy.

Hot/cold field split (`tests/fieldsplit/fs.c`, 100k records, 2 hot of 6
fields, whole-process time incl. init), ms: gcc 48, clang 50, limitc -O3 47,
limitc `--field-split` 16. Same output.

Compile time, kphp-kdb, every file `-O2 -c`, sequential, over the 267 files
all three compile: limitc 55.2 s, clang 44.5 s, gcc ≈56.0 s (limitc 0.98×
gcc, 1.24× clang). gcc's raw sum in the log (472 s) contains one 418 s entry
for `lists/lists-data.c`, which was the VM being suspended mid-run (the run
has a 120 s timeout; re-measured: 1.96 s); the figure above substitutes the
re-measurement. limitc compiles 273/320 files, gcc and clang 267.

Other measurements (earlier, same box):
- AutoFDO (perf cpu-clock, no LBR) on Lua: no measurable gain.
- `opt.field-reorder`: synthetic struct 48 → 32 bytes, 0.258 → 0.125 s.
- Synthesis superoptimizer: 5 rewrites on `tests/opt/superopt_cases.c`;
  on Lua 0 rewrites — LLVM's O3 already covers them.

Headline tiers (ratio = other compiler's time / limitc's time, >1 means
limitc is faster; geometric means over the final sweep, ordinary programs
only):

| tier | vs gcc -O3 / best gcc | vs clang -O3 / best clang |
|---|---|---|
| default, `-O3`, no profile (Lua, sqlite, crc32, crc64, md5) | 1.01× (range 0.89–1.10) | 1.00× (0.96–1.02) |
| with a profile: best limitc vs best gcc/clang build incl. their PGO/PGO+BOLT (Lua, sqlite) | 1.11× (1.03–1.19) | 1.07× (1.04–1.08) |
| restricted mode / Limit-C layout (restricted bench, Bench A) | 1.70× (1.52–1.91) | 4.6× (restricted bench; clang 348.6 ms is unusually slow there) |

So: on ordinary code with no profile limitc is clang (same LLVM back end);
with a profile it is 3–19 % faster than the best gcc/clang builds; restricted
code is 1.5–1.9× gcc.

Niche cases, deliberately **not** folded into the tiers above (an earlier
version of this table had a "with Polly matmul and field split" row with
geomeans of 1.79× / 3.0×; those were driven almost entirely by these two
benchmarks and overstated the typical gain):

| case | result | why it is niche |
|---|---|---|
| naive matmul N=1024 with Polly | 3831 → 179 ms (21×); 2.8× gcc | a textbook loop nest that a loop optimiser was built for; gcc gets 8× of it by itself via loop interchange; Lua/sqlite gain nothing from Polly |
| hot/cold field split, synthetic | 47 → 16 ms (2.9×) | the benchmark was written to have 2 hot of 6 fields; real gains depend on the data layout (published: 6–18 %) |
| naive matmul *without* Polly | gcc 7.7× faster than limitc | the reverse niche: including it drags the default-tier geomean vs gcc to 0.72× |

Summary: limitc does **not** beat every compiler on every program. With a
profile it is the fastest on both Lua and sqlite; with layout information
(restricted mode, `limit.toml`, field split) it wins clearly; with no
profile and no layout hints it is on par with clang (same LLVM backend) and
sometimes behind gcc (fib, crc32, matmul without Polly).

## Propeller vs BOLT

Both reorder basic blocks and functions from a profile. BOLT rewrites the
linked binary (disassemble → optimise → re-emit); Propeller (Shen et al.,
ASPLOS'23) has the compiler emit every block in its own section and the
linker places them (basic-block sections + symbol ordering).

Published comparisons:
- BOLT (Panchenko et al., CGO'19): up to +7.0% on Facebook services on top of
  PGO-driven function ordering + LTO; up to +20.4% on GCC/Clang built with
  FDO+LTO (+52.1% without them). Lightning BOLT (CC'21) cut BOLT's processing
  time 4.71× and memory by 70.5% on average.
- Propeller (ASPLOS'23): +1.1% to +8% beyond PGO+ThinLTO on Google
  warehouse-scale apps, Clang +7% (BOLT: the same within noise), MySQL +1%;
  peak memory of the whole-program step < 3 GB, 30–70% below BOLT on large
  binaries, relink on average 62% faster thanks to cached cold objects in a
  distributed build.
- LLVM discourse "Is Propeller necessarily better than BOLT?" (Dec 2024):
  BOLT maintainers point out BOLT is not limited to what a linker can do
  (it can shorten/remove instructions), works on binaries from any
  compiler, and needs no recompilation; the memory comparison is about
  per-machine peak in a distributed build, not total work.

Measured here (2026-11-27, 04:30–04:40 PST, same PGO build, same training
run for both, `benches/prop_regalloc.sh`; load 1.5–3.4, noise ±2%):

| | PGO | PGO + BOLT | PGO + Propeller |
|---|---|---|---|
| Lua 5.4 total | 2471 ms | 2452 ms | 2457 ms |
| sqlite speedtest1 | 859 ms | 834 ms | 826 ms |
| extra build cost (sqlite) | — | +1.8 s (instrument, train, optimise; `llvm-bolt` itself 0.5 s, 228 MB) | +25 s (a labels build and a final build: two full compiles) |
| binary size (sqlite) | 1.42 MB | 4.52 MB (keeps `--emit-relocs` data and a new text segment) | 1.41 MB |

Verdict: on performance they tie (here within 1%, in the papers within
noise). Propeller wins on scalability in a distributed build and on binary
size; BOLT wins on simplicity (no recompile, any compiler's output) and is
cheaper on one machine. With no LBR hardware the only way to profile is
instrumentation, which BOLT provides. limitc therefore keeps BOLT as the
`-Osuper` default and supports Propeller as an alternative: `-Osuper` uses
`./limitc-profile/cc_profile.txt` (+ `ld_profile.txt`) when present, e.g.
produced by `create_llvm_prof` on an LBR machine (the profile must come
from a `-fbasic-block-address-map` build with the same flags, since it names
machine basic-block IDs). `create_llvm_prof` itself
was not built here (it needs LBR samples to be useful; limitc's own
converter reads the same `perf script` branch records).

## Formal verification

MoonBit ships an experimental verifier (`moon prove`, MoonBit 0.9+, here
moon 0.1.20261126): contracts (`proof_require`/`proof_ensure`), loop
invariants and lemmas, lowered to Why3 and discharged by z3/cvc5/alt-ergo.
Current limits (from the docs and from trying it): integers are modelled as
mathematical integers (no overflow), only local mutation and non-escaping
`FixedArray`s are supported, `return` is not allowed in contracted functions,
nonlinear arithmetic needs hand-written induction lemmas, and Why3 1.8 from
Debian works although 1.7.2 is the recommended pin.

Used in limitc: package `vlayout` (`vlayout/vlayout.mbt`, `spec.mbtp`):
- `layout_ok(offs, sizes, aligns, stride)` is proved sound: when it returns
  true, every field is aligned, inside the element and no two fields
  overlap;
- lemma `slots_disjoint`: then, in an array of such elements, the byte
  ranges of (element i, field a) and (element j, field b), i < j, never
  overlap (with a proved `mul_nonneg` induction lemma);
- the field-split pass computes the cold packing heuristically and uses it
  only if `layout_ok` accepts it (else full SoA, trivially legal).
- `moon prove vlayout` proves all goals in about 1 s; removing the
  alignment check from the checker makes the proof fail (checked).

**Overflow gap, found and closed (2026-11-27).** Because the verifier's
integers are unbounded while `Int32` wraps at run time, the first version
of `layout_ok` was proved correct and was still wrong:
`layout_ok([2147483000], [1000], [1], 2147483647)` returned `true`,
because `offs + size` wrapped to a negative number. The checker now
rejects `stride > 2^30 - 1` and any offset or size larger than `stride`
before adding them, and `proof_assert offs[i] + sizes[i] <= 2147483647`
(and the same for `j`) proves every sum stays in range, so the
unbounded-integer proof matches the machine. Changing the bound in that
assertion to 1000 makes the proof fail (checked); the counterexample is a
regression test (`vlayout_test.mbt`). The general method, which needs no
other tool: for every arithmetic expression in verified code, add a
`proof_assert` that its mathematical value is within the type's range.

### Should Lean cover what `moon prove` cannot?

Recommendation: **not now.** Keep `moon prove` as the only verifier, and
write a Lean model only for a property that `moon prove` cannot state at
all, as a separate proof that is not part of the build.

| gap in `moon prove` | can it be closed without Lean? | Lean cost |
|---|---|---|
| machine-integer overflow | yes: the range-assertion method above (done for `vlayout`) | none needed |
| soundness of the restricted-mode alias rule (`ptr_root`): "different roots imply no overlapping access" | partly: the executable root analysis can get contracts in MoonBit; the statement "for every C execution" needs a memory model of C, which is a meta-theorem rather than a property of code | toy model (pointers = (object, offset), roots, a no-alias lemma): about 1–2 days and ~300 lines of Lean 4 without Mathlib; a model faithful to C11 (provenance, effective types, `restrict`): weeks or months, research-level |
| C semantics of the rewrites (SoA, field split) preserve program behaviour | no: needs a semantics of C and of LLVM IR (e.g. Vellvm in Coq, Cerberus) | months; not worth it for this project |
| strings, heap data, escaping arrays (profile parser, IR text) | not yet; keep tests and fuzzing | Lean doesn't help directly: it would verify a re-implementation, not the MoonBit code |

Why not adopt it now:
- A Lean proof is about a Lean model, not about the MoonBit code that runs.
  Keeping the two in sync by hand is the main long-term cost, and it is what
  would later have to be thrown away.
- The toolchain is large (Lean 4 via elan, about 1 GB; with Mathlib, several
  GB and long CI times). It would be the project's heaviest dependency even
  though it is only for proofs.
- The gap that matters most in practice, overflow, turned out to be closable
  inside `moon prove`.

Plan, if a Lean proof is wanted later:
1. `proofs/lean/` as an optional Lake project, built in a separate,
   non-blocking CI job and never in `moon build`/`moon test`.
2. First target: the alias rule on a toy model (objects, offsets, roots;
   lemma: accesses through pointers with different roots are disjoint).
   Its definitions are a line-by-line copy of `ptr_root`'s cases, so that
   reviewers can compare them.
3. Phase-out: once `moon prove` supports quantification over the
   needed inductive types (or a memory model library), restate the same
   lemma in `.mbtp`, prove it, and delete the Lean file. Each Lean lemma
   carries a comment naming the MoonBit feature it is waiting for.

Where else it would pay off, in order: (1) the restricted-mode alias rule's
root analysis (`ptr_root`), whose soundness justifies `noalias`;
(2) gsoa/field-split pattern matching (every access rewritten); (3) the
profile TOML parser (total functions over strings — the verifier's string
support is weakest there). Superoptimizer rewrites are already proved per
rewrite by z3 at compile time, and STOKE rewrites are applied only by LLVM
under fast-math, so verifying those again adds little.

## Compile speed vs clang (v0.1.1, 2026-11-27, 06:40–07:40 PST)

Workload: the 267 kphp-kdb files that gcc, clang and limitc all compile,
`-O2 -c`, one file at a time, files interleaved between compilers in the
same run (`/workspace/lc-perf/cmp3.sh`, not shipped). limitc's default
target is `-march=native`, so clang is measured with `-march=native` too
(earlier "55.2 s vs 44.5 s" numbers compared limitc-native with
clang-generic; with the same target the gap was 52.3 vs 45.5 s).

| | run 1 | run 2 |
|---|---|---|
| limitc 0.1.0 | 58.1 s | 57.8 s |
| limitc 0.1.1 | 53.4 s | 54.4 s |
| clang 19 `-march=native` | 48.5 s | 48.6 s |

0.1.1 is 6–8 % faster than 0.1.0; the gap to clang went from ~19 % to
~11 %. Where the time went and what changed:

- **Optimizer outliers from case ranges.** GNU `case A ... A+255:` was
  expanded into 256 switch entries; on such switches LLVM's
  CorrelatedValuePropagation/JumpThreading took 250 ms on one function
  (lists-log-split.c). Ranges of 64+ values are now one subtract-and-compare
  each, as clang does (−1.5 s optimizer time on kphp-kdb). This also fixed
  two old bugs: an unsigned range crossing 2^31/2^63 was dropped as empty,
  and a range ending at INT64_MAX hung the compiler. Overlapping case values
  are now an error, as in gcc and clang.
- **Unused static functions** (static inline header helpers) are no longer
  generated: LLVM deleted them anyway (−0.3 s).
- **Front-end memory teardown.** limitc's front end runs on MoonBit's
  reference counting; freeing the token list, AST and IR generator at the
  end of a compile was ~4 % of total time. A compile process now keeps
  them until exit (bounded to inputs of ≤ 500k tokens, so the sqlite
  amalgamation's peak memory does not grow).
- **Arrays sized by their initializer** were parsed twice; scalar element
  lists are now counted by skipping tokens (dl-utils-lite.c, 65,536
  elements: parse 2.25 → 1.93 s).

Each change was checked to leave the output unchanged: all 267 objects
compared before/after (byte-identical, or identical per-function code in a
different order, or identical canonicalised optimised IR; one file differs
only in LLVM-inferred alignment annotations), plus the full release check.

What remains (measured, not fixed): the C front end is still ~1.2× clang's
per file, almost all of it in the MoonBit runtime (`moonbit_drop_object`,
mimalloc), which is a property of the language runtime, not of an
algorithm; dl-utils-lite.c's 65,536-element macro-generated initializer
alone costs 1.5 s more than in clang. LLVM optimisation and code generation
take the same time as in clang for the same IR (checked by running clang's
code generator on limitc's optimised IR); `m.verify()` is kept on purpose
(clang skips IR verification, but limitc's front end is younger and the
verifier turns a front-end bug into an error instead of wrong code).
Process startup is cheaper than clang's (15.8 vs 21.8 ms).

### Building limitc itself

| | before | after |
|---|---|---|
| `scripts/build-release.sh`, clean | 38.8 s | 22.9 s (builds only the `limitc` package) |
| `moon build --target native --release limitc`, clean | 21.2 s | same |
| debug build after touching `cfront` | 7.8 s | same (use this while developing) |

The rest is one 9.9 MB C file that moonc generates and `cc -O2`
compiles in ~19 s on one core. Measured alternatives were rejected:
gcc `-O1` builds in 9.7 s but the resulting compiler parses 12 % slower;
clang `-O2` builds slower (21.6 s); gcc PGO and `-O3` of that file did not
make limitc measurably faster, because the hot code is in MoonBit's
precompiled runtime.

### Optimisations considered and skipped (v0.1.1)

Shipped only if the gain is measured and the transform is proved; these
were not:

- **select/min/max in the superoptimizer.** In Lua and sqlite at `-O3`,
  LLVM leaves 0 of 1,038 selects as un-canonicalised min/max idioms
  (116 are already `llvm.[su]{min,max}`), and the existing integer
  superoptimizer finds 0 rewrites on Lua. No measurable gain to prove.
- **Profile-driven SoA / hot-cold field split for ordinary code.** The
  legality check finds candidates only in small read-only tables (Lua's
  21-entry `priority`, sqlite keyword tables of ≤ 72 entries) and in
  kphp-kdb's `dns-data.c` (two large arrays), which has no runnable
  workload to measure. Without a measurable win the layout change is
  not worth its risk.
- **Static libc / libc in LTO.** Lua benchmarks, limitc `-O3`, best of 5 per
  benchmark: dynamic PIE 2,945 ms, `-static` 2,921 ms, `-no-pie` 3,000 ms,
  i.e. within noise and with mixed signs. glibc ships no LTO bitcode, and
  no LTO-able libc (musl) is installed. Skipped.

## AArch64 (Linux, `aarch64-linux-gnu`) — v0.1.2

limitc targets Linux AArch64 natively (the release has an aarch64 tarball)
and cross-compiles to it from x86-64 with `--target=aarch64-linux-gnu`
(`-target`, `--target X` too). The default target is the host: the triple
of the loaded libLLVM. macOS is out of scope.

What changes per target (cfront `target.mbt`, `abi_aarch64.mbt`; driver
`limitc/target.mbt`):

- **ABI (AAPCS64)**: homogeneous FP aggregates (1–4 float/double/long double
  members, nested and arrays included) go in SIMD registers (`[N x T]` with
  the clang `alignstack`); other aggregates ≤ 16 bytes as `i64`/`[2 x i64]`
  (16-byte aligned ones as `i128`); larger ones by reference to a caller copy
  and returned via `sret` (x8); no sign/zero-extension attributes; variadic
  arguments are passed like named ones (Linux).
- **`va_list`** is the AAPCS64 struct (`__stack`, `__gr_top`, `__vr_top`,
  `__gr_offs`, `__vr_offs`), and `va_arg` is lowered by cfront (GP/FP
  register save areas, HFAs gathered from 16-byte FP slots, 16-byte
  alignment of over-aligned types, indirect aggregates).
- **Types**: plain `char` is unsigned (`-fsigned-char`/`-funsigned-char`
  accepted), `long double` is IEEE binary128 (`fp128`), `wchar_t` is
  `unsigned int`; zero-width bitfields raise the struct alignment as GCC
  does on AArch64. Predefined macros follow gcc (`__aarch64__`,
  `__ARM_ARCH`, `__CHAR_UNSIGNED__`, `__LDBL_MANT_DIG__ 113`, ...).
- **Long double constants** (both targets): decimal `L` literals are
  converted exactly (round-to-nearest-even to binary128 or x87 80-bit), and
  constant `+ - * /` on them is folded per operation at long double
  precision, as gcc does (`ctest2/ldouble_const.c`). Before 0.1.2 they
  went through `double`.
- **Toolchain**: LLVM datalayout/triple per target; `-march=native` is the
  host CPU on an AArch64 host and generic armv8-a when cross-compiling;
  `-march=armv8.x-a+ext` and `-mcpu=CPU` work. Cross links go through
  `aarch64-linux-gnu-gcc`/`g++` (with `-fuse-ld=mold|lld|bfd`); headers
  from the cross sysroot; C++ parts get `clang++ --target=aarch64-linux-gnu`.
  compiler-rt: `libclang_rt.*-aarch64.a` of the system LLVM, or `LIMITC_RT`.

Optimisations on AArch64:

| feature | AArch64 |
|---|---|
| -O0..3/s/z, LTO, `--no-lto`, `-g`, `-Osuper` | yes |
| PGO (instrumented), sample profiles (AutoFDO input), `--perf2prof` | yes (collecting AutoFDO samples needs `perf` on the machine) |
| Polly, MLGO inliner, z3 superoptimizer, closed-world, hot/cold and field splitting, restricted C | yes |
| ASan, UBSan | yes |
| TSan, MSan | yes on hardware (compile + link tested; they cannot run under qemu-user, whose 47-bit address space neither supports, the same for clang-built binaries) |
| BOLT (`--bolt-*`) | on an AArch64 host (tested: native aarch64 limitc + arm64 `llvm-bolt` under qemu); refused when cross-compiling, because the instrumentation runtime is per-architecture |
| `--stoke` | refused (searches x86 XMM code) |
| Propeller (`-fbasic-block-sections`, `-fbasic-block-address-map`, `--propeller-*`) | refused: the profile tools here (LBR, BOLT-as-profiler flow) are x86-64 only in limitc |
| `--mlgo-regalloc` | needs a custom libLLVM with the model (as on x86-64) |

Refused features fail with an error message; nothing is silently ignored.

Tests (all in `scripts/release-check.sh`, x86-64 host, aarch64 programs run
under qemu-user; results of 2026-11-27):

| test | result |
|---|---|
| `LC_TARGET=aarch64-linux-gnu tests/run_ctest.sh` (vs aarch64-linux-gnu-gcc) | 110/110 (`ctest2/dsa_graph_prim.c` skipped: it reads an uninitialized variable and crashes under aarch64 gcc -O2 too) |
| same suite with the **native aarch64 limitc** (release tarball, under qemu) | 109/109 (before `ldouble_const.c` was added) |
| `tests/aarch64/run_abi.sh` (random structs/unions/HFAs/bitfields/int128/long double, by value both ways and through `...`/`va_list`, limitc↔gcc in both directions at -O0 and -O2, plus `sizeof`/`offsetof` layout) | 100 seeds × 80 functions: 200/200 |
| sanitizers (`LC_TARGET=… tests/san/run_san.sh`) | ASan/UBSan 10/10; TSan/MSan 4/4 build-only |
| `tests/aarch64/run_opts.sh` (superopt, MLGO+closed-world, PGO round trip, sample profile, Polly, hot/cold split, -O0/-O3/-Os/-Oz, `--no-lto`, `-g`, bfd/lld, field split, restricted C mixed with gcc/g++ objects, mixed C/C++, `-Osuper`, refusals) | 25/25 |
| Lua 5.4.7 official test suite (`all.lua`) | -O2, -O3, -Osuper: `final OK !!!` |
| sqlite 3.46.1 `speedtest1 --verify` | -O2, -O3, -Osuper: hash identical to aarch64 gcc |
| aarch64 tarball installed by `get.sh` in a clean sandbox, compiling and running through binfmt qemu | yes |

Performance on AArch64 has not been measured: there is no ARM hardware
here, and timings under qemu-user emulation say nothing about native speed.

Building the aarch64 release: `bash scripts/build-release-aarch64.sh` on an
x86-64 Debian/Ubuntu host. MoonBit's native backend emits C, so the same
`limitc.c` is compiled with `aarch64-linux-gnu-gcc` together with the
MoonBit runtime, limitc's C/C++ stubs and mimalloc, and linked against the
arm64 `libLLVM.so.19.1` (multiarch). `scripts/a64-deps.sh` fetches the arm64
packages that cannot be installed next to the amd64 ones (LLVM headers,
compiler-rt, BOLT) into `a64-deps/`.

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
| hot/cold field splitting | done for internal static struct arrays (`--field-split`, in `-Osuper`); the cold packing is used only if the formally verified checker `vlayout.layout_ok` accepts it (see "Formal verification"); restricted mode does full SoA. Heap-allocated or exported structs are NOT split: that needs whole-program escape analysis and changes the C ABI |
| field reordering | done (opt-in, layout change, never in `-Osuper`) |
| MLGO inliner | done (MoonBit TFLite interpreter, official model, safety budgets) |
| Souper-style superopt | done for integer DAGs of depth ≤4 across basic blocks, z3-proved; no select/min/max/FP ops; the candidate set is enumerated (not CEGIS) |
| FP/SIMD superopt | partial: STOKE finds `mul+add → fma` and similar 8-op XMM sequences, but only *reports* them; under `-ffast-math`/`-ffp-contract=fast`/`opt.stoke-apply` the same rewrites are made by setting LLVM's FP fast-math/contract flags, which LLVM's instcombine/DAG then applies. No FP rewrite is synthesized by limitc's own z3 superoptimizer (z3 FP proofs under fast-math have no exact semantics to prove against) |
| Propeller | done (see "Propeller vs BOLT"). Production-style profiles need LBR (`perf record -b`) + `create_llvm_prof`, which this VM cannot collect (no PMU); limitc accepts such profiles, converts LBR `perf script` text itself (unit-tested with synthetic LBR records), and on machines without LBR uses BOLT instrumentation as the profiler (`--propeller-train`) |
| MLGO regalloc | done against a custom LLVM 19.1.7 with `regalloc-evict-v1.1` compiled in (README guide); effect measured at ±2% (noise) on Lua/sqlite/kphp. Stock distribution LLVMs lack the model |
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
- **macOS** unsupported (Intel and Apple Silicon); Linux AArch64 is supported (see "AArch64").
- **Packaging recipes** (Homebrew, Nix) are written but not published;
  their sha256 is a placeholder.
- **SoA of parameters** (`limit.toml` `rules.soa`, `abi = "params"`)
  rewrites only `T *p` parameters indexed as `p[i].f`.

## Foreign languages (v0.1.3, 2026-11-28)

Rust (`.rs` crate root or `Cargo.toml`), Zig, Fortran, D and Swift sources
are compiled by their own LLVM-19 compilers to bitcode. Rust's comes from a
`-Clinker-plugin-lto` staticlib: bitcode members are merged, native
members (std) are re-archived and cached by content hash. That bitcode is
linked into limitc's LTO module before optimisation. Then, in
`limitc/foreign.mbt` `unify`:

- generic `target-cpu`/`tune-cpu` and baseline-only `target-features` are
  removed, so inlining across languages is allowed;
- Rust-mangled symbols that native objects do not reference are
  internalized;
- fp128 math intrinsics go through noinline wrappers (LLVM 19 inliner crash);
- Swift's call-site `noinline` is dropped, and its autolink entries become
  link flags.

A compiler on another LLVM major produces a native object instead, with a
warning. `-Osuper` does not use closed-world when foreign inputs are
present.

Tests (all in `scripts/release-check.sh`):

| suite | checks |
|---|---|
| `tests/rust/run_rust.sh` | 19: C/Rust/C++ at -O0/-O2/-O3/-Osuper/--no-lto/-g vs rustc+gcc; inlining both ways; Cargo crate with 3 dependencies; PGO; BOLT; ASan in Rust; closed-world; LLVM-20 rustc fallback; aarch64 mixed and Cargo under qemu; missing aarch64 std; `-c` refused |
| `tests/langs/run_langs.sh` | 42: Zig, Fortran, D and Swift at five optimisation levels vs the language's compiler + gcc; inlining both ways; reference build does not inline; fake LLVM-20 / Swift 6.0 compiler fallback; Zig compiler_rt (i128/u256/f128) and aarch64 under qemu; Fortran/D/Swift aarch64 refused with a message |
| `tests/transpiled/run_transpiled.sh` | 8: Nim, V (with Boehm GC), Cython (embedded CPython), Vala (GLib) at -O2/-Osuper vs their own builds |

Benchmarks: `tests/rust/bench/run_bench.sh` and
`tests/langs/bench_langs.sh`. The numbers are in the README.
