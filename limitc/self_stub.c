// Self-location for the data-dir search in paths.mbt.
#include <string.h>
#include <unistd.h>
#include "moonbit.h"

MOONBIT_FFI_EXPORT moonbit_bytes_t lc_self_exe(void) {
  char buf[4096];
  ssize_t n = readlink("/proc/self/exe", buf, sizeof buf - 1);
  if (n < 0) n = 0;
  moonbit_bytes_t b = moonbit_make_bytes((int32_t)n, 0);
  memcpy(b, buf, (size_t)n);
  return b;
}
