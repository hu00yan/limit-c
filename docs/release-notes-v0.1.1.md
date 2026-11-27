# limitc 0.1.1 (2026-11-27)

Follows 0.1.0 (released earlier the same day).

- **C and C++**: README now documents mixed C/C++ builds
  (`limitc main.c physics.cpp -o app`; clang++-19 is the C++ front end only).
- **Faster compiles**: 6–8 % less time than 0.1.0 on the 267 kphp-kdb files
  (gap to clang 19 with the same target: ~19 % → ~11 %). See LIMITC.md,
  "Compile speed vs clang".
- **Fixes**: GNU case ranges crossing 2^31 (unsigned) or 2^63 were dropped;
  a case range ending at INT64_MAX hung the compiler; overlapping case values
  are now rejected (as gcc/clang do).
- **Release gate**: `scripts/release-check.sh` also runs the Lua 5.4.7 test
  suite and sqlite `speedtest1 --verify` against gcc builds, and negative tests.
- Building a release builds only the `limitc` package (38.8 s → 22.9 s clean).

Skipped on purpose (no measurable gain): select/min/max superoptimisation,
profile-driven field splitting of ordinary code, static/LTO libc.
