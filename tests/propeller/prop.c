#include <stdio.h>
#include <stdlib.h>
__attribute__((noinline)) long compute(long n, long k) {
  long s = 0;
  for (long i = 0; i < n; i++) {
    if (i % 1000003 == 7) {            /* cold path */
      s ^= (s << 7) | k;
      fprintf(stderr, "rare %ld\n", i);
    } else {
      s += i * k + (s >> 3);
    }
  }
  return s;
}
__attribute__((noinline)) void rarely(void) { puts("rarely"); }
int main(int argc, char **argv) {
  long n = argc > 1 ? atol(argv[1]) : 3000000;
  if (n < 0) rarely();
  printf("%ld\n", compute(n, 3));
  return 0;
}
