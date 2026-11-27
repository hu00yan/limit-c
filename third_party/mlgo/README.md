# Official LLVM MLGO policy models

Shipped so `--opt mlgo` can actually run a policy. These are the
release artifacts from [google/ml-compiler-opt](https://github.com/google/ml-compiler-opt):

- `inlining-Oz-v1.2/model.tflite` — inliner policy trained for `-Oz`
  ([release](https://github.com/google/ml-compiler-opt/releases/tag/inlining-Oz-v1.2), 2025-04-08)
- `regalloc-evict-v1.1/model.tflite` — register-allocation eviction policy
  ([release](https://github.com/google/ml-compiler-opt/releases/tag/regalloc-evict-v1.1))

Debian LLVM 19 recognizes `-mllvm -enable-ml-inliner` but was not built
with TFLite and has no embedded release model, so
`Could not setup Inlining Advisor` is the in-process result. Limit-C
loads `model.tflite` with LiteRT and applies the official inlining
decisions itself.

The evict model is kept for completeness. It is not applied: hooking
LLVM's register allocator requires an in-process advisor, which this
packaged clang cannot start.

License: the upstream project is Apache-2.0.
