/* C side of the Zig test: zig_mix is inlined into main, c_square into zig_calls_c. */
#include <stdio.h>
#ifndef ITERS
#define ITERS 1000000
#endif
#include <stdint.h>
uint64_t zig_mix(uint64_t); long zig_calls_c(long); long zig_sort_sum(int *, unsigned long);
long c_square(long x) { return x * x; }
int main(void) {
  uint64_t h = 1;
  for (int i = 0; i < ITERS; i++) h = zig_mix(h + (uint64_t)i);
  int a[] = {5, -2, 9, 1, 7, 3};
  long s = zig_sort_sum(a, 6);
  printf("%llu %ld %ld\n", (unsigned long long)h, zig_calls_c(9), s);
  return 0;
}
