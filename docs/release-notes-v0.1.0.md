First public release of **limitc**, a C compiler driver written in pure MoonBit
(fork of mbtcc) that uses the system LLVM 19.

Install (Linux x86_64; needs LLVM 19, e.g. `sudo apt-get install -y libllvm19 libclang-rt-19-dev llvm-19 gcc` on Ubuntu 24.04):

```sh
curl -fsSL https://github.com/hu00yan/limit-c/releases/download/v0.1.0/get.sh | sh
```

Performance, measured against gcc 14 and clang 19 (details in README/LIMITC.md):
- no profile: same speed as clang (same LLVM back end);
- with a profile (PGO, optional BOLT): 3–19 % faster than the best gcc/clang builds on Lua and sqlite;
- restricted mode (restricted C, struct-of-arrays layout): 1.5–1.9× gcc on layout-bound code.

Assets: the binary tarball, `get.sh` (the installer above) and `SHA256SUMS`.
Licence: Apache-2.0; third-party notices in NOTICE and THIRD_PARTY.md.
