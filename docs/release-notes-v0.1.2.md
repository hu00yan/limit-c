# limitc 0.1.2 (2026-11-27)

- **Linux AArch64** (`aarch64-linux-gnu`): native compiler (new
  `limitc-0.1.2-linux-aarch64.tar.gz`, needs the arm64 `libllvm19`) and
  cross-compilation from x86-64 with `--target=aarch64-linux-gnu`.
  AAPCS64 lowering (HFAs, ≤16-byte aggregates in registers, larger by
  reference, `sret`), the AAPCS64 `va_list` and `va_arg`, unsigned plain
  `char`, binary128 `long double`. `get.sh` picks the tarball by `uname -m`.
  macOS is not supported.
- Every optimisation works on AArch64 except `--stoke` and Propeller, which
  are refused with an error. BOLT needs an AArch64 host and is refused when
  cross-compiling. TSan/MSan are build-tested only, because they cannot run
  under qemu-user.
- **Exact long double constants** (both targets): `0.1L` and similar literals,
  and constant arithmetic on them, now match gcc bit for bit. Before this
  release they were rounded through `double`.
- Tests: aarch64 ctest 110/110 against aarch64 gcc. A randomized ABI
  differential test against gcc, run in both call directions, passed
  100 seeds × 80 functions. The Lua test suite and sqlite `--verify` match
  gcc at -O2/-O3/-Osuper under qemu. Sanitizer, optimisation-matrix and
  mixed C/C++ tests pass. All of these now run in `scripts/release-check.sh`.
- AArch64 performance has not been measured. qemu timings mean nothing for
  that, and no ARM hardware was available.

Details: LIMITC.md, "AArch64".
