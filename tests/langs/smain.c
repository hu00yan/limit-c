/* C side of the Swift test: sw_mix is inlined into main, c_square into sw_calls_c. */
#include <stdio.h>
#ifndef ITERS
#define ITERS 1000000
#endif
#include <stdint.h>
uint64_t sw_mix(uint64_t); long sw_calls_c(long); int sw_describe(int);
long c_square(long x) { return x * x; }
int main(void) {
  uint64_t h = 1;
  for (int i = 0; i < ITERS; i++) h = sw_mix(h + (uint64_t)i);
  printf("%llu %ld\n", (unsigned long long)h, sw_calls_c(9));
  fflush(stdout);
  printf("%d\n", sw_describe(10));
  return 0;
}
