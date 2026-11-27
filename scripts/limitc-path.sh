#!/bin/sh
# Print the limitc binary the test scripts should use: $LIMITC if set, else
# the newest of the release/debug `moon build` outputs, else release-out/.
# Fails loudly instead of letting a test run a binary that does not exist.
R=$(cd "$(dirname "$0")/.." && pwd)
if [ -n "${LIMITC:-}" ]; then echo "$LIMITC"; exit 0; fi
best=""
for c in "$R/_build/native/release/build/limitc/limitc.exe" "$R/_build/native/debug/build/limitc/limitc.exe" "$R/release-out/limitc"; do
  [ -x "$c" ] || continue
  if [ -z "$best" ] || [ "$c" -nt "$best" ]; then best="$c"; fi
done
[ -n "$best" ] || { echo "limitc-path: no limitc build found; run 'moon build --target native' or set LIMITC" >&2; exit 1; }
echo "$best"
