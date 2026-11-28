// C++ part: called from Rust.
#include <algorithm>
#include <vector>
extern "C" int cxx_median(const int *xs, unsigned long n) {
  if (n == 0) return 0;
  std::vector<int> v(xs, xs + n);
  std::nth_element(v.begin(), v.begin() + n / 2, v.end());
  return v[n / 2];
}
