/* Timing harness for Benchmark A.
 * Compares handwritten AoS, Limit-C --profile default, and --profile limit.
 * Compile the generated kernels with
 *   -Denv_step=env_step_limit   (SoA signature)
 *   -Denv_step=env_step_default (AoS signature)
 */
#define _POSIX_C_SOURCE 200112L
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifndef N_AGENTS
#define N_AGENTS 1000000
#endif
#ifndef N_ITERS
#define N_ITERS 50
#endif
#ifndef N_WARMUP
#define N_WARMUP 5
#endif

typedef struct Agent {
  float x;
  float v;
} Agent;

void env_step_limit(float *agents_x, float *agents_v, int32_t n, float dt);
void env_step_default(Agent *agents, int32_t n, float dt);
void env_step_aos(Agent *agents, int32_t n, float dt);

static double now_s(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static float *aligned_alloc_f32(size_t n) {
  void *p = NULL;
  if (posix_memalign(&p, 32, n * sizeof(float)) != 0) {
    abort();
  }
  return (float *)p;
}

static int cmp_double(const void *a, const void *b) {
  double x = *(const double *)a;
  double y = *(const double *)b;
  return (x > y) - (x < y);
}

static double median(double *xs, int n) {
  qsort(xs, (size_t)n, sizeof(double), cmp_double);
  return (n % 2 == 1) ? xs[n / 2] : 0.5 * (xs[n / 2 - 1] + xs[n / 2]);
}

static void fill_aos(Agent *aos, int32_t n) {
  for (int32_t i = 0; i < n; i++) {
    aos[i].x = (float)((i * 17) % 1000) * 0.01f;
    aos[i].v = (float)((i * 13) % 200) * 0.05f - 5.0f;
  }
}

static void fill_soa(float *xs, float *vs, int32_t n) {
  for (int32_t i = 0; i < n; i++) {
    xs[i] = (float)((i * 17) % 1000) * 0.01f;
    vs[i] = (float)((i * 13) % 200) * 0.05f - 5.0f;
  }
}

int main(void) {
  const int32_t n = N_AGENTS;
  const float dt = 0.016f;

  Agent *aos = NULL;
  Agent *def = NULL;
  if (posix_memalign((void **)&aos, 32, (size_t)n * sizeof(Agent)) != 0) abort();
  if (posix_memalign((void **)&def, 32, (size_t)n * sizeof(Agent)) != 0) abort();
  float *xs = aligned_alloc_f32((size_t)n);
  float *vs = aligned_alloc_f32((size_t)n);

  fill_aos(aos, n);
  fill_aos(def, n);
  fill_soa(xs, vs, n);
  env_step_aos(aos, n, dt);
  env_step_default(def, n, dt);
  env_step_limit(xs, vs, n, dt);

  double max_def = 0.0, max_lim = 0.0;
  for (int32_t i = 0; i < n; i++) {
    double d1 = fabs((double)def[i].x - (double)aos[i].x);
    double d2 = fabs((double)xs[i] - (double)aos[i].x);
    if (d1 > max_def) max_def = d1;
    if (d2 > max_lim) max_lim = d2;
  }
  if (max_def > 1e-4 || max_lim > 1e-4) {
    fprintf(stderr, "correctness failed: default max_abs=%.9g limit max_abs=%.9g\n",
            max_def, max_lim);
    return 1;
  }

  double aos_times[N_ITERS], def_times[N_ITERS], lim_times[N_ITERS];
  for (int w = 0; w < N_WARMUP; w++) {
    env_step_aos(aos, n, dt);
    env_step_default(def, n, dt);
    env_step_limit(xs, vs, n, dt);
  }
  for (int k = 0; k < N_ITERS; k++) {
    fill_aos(aos, n);
    double t0 = now_s();
    env_step_aos(aos, n, dt);
    aos_times[k] = now_s() - t0;
  }
  for (int k = 0; k < N_ITERS; k++) {
    fill_aos(def, n);
    double t0 = now_s();
    env_step_default(def, n, dt);
    def_times[k] = now_s() - t0;
  }
  for (int k = 0; k < N_ITERS; k++) {
    fill_soa(xs, vs, n);
    double t0 = now_s();
    env_step_limit(xs, vs, n, dt);
    lim_times[k] = now_s() - t0;
  }

  double aos_med = median(aos_times, N_ITERS);
  double def_med = median(def_times, N_ITERS);
  double lim_med = median(lim_times, N_ITERS);
  printf("n=%d iters=%d warmup=%d\n", n, N_ITERS, N_WARMUP);
  printf("correctness: default_max_abs_err=%.6g limit_max_abs_err=%.6g\n", max_def, max_lim);
  printf("aos_gcc            median_ms=%.4f min_ms=%.4f\n", aos_med * 1e3, aos_times[0] * 1e3);
  printf("limitc_default     median_ms=%.4f min_ms=%.4f\n", def_med * 1e3, def_times[0] * 1e3);
  printf("limitc_limit       median_ms=%.4f min_ms=%.4f\n", lim_med * 1e3, lim_times[0] * 1e3);
  if (lim_med > 0.0) {
    printf("speedup  aos/default=%.3fx  aos/limit=%.3fx\n", aos_med / def_med, aos_med / lim_med);
  }
  free(aos);
  free(def);
  free(xs);
  free(vs);
  return 0;
}
