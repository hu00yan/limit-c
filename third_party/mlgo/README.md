# Official LLVM MLGO policy models

Shipped so `--opt mlgo` can actually run a policy. These are the
release artifacts from [google/ml-compiler-opt](https://github.com/google/ml-compiler-opt):

- `inlining-Oz-v1.2/model.tflite` (stored as `model.tflite.b64`; `scripts/unpack-models.sh` decodes it) — inliner policy trained for `-Oz`
  ([release](https://github.com/google/ml-compiler-opt/releases/tag/inlining-Oz-v1.2), 2025-04-08)
- `regalloc-evict-v1.1/` (specs only; the model itself is the release's `model.zip`, compiled into a custom LLVM) — register-allocation eviction policy
  ([release](https://github.com/google/ml-compiler-opt/releases/tag/regalloc-evict-v1.1))

License: Apache-2.0 (same as google/ml-compiler-opt), Copyright Google LLC.

`--mlgo` loads the inliner model with limitc's own TFLite interpreter
(pure MoonBit, `mlgo/tflite.mbt`) and applies its decisions to the IR.
The eviction model is compiled ahead-of-time into a custom libLLVM for
`--mlgo-regalloc`; see the README guide "MLGO register allocation".
