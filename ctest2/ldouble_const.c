/* long double constants are exact: decimal literals rounded to the target's
   long double (x87 80-bit / binary128), and constant arithmetic on them
   rounded per operation as gcc folds it. Prints the bit patterns. */
#include <stdio.h>
#include <string.h>
#include <float.h>
static long double g[] = { 0.1L, -0.1L, 3.14159265358979323846264338327950288L, 1e-300L, 1e300L, 2.5L,
  1.0L / 3, 0.1, 123456789012345678901234567890.0L, 1e4000L, 6.5e-4950L, 1e-4940L, 0.3L - 0.1L,
  (0.1L + 0.2L) * 3, -(2.0L / 7) + 1, 1.0L / 3 * 3, 18446744073709551615UL + 0.5L, (long double)0.1f,
  1.18973149535723176502e+4932L, 3.36210314311209350626e-4932L, 1e-4951L };
static void dump(const char *n, long double x) {
  unsigned char b[16] = {0};
  memcpy(b, &x, sizeof x < 16 ? sizeof x : 16);
  printf("%s ", n);
  for (int i = (int)sizeof x - 1; i >= 0; i--) if (sizeof x == 16 && i >= 10 && (LDBL_MANT_DIG == 64)) continue; else printf("%02x", b[i]);
  printf("\n");
}
int main(void) {
  for (unsigned i = 0; i < sizeof g / sizeof g[0]; i++) dump("g", g[i]);
  long double l[] = { 0.1L, -0.1L, 3.14159265358979323846264338327950288L, 1e-300L, 1e300L, 0.3L, 1.1L * 1.1L,
    2.7182818284590452353602874713526624977572L, 1e4000L, 1.0L / 3, 0.3L - 0.1L };
  for (unsigned i = 0; i < sizeof l / sizeof l[0]; i++) dump("l", l[i]);
  return 0;
}
