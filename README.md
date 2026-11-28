# limitc — a C and C++ compiler written in MoonBit

`limitc` is a C and C++ compiler (including mixed C/C++ projects); its driver, C front end and optimiser are written in MoonBit,
forked from [mbtcc](https://github.com/moonbitlang/mbtcc). Its C front end
follows chibicc's design; it hands LLVM IR to the system **LLVM 19**
(through FFI, never bundled) and adds whole-program, profile-driven and
"restricted C" optimisations on top. Full documentation: [LIMITC.md](LIMITC.md).
Licensing: [LICENSE](LICENSE) (Apache-2.0), [NOTICE](NOTICE),
[THIRD_PARTY.md](THIRD_PARTY.md).

## Platforms

| platform | status |
|---|---|
| Linux x86-64 (glibc) | supported: native compiler and target (SysV ABI) |
| Linux AArch64 (glibc, `aarch64-linux-gnu`) | supported: native compiler (release tarball) and target (AAPCS64), also cross from x86-64 with `--target=aarch64-linux-gnu` |
| macOS (Intel or Apple Silicon) | not supported (Mach-O link line and Darwin's arm64 ABI variant are not implemented) |

The target defaults to the host (the triple of the loaded libLLVM).
Cross-compiling from x86-64:

```sh
sudo apt-get install -y gcc-aarch64-linux-gnu g++-aarch64-linux-gnu   # cross libc + link driver
limitc --target=aarch64-linux-gnu -O2 app.c -o app                       # links with aarch64-linux-gnu-gcc
qemu-aarch64 -L /usr/aarch64-linux-gnu ./app                              # or run it on an arm64 machine
```

On AArch64, `-march=native` (the default) tunes for the host CPU; when
cross-compiling it means generic armv8-a. `-march=armv8.2-a+crypto` and
`-mcpu=neoverse-n1` style values work. `char` is unsigned and `long double`
is IEEE binary128, as with gcc. Every optimisation works on AArch64 except
`--stoke` (x86 XMM search) and Propeller (`-fbasic-block-sections`,
`-fbasic-block-address-map`, `--propeller-*`), which are refused with an
error. BOLT works on an AArch64 host and is refused when cross-compiling (the
instrumentation runtime is per-architecture). Sanitizers when
cross-compiling need the aarch64 compiler-rt (`LIMITC_RT=DIR`, e.g. from
`libclang-rt-19-dev:arm64`). Details and test results: LIMITC.md "AArch64".

## C and C++ (mixed projects)

limitc compiles C, C++, and projects that mix the two. Pass the files
together; C++ is detected by extension (`.cpp .cc .cxx .C .c++`):

```sh
limitc main.c physics.cpp -o app
```

`clang++-19` is used only as the C++ *front end* (`-emit-llvm`, no LLVM
passes). The C files go through limitc's own front end. All modules are
then optimised together by limitc's pipeline (whole-program LTO, PGO,
BOLT, `-Osuper`, …) and linked with the best available linker
(mold, then lld, then gold, then the default).
Requirement: `clang++-19` on `PATH`, needed only when C++ files are present.

```sh
limitc -O2     main.c physics.cpp -o app          # optimised, whole program
limitc -Osuper main.c physics.cpp -o app          # + superoptimiser / extra search
# profile-guided: build instrumented, run a training workload, rebuild
limitc -O2 -fprofile-generate=prof main.c physics.cpp -o app-gen && ./app-gen
limitc -O2 -fprofile-use=prof      main.c physics.cpp -o app
# PGO + BOLT (limitc runs the training command; {} is the binary)
limitc -O2 -fprofile-use=prof --bolt-train="{}" main.c physics.cpp -o app
```

(Every command above was run on 2026-11-27 with a C `main` calling an
`extern "C"` C++ function that uses `std::vector`; all builds print the
same result as `g++ -O2`.)

## How fast is it, honestly?

Measured 2026-11-27 against gcc 14 and clang 19, all `-O3 -march=native`,
on Lua 5.4.7, sqlite 3.46.1 and kphp-kdb hash code (details and logs in
[LIMITC.md](LIMITC.md#benchmarks-vs-gcc-14--clang-19-2026-11-27-0254-0309-pst)):

- **No profile, ordinary C: same speed as clang** (same LLVM back end):
  1.00× clang, 1.01× gcc (range 0.89–1.10; gcc still wins some programs).
- **With a profile (PGO, optionally BOLT): 3–19 % faster** than the best
  gcc or clang build, including their own PGO/PGO+BOLT builds
  (Lua 2371 ms vs gcc's best 2447 ms; sqlite 799 ms vs clang PGO 836 ms
  and gcc PGO 953 ms). Geomean 1.11× vs best gcc, 1.07× vs best clang.
- **Restricted mode** (you promise no malloc, no aliasing, no type punning;
  limitc rewrites internal arrays of structs into struct-of-arrays):
  **1.5–1.9× gcc** on data-layout-bound code.

Niche cases, shown separately because they are not typical programs:
naive triple-loop matrix multiply with Polly is ~21× faster than without
it (3831 → 179 ms; 2.8× gcc, which interchanges the loops itself), and a
synthetic hot/cold field-split benchmark is 2.9× faster (47 → 16 ms).
They are real but say little about ordinary code, so they are not part of
the headline numbers.

## Optimisations, in plain words

"Build cost" is the extra time on top of a normal `-O3` build. "Speedup"
is **ours** (measured on this machine, see LIMITC.md) when we have a
number, otherwise **published** (from the linked source). Every link was
checked on 2026-11-27.

| optimisation | what it does, in one sentence | authoritative source | extra build cost | typical speedup |
|---|---|---|---|---|
| LTO (whole-program) | All source files are optimised together as one unit, so functions can be inlined across files. | [LLVM LTO docs](https://llvm.org/docs/LinkTimeOptimization.html) | Always on in limitc; optimisation is not split across cores (kphp-kdb, per-file: limitc 55 s, gcc 56 s, clang 45 s). | Ours: part of every limitc number; not measured on its own. Published: program-dependent, usually single-digit %. |
| Closed world | When building a finished executable, every function except `main` is marked private, so unused code is deleted and more is inlined. | [LLVM `internalize` pass](https://llvm.org/docs/Passes.html) | None. | Ours: no separate gain measured (included in `-Osuper`). |
| PGO (profile-guided) | Build once with counters, run a typical workload, rebuild using the counts to know which paths are hot. | [Clang PGO docs](https://clang.llvm.org/docs/UsersManual.html#profile-guided-optimization) | One extra build plus one training run (about 2× the build time plus the run). | Ours: Lua 5.6 % (2511 → 2371 ms), sqlite 15 % (955 → 809 ms). |
| AutoFDO | Like PGO, but the profile comes from sampling the normal binary with `perf`, so no special build. | [AutoFDO, CGO 2016](https://research.google/pubs/autofdo-automatic-feedback-directed-optimization-for-warehouse-scale-applications/) | A `perf record` of a run plus a few seconds to convert. | Published: 10.5 % geomean, 85 % of PGO's gain. Ours: no measurable gain (our box has no LBR, only timer samples). |
| BOLT | After linking, rearranges the machine code of the binary so hot code sits together. | [BOLT, CGO 2019](https://research.facebook.com/publications/bolt-a-practical-binary-optimizer-for-data-centers-and-beyond/) | One instrumented training run plus ~2 s (llvm-bolt 0.5 s, 228 MB RAM on Lua). | Published: up to 7 % on data-center apps, up to 20 % on gcc/clang. Ours, on top of PGO: 0–3 %. |
| Propeller | Same goal as BOLT, but the compiler emits each basic block separately and the linker places them. | [Propeller, ASPLOS 2023](https://research.google/pubs/propeller-a-profile-guided-relinking-optimizer-for-warehouse-scale-applications/) | One extra labelled build plus training (~25 s on Lua/sqlite); needs lld. | Published: 1.1–8 %. Ours: ties BOLT (sqlite 826 vs 834 ms; Lua 2457 vs 2452 ms), binary 3× smaller than BOLT's. |
| Polly | Reorders and tiles nested loops over arrays so data is reused while still in cache. | [Polly](https://polly.llvm.org/) | Small; more on files with deep loop nests. | Ours: 21× on naive matmul (niche); 0 on Lua/sqlite. |
| Function / machine-function splitting | Moves rarely executed parts of a function far away so the hot part is smaller and fits the instruction cache. | [Clang `-fsplit-machine-functions`](https://clang.llvm.org/docs/ClangCommandLineReference.html), [LLVM hot/cold splitting talk](https://llvm.org/devmtg/2019-10/slides/Kumar-HotColdSplitting.pdf) | Negligible (MFS needs a profile). | Ours: within noise on Lua/sqlite. |
| Field splitting | Splits an array of structs so frequently used fields are packed together and rarely used ones move to a side array. | [Chilimbi et al., PLDI 1999](https://www.microsoft.com/en-us/research/publication/cache-conscious-structure-definition-2/) | Negligible. | Published: 6–18 % (Java). Ours: 2.9× on a synthetic benchmark (niche). |
| Restricted mode: SoA + `noalias` | Code that promises no malloc, aliasing or type punning gets its internal arrays stored field-by-field and its pointers treated like C `restrict`. | [C `restrict`](https://en.cppreference.com/w/c/language/restrict) | Negligible. | Ours: 1.5–1.9× gcc on layout-bound code. |
| MLGO inliner | A small neural network trained by Google decides which calls to inline. | [MLGO paper (arXiv 2101.04808)](https://arxiv.org/abs/2101.04808) | Small: the model runs once per call site. | Published: up to 7 % smaller code (the model targets size, not speed). Ours: no speed change. |
| MLGO register allocation | A trained policy chooses which value to push out of a CPU register when they run out. | [LLVM RFC](https://discourse.llvm.org/t/rfc-mlgo-regalloc-learned-eviction-policy-for-regalloc/59245) | One-off custom LLVM build (~1 h); none per build. | Published: 0.3–1.5 %. Ours: −2 % to +2 %, i.e. noise. |
| Superoptimiser (Souper-style) | Searches for a shorter instruction sequence and proves with the z3 solver that it computes the same result. | [Souper (arXiv 1711.04422)](https://arxiv.org/abs/1711.04422) | Seconds to minutes (solver calls). | Published: clang binary 4.4 % smaller. Ours: 5 rewrites on test cases, none on Lua. |
| STOKE | Random (MCMC) search over short assembly fragments for faster equivalent code. | [STOKE, ASPLOS 2013](https://theory.stanford.edu/~aiken/publications/papers/asplos13.pdf) | Seconds per fragment. | Published: matches or beats gcc/icc `-O3` on small kernels. Ours: finds an FMA rewrite; report-only unless fast-math. |
| Sanitizers (ASan/TSan/MSan/UBSan) | Add run-time checks that catch memory errors, data races, uninitialised reads and undefined behaviour. | [Clang AddressSanitizer](https://clang.llvm.org/docs/AddressSanitizer.html) | Small. | A debugging tool: makes programs **slower** (published: ~2× for ASan). |
| Linker choice (mold / lld) | Uses a faster linker; the output program is the same. | [mold](https://github.com/rui314/mold), [lld](https://lld.llvm.org/) | Saves link time. | None at run time. |
| `-Osuper` | One switch that turns on everything above that keeps program meaning, plus a profile/BOLT if one exists. | [LIMITC.md](LIMITC.md#super-optimize--osuper) | The sum of the parts it enables. | Ours: no gain without a profile (Lua 2537 vs 2511 ms); best results with a profile (sqlite 799 ms, Lua 2398 ms). |

## limitc: install dependencies

limitc links against the system **LLVM 19** (it is not bundled). One command per platform:

| platform | command |
|---|---|
| Ubuntu 24.04+ / Debian 13+ | `sudo apt-get install -y libllvm19 libclang-rt-19-dev llvm-19 gcc` |
| older Ubuntu / Debian | `wget -qO- https://apt.llvm.org/llvm.sh \| sudo bash -s -- 19 && sudo apt-get install -y libllvm19 libclang-rt-19-dev llvm-19 gcc` |
| Fedora / RHEL (EPEL) | `sudo dnf install -y llvm19-libs compiler-rt19 llvm19 gcc` |
| Linuxbrew | `brew install llvm@19 gcc` |
| macOS | not supported |

`libclang-rt-19-dev` / `compiler-rt19` supplies the sanitizer and profiling runtimes, and `llvm-19` supplies
`llvm-symbolizer`. Optional extras: `bolt-19` (`--bolt-*`), `mold` or `lld-19` (faster linking),
`linux-perf` (AutoFDO), and `libz3-4` (`--superopt`). Building from source also needs `llvm-19-dev`
and [MoonBit](https://www.moonbitlang.com/download).

Install limitc (into `~/.local` by default; `install.sh` only checks the dependencies and prints the command above if one is missing):

```sh
curl -fsSL https://github.com/hu00yan/limit-c/releases/download/v0.1.2/get.sh | sh
```

The installer picks the tarball for the machine (`uname -m`: x86_64 or aarch64), downloads the v0.1.2 tarball, checks it against the release's `SHA256SUMS`, and installs `~/.local/bin/limitc`. From a source checkout instead: `bash scripts/build-release.sh && sh scripts/install.sh --prefix ~/.local release-out/limitc-*-linux-x86_64.tar.gz` (needs MoonBit and `llvm-19-dev`); the aarch64 tarball is cross-built on x86-64 with `bash scripts/build-release-aarch64.sh` (needs the arm64 multiarch `libllvm19` and `libbacktrace-dev`). Benchmark sources are not in the repository: `sh scripts/fetch-bench-sources.sh` downloads them.

### Guide: MLGO register allocation (custom LLVM)

limitc can use LLVM's learned live-range-eviction policy for the greedy
register allocator (`--mlgo-regalloc`, passed to LLVM as
`-regalloc-enable-advisor=release`). Stock distribution LLVMs (Debian, Ubuntu,
Fedora, Homebrew) are built **without** it, so you need your own LLVM 19
build with the model compiled in. limitc itself does not change: it links
`libLLVM.so.19.1` dynamically, so you just point it at the other library.

**Expected gain: small.** Published numbers (Google, all on large
datacenter binaries built with ThinLTO + FDO):
- MLGO regalloc RFC (Trofin et al., LLVM discourse, Nov 2021) and the Google
  Research blog (Jul 2022): +0.3% to +1.5% QPS;
- `regalloc-evict-v1.0` model release: +0.6% to +1.1% QPS;
- `regalloc-evict-v1.1` (Dec 2024, trace-based cost model): about +0.5% on
  some production workloads, up to 7% on some microbenchmarks.

Measured here (2026-11-27, 04:30–04:40 PST, LLVM 19.1.7 + `regalloc-evict-v1.1`, same
limitc binary, `benches/prop_regalloc.sh`, log in
`benches/results/2026-11-27-propeller-regalloc.log`; box load 1.5–3.4, noise
about ±2%; minimum times):

| benchmark | default advisor | MLGO advisor | change |
|---|---|---|---|
| Lua 5.4 total, -O3 | 2679 ms | 2623 ms | −2.1% (noise level) |
| Lua 5.4 total, PGO | 2471 ms | 2473 ms | 0% |
| sqlite speedtest1, -O3 | 972 ms | 990 ms | +1.9% (noise level) |
| sqlite speedtest1, PGO | 859 ms | 875 ms | +1.9% (noise level) |
| kphp crc32 / crc64 / md5 | 494 / 663 / 561 ms | 491 / 651 / 558 ms | −0.6% / −1.8% / −0.5% |

The model does change the generated code (binaries differ) and all outputs
and sqlite `--verify` hashes are identical, but on these programs the effect
is within ±2%, consistent with the published sub-1.5% figures. It is worth
it only for large, hot, register-pressure-heavy code where 0.5–1% matters.

How to build such an LLVM (about 25 minutes of build on 6 cores; disk ~6 GB):

```sh
# 1. TensorFlow (only for the ahead-of-time model compiler) and the model
python3 -m venv venv && venv/bin/pip install tensorflow
curl -LO https://github.com/google/ml-compiler-opt/releases/download/regalloc-evict-v1.1/model.zip && unzip model.zip
venv/bin/saved_model_cli aot_compile_cpu --multithreading false --dir model --tag_set serve \
  --signature_def_key action --output_prefix aot/RegAllocEvictModel --cpp_class llvm::RegAllocEvictModel
# recent TF emits three objects; LLVM 19's CMake expects one
ld -r -o aot/RegAllocEvictModel_all.o aot/RegAllocEvictModel.o aot/RegAllocEvictModel_constants.o aot/RegAllocEvictModel_metadata.o
# 2. recent TF's XLA runtime needs abseil of the same LTS (TF 2.21: 20250814)
git clone --depth 1 -b 20250814.1 https://github.com/abseil/abseil-cpp && \
  cmake -G Ninja -S abseil-cpp -B absl -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_CXX_STANDARD=17 && ninja -C absl
ABSL="-Wl,--start-group $(ls $PWD/absl/absl/*/*.a | tr '\n' ' ') -Wl,--end-group"
# 3. LLVM 19.1.7, X86 only (add AArch64 for --target=aarch64-linux-gnu), shared libLLVM (same soname as the system one)
git clone --depth 1 -b llvmorg-19.1.7 https://github.com/llvm/llvm-project
cmake -G Ninja -S llvm-project/llvm -B build -DCMAKE_BUILD_TYPE=Release -DLLVM_TARGETS_TO_BUILD=X86 \
  -DLLVM_BUILD_LLVM_DYLIB=ON -DLLVM_LINK_LLVM_DYLIB=ON -DLLVM_INCLUDE_TESTS=OFF \
  -DCMAKE_C_COMPILER=clang-19 -DCMAKE_CXX_COMPILER=clang++-19 -DLLVM_USE_LINKER=lld \
  -DTENSORFLOW_AOT_PATH=$(venv/bin/python -c 'import tensorflow,os;print(os.path.dirname(tensorflow.__file__))') \
  -DLLVM_INLINER_MODEL_PATH=none \
  -DLLVM_OVERRIDE_MODEL_HEADER_REGALLOCEVICTMODEL=$PWD/aot/RegAllocEvictModel.h \
  -DLLVM_OVERRIDE_MODEL_OBJECT_REGALLOCEVICTMODEL=$PWD/aot/RegAllocEvictModel_all.o \
  -DCMAKE_SHARED_LINKER_FLAGS="$ABSL" -DCMAKE_EXE_LINKER_FLAGS="$ABSL"
ninja -C build LLVM llc
build/bin/llc -regalloc-enable-advisor=release /dev/null -o /dev/null && echo "model compiled in"
```

Point limitc at it (only for the builds that should use the model):

```sh
LD_LIBRARY_PATH=$PWD/build/lib limitc -O3 --mlgo-regalloc app.c -o app
LD_LIBRARY_PATH=$PWD/build/lib limitc --version   # shows the libLLVM in use
```

Notes: Polly is not in this build (Debian adds it), so do not combine with
`--polly`. With the stock libLLVM, `--mlgo-regalloc` prints LLVM's warning
"Requested regalloc eviction advisor analysis could not be created. Using
default" and the build is unchanged.


---

*The rest of this file is upstream mbtcc's original README.*

# mbtcc

`mbtcc` is a C compiler written in Moonbit, aiming to support the full C11 standard. This project is currently under development.

## Usage

You can compile a C source file as follows:

```bash
mbtcc -file your_source_file.c
```

Or compile a string directly:

```bash
mbtcc -code "int main() { return 0; }"
```

## Compiler Options

*   `-code <code>`: Compile the given code string.
*   `-file <file>`: Compile the code from the specified file.
*   `--print-toks`: Print the tokens after lexing.
*   `--stop-after=lex`: Stop after the lexing phase.
*   `--stop-after=parse`: Stop after the parsing phase.
*   `--help`: Show the help message.

## Roadmap

*   **Improve Preprocessing**: Enhance the preprocessing mechanism to be more robust and feature-complete.
*   **GNU Extensions**: Add support for common GNU extensions to improve compatibility with existing C codebases.
*   **Compiler Options**: Introduce more granular and standardized compiler options for better control over the compilation process.
*   **Semantic Analysis**: Implement comprehensive semantic checks.
*   **Diagnostics**: Provide user-friendly error and warning messages.
*   **Self-Hosting**: Bootstrap the compiler with the C backend generated by the Moonbit compiler itself.
*   **Large-scale Projects**: Compile complex and large-scale projects like Lua or SQLite to test and improve the compiler's capabilities.

## ⚠️ Warning

This project is experimental and under heavy development. It is **not suitable for production environments**. Please use it for educational or experimental purposes only.
