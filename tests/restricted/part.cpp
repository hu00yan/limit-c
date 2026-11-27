// C++ calling the restricted C module through its C ABI.
#include <vector>
#include <numeric>
#include "physics.h"
extern "C" double cxx_pipeline(int n) {
  std::vector<float> a(n), b(n);
  std::iota(a.begin(), a.end(), 0.0f);
  for (int i = 0; i < n; i++) b[i] = 0.25f * (float)(n - i);
  saxpy(b.data(), a.data(), 0.5f, n);
  std::vector<Point> pts(n);
  for (int i = 0; i < n; i++) pts[i] = Point{(float)i, (float)(2 * i)};
  scale_points(pts.data(), n, 2.0f);
  Stats s = sim_stats();
  return dot(a.data(), b.data(), n) + pts[n - 1].x + pts[n - 1].y + s.count;
}
