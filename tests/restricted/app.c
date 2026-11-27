/* Unrestricted C: heap, aliasing calls into unrestricted code, etc. */
#include <stdio.h>
#include <stdlib.h>
#include "physics.h"
double cxx_pipeline(int n);  /* from part.cpp */

int main(void) {
  sim_init(3000, 42u);
  for (int t = 0; t < 200; t++) sim_step(0.01f);
  struct Stats s = sim_stats();
  printf("stats: energy=%.4f max_speed=%.5f count=%d\n", s.energy, s.max_speed, s.count);
  int n = 1000;
  float *x = malloc(n * sizeof *x), *y = malloc(n * sizeof *y);
  for (int i = 0; i < n; i++) { x[i] = (float)i / n; y[i] = 1.0f - x[i]; }
  saxpy(y, x, 2.5f, n);
  printf("saxpy/dot: %.5f\n", dot(x, y, n));
  struct Point pts[3] = {{1, 2}, {3, 4}, {5, 6}};
  scale_points(pts, 3, 0.5f);
  printf("points: %.2f %.2f %.2f %.2f %.2f %.2f\n", pts[0].x, pts[0].y, pts[1].x, pts[1].y, pts[2].x, pts[2].y);
  printf("bytes: %ld\n", checksum_bytes((const unsigned char *)pts, (int)sizeof pts));
  printf("c++: %.5f\n", cxx_pipeline(500));
  free(x); free(y);
  return 0;
}
