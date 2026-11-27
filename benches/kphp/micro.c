/* kphp-kdb microbench: crc32 / crc64 / md5 throughput on kphp-kdb's own
   common/{crc32,md5}.c. Prints ms per kernel and a checksum. */
#include <stdio.h>
#include <stdarg.h>
#include <time.h>
#include "crc32.h"
#include "md5.h"
int verbosity = 0;
void kprintf (const char *f, ...) { va_list ap; va_start (ap, f); vfprintf (stderr, f, ap); va_end (ap); }
static double now (void) { struct timespec t; clock_gettime (CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static char buf[1 << 20];
int main (void) {
  unsigned x = 1; for (int i = 0; i < (int) sizeof buf; i++) { x = x * 1103515245u + 12345u; buf[i] = (char) (x >> 16); }
  unsigned c = 0; unsigned long long c64 = 0; unsigned char o[16]; unsigned acc = 0;
  double t0 = now (); for (int r = 0; r < 600; r++) c = crc32_partial (buf, sizeof buf, c);
  double t1 = now (); for (int r = 0; r < 300; r++) c64 = crc64_partial (buf, sizeof buf, c64);
  double t2 = now (); for (int r = 0; r < 300; r++) { md5 ((unsigned char *) buf, sizeof buf, o); acc += o[r & 15]; buf[r] ^= o[0]; }
  double t3 = now ();
  printf ("crc32 %.0f ms\ncrc64 %.0f ms\nmd5 %.0f ms\nchecksum %08x %016llx %u\n", t1 - t0, t2 - t1, t3 - t2, c, c64, acc);
  return 0;
}
