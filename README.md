> **This fork:** the working Limit-C compiler (`limitc`) is documented in [LIMITC.md](LIMITC.md). The sections below describe upstream mbtcc.

## limitc: install dependencies

limitc links against the system **LLVM 19** (it is not bundled). One command per platform:

| platform | command |
|---|---|
| Ubuntu 24.04+ / Debian 13+ | `sudo apt-get install -y libllvm19 libclang-rt-19-dev llvm-19 gcc` |
| older Ubuntu / Debian | `wget -qO- https://apt.llvm.org/llvm.sh \| sudo bash -s -- 19 && sudo apt-get install -y libllvm19 libclang-rt-19-dev llvm-19 gcc` |
| Fedora / RHEL (EPEL) | `sudo dnf install -y llvm19-libs compiler-rt19 llvm19 gcc` |
| Linuxbrew | `brew install llvm@19 gcc` |
| macOS | not supported yet (x86-64 SysV/ELF only) |

`libclang-rt-19-dev` / `compiler-rt19` supplies the sanitizer and profiling runtimes, and `llvm-19` supplies
`llvm-symbolizer`. Optional extras: `bolt-19` (`--bolt-*`), `mold` or `lld-19` (faster linking),
`linux-perf` (AutoFDO), and `libz3-4` (`--superopt`). Building from source also needs `llvm-19-dev`
and [MoonBit](https://www.moonbitlang.com/download).

Install limitc (into `~/.local` by default; `install.sh` only checks the dependencies and prints the command above if one is missing):

```sh
scripts/build-release.sh && sh scripts/install.sh --prefix ~/.local release-out/limitc-*-linux-x86_64.tar.gz
```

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
# 3. LLVM 19.1.7, X86 only, shared libLLVM (same soname as the system one)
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


# mbtcc

[中文](#mbtcc-1)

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

---

# mbtcc

`mbtcc` 是一个使用 Moonbit 编写的 C 语言编译器，目标是支持完整的 C11 标准。项目正在积极开发中。

## 使用方法

你可以像下面这样编译一个 C 源文件：

```bash
mbtcc -file your_source_file.c
```

或者直接编译一个代码字符串：

```bash
mbtcc -code "int main() { return 0; }"
```

## 编译选项

*   `-code <code>`: 编译给定的代码字符串。
*   `-file <file>`: 编译指定的源文件。
*   `--print-toks`: 在词法分析后打印 token 序列。
*   `--stop-after=lex`: 在词法分析阶段结束后停止。
*   `--stop-after=parse`: 在语法分析阶段结束后停止。
*   `--help`: 显示帮助信息。

## 开发计划 (Roadmap)

*   **完善预处理机制**: 增强预处理器，使其功能更完整、更健壮。
*   **支持 GNU 扩展**: 增加对常见 GNU 扩展的支持，以提高与现有 C 代码库的兼容性。
*   **更多编译选项**: 引入更多、更规范的编译选项，以便更好地控制编译过程。
*   **语义检查**: 实现全面的语义检查。
*   **诊断信息**: 提供友好的错误和警告提示。
*   **自举**: 使用 Moonbit 编译器自身生成的 C 后端来编译本编译器。
*   **大型项目**: 编译例如 Lua、SQLite 等复杂大型项目，以测试和提升编译器能力。

## ⚠️ 警告

本项目是实验性的，正在密集开发中，**不适合在生产环境中使用**。请仅将其用于学习或实验目的。
