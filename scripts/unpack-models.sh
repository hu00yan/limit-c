#!/bin/sh
# The MLGO inliner model is stored base64-encoded (text) in git;
# unpack it to model.tflite next to it. Idempotent.
set -e
R=$(cd "$(dirname "$0")/.." && pwd)
for b in "$R"/third_party/mlgo/*/model.tflite.b64; do
  t="${b%.b64}"
  [ -f "$t" ] && [ "$t" -nt "$b" ] || base64 -d "$b" > "$t"
done
