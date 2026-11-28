/* C side of the D test: druntime is initialised by C (rt_init/rt_term); the D
   code allocates with the GC and uses Phobos. */
#include <stdio.h>
#ifndef ITERS
#define ITERS 1000000
#endif
#include <stdint.h>
int rt_init(void); int rt_term(void);
uint64_t d_mix(uint64_t); long d_calls_c(long); unsigned long d_describe(int *, unsigned long, char *, unsigned long);
long c_square(long x) { return x * x; }
int main(void) {
  rt_init();
  uint64_t h = 1;
  for (int i = 0; i < ITERS; i++) h = d_mix(h + (uint64_t)i);
  int a[] = {4, -1, 7, 2};
  char buf[128];
  d_describe(a, 4, buf, sizeof buf);
  printf("%llu %ld %s\n", (unsigned long long)h, d_calls_c(9), buf);
  rt_term();
  return 0;
}
