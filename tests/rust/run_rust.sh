#!/usr/bin/env bash
# Rust + C + C++ in one LTO module (limitc foreign.mbt):
#  1. mixed C/Rust/C++ program vs a plain rustc -O + gcc/g++ build, at
#     -O0/-O2/-O3/-Osuper/--no-lto;
#  2. cross-language inlining both ways (Rust fn inlined into C main, C fn
#     inlined into a Rust fn), checked in the final binary;
#  3. a Cargo crate with three crates.io dependencies vs cargo build + gcc;
#  4. PGO round trip and BOLT on the mixed binary; ASan catching a heap
#     overflow in Rust code; --closed-world with the Rust runtime;
#  5. a rustc with another LLVM major: warning + separate compilation, same output;
#  6. -c on a .rs input is refused with a message.
root="$(cd "$(dirname "$0")/../.." && pwd)"; H="$root/tests/rust"
L="$(sh "$root/scripts/limitc-path.sh")"
command -v rustc >/dev/null && command -v cargo >/dev/null || { echo "rust: skipped (no rustc/cargo)"; exit 0; }
T=$(mktemp -d); pass=0; fail=0
ok() { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1"; [ -f "$T/log" ] && tail -5 "$T/log"; }
NSL=$(rustc --edition 2021 --crate-type=staticlib -O --print native-static-libs "$H/mix.rs" -o "$T/libmixref.a" 2>&1 | sed -n 's/.*native-static-libs: //p')
gcc -O2 -c "$H/mixmain.c" -o "$T/m.o" && g++ -O2 -c "$H/mixpart.cpp" -o "$T/p.o" && g++ "$T/m.o" "$T/p.o" "$T/libmixref.a" $NSL -o "$T/ref"
"$T/ref" > "$T/ref.out" 2>/dev/null
for o in -O0 -O2 -O3 -Osuper "--no-lto -O2" "-g -O2"; do
  if "$L" $o "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/l" 2>"$T/log" && "$T/l" > "$T/l.out" 2>/dev/null && cmp -s "$T/ref.out" "$T/l.out"; then ok "mixed C/Rust/C++ $o"; else bad "mixed C/Rust/C++ $o"; fi
done
# 2. inlining across the language boundary
"$L" -O2 "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/inl" 2>"$T/log"
dis() { objdump -d --no-show-raw-insn "$T/inl" | awk -v f="<$1>:" '$2==f{p=1;next} p&&/^$/{exit} p'; }
if dis main | grep -q "call" && ! dis main | grep -q "call.*<rs_mix>"; then ok "Rust rs_mix inlined into C main"; else bad "Rust rs_mix inlined into C main"; fi
if [ -n "$(dis rs_calls_c)" ] && ! dis rs_calls_c | grep -q "call"; then ok "C c_square inlined into Rust rs_calls_c"; else bad "C c_square inlined into Rust rs_calls_c"; fi
objdump -d --no-show-raw-insn "$T/ref" | awk '$2=="<main>:"{p=1;next} p&&/^$/{exit} p' | grep -q "call.*<rs_mix>" && ok "reference build (separate compilation) calls rs_mix" || bad "reference build calls rs_mix"
# 3. Cargo crate with dependencies
(cd "$H/crate" && env -u RUSTFLAGS cargo rustc --release --quiet --lib --crate-type staticlib 2>"$T/log") &&
  gcc -O2 "$H/cratemain.c" "$H/crate/target/release/librsdemo.a" $NSL -o "$T/cref"
"$T/cref" > "$T/cref.out"
if "$L" -O2 -v "$H/cratemain.c" "$H/crate/Cargo.toml" -o "$T/cl" 2>"$T/log" && grep -q "foreign: [0-9]* bitcode module" "$T/log" && "$T/cl" > "$T/cl.out" && cmp -s "$T/cref.out" "$T/cl.out"; then ok "cargo crate (crc32fast, itoa, smallvec) + C"; else bad "cargo crate + C"; fi
# 4. PGO, BOLT, ASan, closed-world
rm -rf "$T/prof"
if "$L" -O2 -fprofile-generate="$T/prof" "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/pg" 2>"$T/log" && (cd "$T" && ./pg >/dev/null 2>&1) &&
   "$L" -O2 -fprofile-use="$T/prof" "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/pu" 2>"$T/log" && "$T/pu" 2>/dev/null | cmp -s - "$T/ref.out"; then ok "PGO on mixed binary"; else bad "PGO on mixed binary"; fi
if command -v llvm-bolt >/dev/null || [ -x /usr/lib/llvm-19/bin/llvm-bolt ]; then
  if "$L" -O2 "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/bo" --bolt-train="{}" 2>"$T/log" && readelf -S "$T/bo" | grep -q bolt && "$T/bo" 2>/dev/null | cmp -s - "$T/ref.out"; then ok "BOLT on mixed binary"; else bad "BOLT on mixed binary"; fi
fi
if "$L" -fsanitize=address "$H/asanmain.c" "$H/asan.rs" -o "$T/as" 2>"$T/log" && ! "$T/as" > "$T/as.out" 2>&1 && grep -q "heap-buffer-overflow" "$T/as.out"; then ok "ASan catches a heap overflow in Rust code"; else bad "ASan in Rust code"; fi
if "$L" -O2 --closed-world "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/cw" 2>"$T/log" && "$T/cw" 2>/dev/null | cmp -s - "$T/ref.out"; then ok "closed-world with the Rust runtime"; else bad "closed-world with the Rust runtime"; fi
# 5. other LLVM major: separate compilation + warning
cat > "$T/rustc20" <<'S'
#!/bin/sh
if [ "$1" = "-vV" ]; then rustc -vV | sed 's/^LLVM version: .*/LLVM version: 20.1.0/'; else exec rustc "$@"; fi
S
chmod +x "$T/rustc20"
if LIMITC_RUSTC="$T/rustc20" "$L" -O2 "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/v20" 2>"$T/log" && grep -q "uses LLVM 20, limitc uses LLVM 19" "$T/log" &&
   "$T/v20" 2>/dev/null | cmp -s - "$T/ref.out" && objdump -d "$T/v20" | awk '$2=="<main>:"{p=1;next} p&&/^$/{exit} p' | grep -q "call.*<rs_mix>"; then ok "rustc with LLVM 20: warned, linked separately, same output"; else bad "rustc LLVM mismatch fallback"; fi
# 7. aarch64 cross (run under qemu-user), when the aarch64 Rust std is installed
if [ -n "$(ls -d "$(rustc --print target-libdir --target aarch64-unknown-linux-gnu 2>/dev/null)"/libstd-* 2>/dev/null)" ] && command -v aarch64-linux-gnu-gcc >/dev/null; then
  . "$root/tests/aarch64/env.sh"
  if "$L" --target=aarch64-linux-gnu -O2 "$H/mixmain.c" "$H/mix.rs" "$H/mixpart.cpp" -o "$T/a64" 2>"$T/log" && file "$T/a64" | grep -q aarch64 && $A64_RUN "$T/a64" 2>/dev/null | cmp -s - "$T/ref.out"; then ok "aarch64: mixed C/Rust/C++ under qemu"; else bad "aarch64 mixed"; fi
  if "$L" --target=aarch64-linux-gnu -O2 "$H/cratemain.c" "$H/crate/Cargo.toml" -o "$T/a64c" 2>"$T/log" && $A64_RUN "$T/a64c" | cmp -s - "$T/cref.out"; then ok "aarch64: cargo crate + C under qemu"; else bad "aarch64 cargo"; fi
else
  echo "rust aarch64: skipped (apt install libstd-rust-dev:arm64 gcc-aarch64-linux-gnu)"
fi
cat > "$T/rustcnostd" <<'S'
#!/bin/sh
case "$*" in *target-libdir*) echo /nonexistent;; *) exec rustc "$@";; esac
S
chmod +x "$T/rustcnostd"
if LIMITC_RUSTC="$T/rustcnostd" "$L" --target=aarch64-linux-gnu "$H/mixmain.c" "$H/mix.rs" -o "$T/x" 2>"$T/log"; then bad "missing target std accepted"; elif grep -q "Rust standard library for aarch64-unknown-linux-gnu not found" "$T/log"; then ok "missing aarch64 Rust std refused with a message"; else bad "missing std message"; fi
# 6. -c refused
if "$L" -c "$H/mix.rs" -o "$T/x.o" 2>"$T/log"; then bad "-c .rs accepted"; elif grep -q "link mode" "$T/log"; then ok "-c on .rs refused with a message"; else bad "-c .rs message"; fi
echo "rust: pass=$pass fail=$fail"; rm -rf "$T"; [ $fail = 0 ]
