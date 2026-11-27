// C++ half: clang++ is only the frontend; optimisation/link go through limitc
#include <algorithm>
#include <cstdio>
#include <numeric>
#include <vector>
extern "C" long c_square(long x);
extern "C" int cxx_sum_sorted(const int *xs, int n) {
  std::vector<int> v(xs, xs + n);
  std::sort(v.begin(), v.end());
  std::printf("sorted front=%d back=%d sq(3)=%ld\n", v.front(), v.back(), c_square(3));
  return std::accumulate(v.begin(), v.end(), 0);
}
