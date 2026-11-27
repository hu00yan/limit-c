# Third-party components

Everything in this repository is under a permissive license. Nothing
proprietary or unlicensed is committed, and no third-party benchmark source
is vendored.

## In the repository

| component | where | license | copyright / origin |
|---|---|---|---|
| mbtcc (upstream of this fork: lexer, parser, codegen, main, color, …) | repository root | Apache-2.0 ([LICENSE](LICENSE)) | 2025 International Digital Economy Academy, https://github.com/moonbitlang/mbtcc |
| limitc additions (cfront, llvm, profile, superopt, mlgo, stoke, vlayout, limitc, tests, benches, scripts, docs) | repository root | Apache-2.0 ([LICENSE](LICENSE)) | 2026 Tenghu Zhang |
| chibicc: test suite and original headers (used by `tests/run_chibicc.sh`); `cfront` follows chibicc's architecture | `chibicc/` | MIT ([chibicc/LICENSE](chibicc/LICENSE)) | 2019 Rui Ueyama, https://github.com/rui314/chibicc |
| ANTLR C grammar | `parser/c.g4` | BSD (header of the file) | 2013 Sam Harwell |
| MLGO policy model `inlining-Oz-v1.2` (TFLite, base64 in `model.tflite.b64`) and the specs of `regalloc-evict-v1.1` | `third_party/mlgo/` | Apache-2.0 | Google LLC, https://github.com/google/ml-compiler-opt (release assets) |

The TFLite flatbuffer layout is read by hand-written MoonBit code
(`mlgo/tflite.mbt`); no TensorFlow/TFLite schema or source file is copied.

## Linked or used at run time (not in the repository, not bundled)

| component | how it is used | license |
|---|---|---|
| LLVM 19 (`libLLVM.so.19.1`, compiler-rt, BOLT, lld, Polly) | dynamic library / external tools from the system package | Apache-2.0 WITH LLVM-exception |
| z3 (`libz3.so.4`) | `dlopen` for `--superopt` | MIT |
| clang++ | C++ front end for `.cpp` inputs | Apache-2.0 WITH LLVM-exception |
| MoonBit toolchain, `moonbitlang/core`, `moonbitlang/x` | build only | Apache-2.0 (libraries) |
| Why3, z3 | `moon prove` in the release check only | LGPL-2.1 / MIT |

## Benchmark inputs (downloaded by `scripts/fetch-bench-sources.sh`, never committed)

| component | license |
|---|---|
| Lua 5.4.7 and its test suite | MIT (https://www.lua.org/license.html) |
| sqlite 3.46.1 amalgamation and `speedtest1.c` | public domain (https://sqlite.org/copyright.html) |
| kphp-kdb (https://github.com/VKCOM/kphp-kdb) | GPL-2.0 / LGPL-2.1. Only used as compile-time test input. `benches/kphp/micro.c` and `tests/kphp/kphp_smoke.c` are our own files that include its headers; no kphp-kdb code is in this repository or in any release artifact. |

`benches/lua/*.lua` are our own small programs in the style of the
Computer Language Benchmarks Game.
