/* C part: calls Rust in a hot loop (rs_mix should be inlined into main) and
   is called back from Rust (c_square should be inlined into rs_calls_c). */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
uint64_t rs_mix(uint64_t);
long rs_calls_c(long);
struct Pair { int a; double b; };
struct Pair rs_pair(struct Pair, int);
unsigned long rs_word_stats(const char *, unsigned long, char *, unsigned long);
int rs_checked_div(int, int);
double rs_sum_sq(const double *, unsigned long);
long c_square(long x) { return x * x; }
int main(void) {
  uint64_t h = 1;
  for (int i = 0; i < 20000000; i++) h = rs_mix(h + (uint64_t)i);
  struct Pair p = rs_pair((struct Pair){7, 3.0}, 4);
  const char *t = "the quick brown fox jumps over the lazy dog the fox";
  char buf[128];
  rs_word_stats(t, strlen(t), buf, sizeof buf);
  double xs[] = {1.5, 2.5, -3.0};
  printf("h=%llu calls_c=%ld pair=%d,%.3f\n", (unsigned long long)h, rs_calls_c(9), p.a, p.b);
  printf("%s\n", buf);
  printf("div=%d,%d sumsq=%.2f\n", rs_checked_div(17, 5), rs_checked_div(1, 0), rs_sum_sq(xs, 3));
  return 0;
}
