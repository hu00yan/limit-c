# Sourced by the AArch64 tests: how to run aarch64 binaries on this machine.
# Native on an aarch64 host; elsewhere qemu-user with the Debian cross
# sysroot (apt install qemu-user gcc-aarch64-linux-gnu g++-aarch64-linux-gnu).
LC_TARGET=${LC_TARGET:-aarch64-linux-gnu}
if [ "$(uname -m)" = aarch64 ]; then
  A64_RUN=
else
  A64_RUN=$(command -v qemu-aarch64 || command -v qemu-aarch64-static || true)
  [ -n "$A64_RUN" ] || { echo "aarch64: qemu-aarch64 not found (apt install qemu-user)"; exit 1; }
  export QEMU_LD_PREFIX=${QEMU_LD_PREFIX:-/usr/aarch64-linux-gnu}
fi
command -v "$LC_TARGET-gcc" >/dev/null || { echo "aarch64: $LC_TARGET-gcc not found (apt install gcc-aarch64-linux-gnu)"; exit 1; }
