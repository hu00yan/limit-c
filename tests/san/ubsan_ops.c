#include <stdio.h>
#include <limits.h>
#include <stdlib.h>
int main(int argc, char **argv) {
  int big = INT_MAX - 1 + argc;          /* INT_MAX */
  int over = big + argc;                 /* signed overflow */
  int zero = argc - 1;
  int q = 100 / zero;                    /* division by zero */
  int sh = 1 << (31 + argc);             /* shift exponent 32 */
  long m = (long)LONG_MAX * (argc + 1);  /* mul overflow */
  printf("%d %d %d %ld\n", over, q, sh, m);
  return 0;
}
