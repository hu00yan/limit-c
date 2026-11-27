/* C half: compiled by limitc's MoonBit frontend */
#include <stdio.h>
int cxx_sum_sorted(const int *xs, int n); /* defined in C++ */
long c_square(long x) { return x * x; }
int main(void) {
  int xs[] = {9, 2, 7, 4, 5};
  printf("sum=%d sq=%ld\n", cxx_sum_sorted(xs, 5), c_square(12));
  return 0;
}
