/* C side of the Fortran test (bind(c) procedures; Fortran I/O runtime). */
#include <stdio.h>
#ifndef ITERS
#define ITERS 1000000
#endif
double f_axpy_sum(int, double, const double *, double *); long f_calls_c(long); void f_report(int); float f_scale(float);
long c_square(long x) { return x * x; }
int main(void) {
  double x[4] = {1, 2, 3, 4}, y[4] = {0.5, 0.5, 0.5, 0.5};
  float acc = 0;
  for (int i = 0; i < ITERS; i++) acc += f_scale((float)(i % 1000));
  printf("%.3f %ld %.1f\n", f_axpy_sum(4, 2.0, x, y), f_calls_c(9), acc);
  fflush(stdout);
  f_report(10);
  return 0;
}
