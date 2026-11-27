/* Restricted C: no heap, no aliasing between pointer params, no type punning.
   The internal particle array is stored as SoA by limitc (nested structs are
   flattened); the exported functions keep the plain C ABI. */
#include "physics.h"

#pragma limitc restricted

struct Vec2 { float x, y; };
struct Particle { struct Vec2 pos, vel; float mass; int alive; };
#define MAXP 4096
static struct Particle parts[MAXP];
static int nparts;

static unsigned rng(unsigned *s) { *s = *s * 1103515245u + 12345u; return (*s >> 8) & 0xffff; }

void sim_init(int n, unsigned seed) {
  if (n > MAXP) n = MAXP;
  nparts = n;
  for (int i = 0; i < n; i++) {
    parts[i].pos.x = (float)rng(&seed) / 65536.0f;
    parts[i].pos.y = (float)rng(&seed) / 65536.0f;
    parts[i].vel.x = ((float)rng(&seed) - 32768.0f) / 65536.0f;
    parts[i].vel.y = ((float)rng(&seed) - 32768.0f) / 65536.0f;
    parts[i].mass = 1.0f + (float)(i % 7);
    parts[i].alive = 1;
  }
}

void sim_step(float dt) {
  for (int i = 0; i < nparts; i++) {
    parts[i].vel.y = parts[i].vel.y - 9.81f * dt;
    parts[i].pos.x = parts[i].pos.x + parts[i].vel.x * dt;
    parts[i].pos.y = parts[i].pos.y + parts[i].vel.y * dt;
    if (parts[i].pos.y < 0.0f) { parts[i].pos.y = -parts[i].pos.y; parts[i].vel.y = -parts[i].vel.y * 0.9f; }
  }
}

struct Stats sim_stats(void) {
  struct Stats s = {0.0, 0.0f, 0};
  for (int i = 0; i < nparts; i++) {
    float v2 = parts[i].vel.x * parts[i].vel.x + parts[i].vel.y * parts[i].vel.y;
    s.energy += 0.5 * parts[i].mass * v2;
    if (v2 > s.max_speed) s.max_speed = v2;
    s.count += parts[i].alive;
  }
  return s;
}

/* exported, restricted: y and x are declared non-aliasing (noalias) */
void saxpy(float *y, const float *x, float a, int n) {
  for (int i = 0; i < n; i++) y[i] = y[i] + a * x[i];
}

/* struct pointer parameter: C ABI unchanged (AoS), callable from C/C++ */
void scale_points(struct Point *pts, int n, float k) {
  for (int i = 0; i < n; i++) { pts[i].x = pts[i].x * k; pts[i].y = pts[i].y * k; }
}

double dot(const float *a, const float *b, int n) {
  double s = 0;
  for (int i = 0; i < n; i++) s += (double)a[i] * b[i];
  return s;
}

#pragma limitc unrestricted

/* ordinary C again: byte-level access is fine here */
long checksum_bytes(const unsigned char *p, int n) {
  long h = 0;
  for (int i = 0; i < n; i++) h = h * 31 + p[i];
  return h;
}
