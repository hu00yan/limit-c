/* Smoke program linking kphp-kdb common/{crc32,md5,kdb-data-common}.c.
   Output must be identical when every file is built by limitc or by gcc. */
#include <stdio.h>
#include <string.h>
#include "crc32.h"
#include "md5.h"
#include "kdb-data-common.h"

#include <stdarg.h>
int verbosity = 0;
/* normally from common/server-functions.c */
void kprintf (const char *format, ...) {
  va_list ap;
  va_start (ap, format);
  vfprintf (stderr, format, ap);
  va_end (ap);
}

int main (void) {
  static char buf[1 << 16];
  unsigned x = 12345;
  int i;
  for (i = 0; i < (int) sizeof (buf); i++) {
    x = x * 1103515245u + 12345u;
    buf[i] = (char) (x >> 16);
  }
  printf ("crc32(\"hello\") = %08x\n", compute_crc32 ("hello", 5));
  printf ("crc32(buf) = %08x\n", compute_crc32 (buf, sizeof (buf)));
  unsigned a = compute_crc32 (buf, 1000), b = compute_crc32 (buf + 1000, 3000);
  printf ("crc32_combine ok = %d\n", compute_crc32_combine (a, b, 3000) == compute_crc32 (buf, 4000));
  printf ("crc64(buf) = %016llx\n", crc64 (buf, sizeof (buf)));
  unsigned char out[16];
  char hex[33];
  md5 ((unsigned char *) "The quick brown fox jumps over the lazy dog", 43, out);
  for (i = 0; i < 16; i++) sprintf (hex + 2 * i, "%02x", out[i]);
  printf ("md5(fox) = %s\n", hex);
  md5_hex (buf, sizeof (buf), hex);
  hex[32] = 0;
  printf ("md5_hex(buf) = %s\n", hex);
  init_dyn_data ();
  long used0 = dyn_used_memory ();
  char *p[100];
  for (i = 0; i < 100; i++) { p[i] = zmalloc (16 + i); memset (p[i], i, 16 + i); }
  for (i = 0; i < 100; i += 2) zfree (p[i], 16 + i);
  char *s = zstrdup ("kphp-kdb");
  printf ("zstrdup = %s, used delta = %ld\n", s, dyn_used_memory () - used0);
  int sum = 0;
  for (i = 1; i < 100; i += 2) sum += p[i][15];
  printf ("sum = %d\n", sum);
  return 0;
}
