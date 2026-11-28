# limitc 0.1.3 (2026-11-28)

- **Rust, C and C++ in one LTO module.** `limitc main.c lib.rs -o app`,
  or a Cargo library crate via its `Cargo.toml`. Rust inlines into C and C
  into Rust. PGO, BOLT, sanitizers and `-Osuper` work on mixed binaries.
  It needs a rustc built on LLVM 19 (Debian 13 rustc 1.85, or rustup
  1.82–1.86). With any other rustc, limitc warns and links rustc's native
  code without cross-language optimisation. aarch64 cross builds work with
  the arm64 Rust standard library.
- **Zig 0.14, Fortran (flang-19), D (LDC 1.40) and Swift 6.1/6.2** are
  merged the same way, each with its runtime: Zig's compiler_rt, the Flang
  runtime, druntime/phobos, or swiftrt plus the autolink libraries. A
  compiler on another LLVM version gets a warning and a separate link.
  Zig also cross-compiles to aarch64. Cross builds for Fortran and D need
  the target runtime (`LIMITC_FLANG_RT`, `LIMITC_LDC_RT`); Swift cross
  builds are refused.
- **Nim, V, Cython, Vala**: their generated C builds with limitc, and the
  output matches each language's own build. Commands are in the README.
- The C++ front end is always `clang++-19` (override: `LIMITC_CLANGXX`), so a `clang++` from another toolchain earlier on `PATH` (Swift ships one) cannot feed LLVM 19 unreadable bitcode.
- C front end fixes found along the way:
  - a macro argument is now expanded once (`__COUNTER__` in GLib's
    `G_LIKELY`);
  - new: `__builtin_{add,sub,mul}_overflow` and the typed forms,
    `__int128_t`/`__uint128_t`, `__atomic_test_and_set`/`__atomic_clear`,
    `__ATOMIC_*`, `__builtin_unwind_init`.
- Works around an LLVM 19 crash in the inliner when an fp128 math intrinsic
  has a constant argument (`opt -O2` segfaults too).
- Measured:
  - C↔Rust kernels run 10–20× faster than separately optimised objects,
    about the same as rustc+clang ThinLTO.
  - A Fortran loop called from C runs 3.3× faster.
  - Zig, D and Swift loops that are serial dependency chains do not change
    (inlining is verified anyway).

Details: README "Rust, C and C++ together"; LIMITC.md "Foreign languages".
