#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <time.h>
float rs_scale(float); int rs_clamp(int, int, int); uint64_t rs_total(const uint32_t *, unsigned long);
uint32_t c_score(uint32_t x) { return (x ^ (x >> 5)) & 255; }
#define N 4096
static float a[N]; static int b[N]; static uint32_t u[N];
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
int main(int argc, char **argv) {
  int reps = argc > 1 ? atoi(argv[1]) : 100000;
  for (int i = 0; i < N; i++) { a[i] = (float)(i % 97) * 0.01f; b[i] = (i * 7919) % 2001 - 1000; u[i] = (uint32_t)i * 2654435761u; }
  double t0 = now(); float fs = 0;
  for (int r = 0; r < reps; r++) { for (int i = 0; i < N; i++) a[i] = rs_scale(a[i]) * 0.5f; fs += a[r % N]; }
  double t1 = now(); long cs = 0;
  for (int r = 0; r < reps; r++) for (int i = 0; i < N; i++) cs += rs_clamp(b[i] + r % 7, -500, 500);
  double t2 = now(); uint64_t ts = 0;
  for (int r = 0; r < reps; r++) { u[r % N] ^= (uint32_t)r; ts += rs_total(u, N); }
  double t3 = now();
  printf("%.4f %ld %llu\n", fs, cs, (unsigned long long)ts);
  fprintf(stderr, "scale(C->Rust) %.3f s  clamp(C->Rust) %.3f s  total(Rust->C) %.3f s\n", t1 - t0, t2 - t1, t3 - t2);
  return 0;
}
