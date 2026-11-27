/* Restricted-mode layout benchmark: an internal array of nested structs with
   hot (pos/vel) and cold (colour, id, charge, ...) fields. In restricted mode
   limitc stores `ps` as SoA (one array per scalar leaf), so the hot loop
   streams only the fields it touches and vectorizes. Build with
   -DPLAIN to drop the pragma (same code, normal C layout). */
#include <stdio.h>
#include <time.h>
#ifndef PLAIN
#pragma limitc restricted
#endif
struct V3 { float x, y, z; };
struct Particle { struct V3 pos, vel; float mass, charge, radius; int id, kind, colour; double birth, energy; };
#define N 200000
static struct Particle ps[N];

void init(void) {
  unsigned s = 1;
  for (int i = 0; i < N; i++) {
    s = s * 1103515245u + 12345u; ps[i].pos.x = (float)(s >> 16) / 65536.0f;
    s = s * 1103515245u + 12345u; ps[i].pos.y = (float)(s >> 16) / 65536.0f;
    s = s * 1103515245u + 12345u; ps[i].pos.z = (float)(s >> 16) / 65536.0f;
    ps[i].vel.x = 0.01f; ps[i].vel.y = 0.0f; ps[i].vel.z = -0.02f;
    ps[i].mass = 1.0f + (float)(i % 5); ps[i].charge = 0.0f; ps[i].radius = 0.1f;
    ps[i].id = i; ps[i].kind = i % 3; ps[i].colour = 0; ps[i].birth = 0.0; ps[i].energy = 0.0;
  }
}

void step(float dt) {
  for (int i = 0; i < N; i++) {
    ps[i].vel.z = ps[i].vel.z - 9.81f * dt;
    ps[i].pos.x = ps[i].pos.x + ps[i].vel.x * dt;
    ps[i].pos.y = ps[i].pos.y + ps[i].vel.y * dt;
    ps[i].pos.z = ps[i].pos.z + ps[i].vel.z * dt;
    if (ps[i].pos.z < 0.0f) { ps[i].pos.z = 0.0f - ps[i].pos.z; ps[i].vel.z = 0.0f - ps[i].vel.z * 0.8f; }
  }
}

double kinetic(void) {
  double e = 0;
  for (int i = 0; i < N; i++)
    e += 0.5 * ps[i].mass * (ps[i].vel.x * ps[i].vel.x + ps[i].vel.y * ps[i].vel.y + ps[i].vel.z * ps[i].vel.z);
  return e;
}

#ifndef PLAIN
#pragma limitc unrestricted
#endif
int main(void) {
  init();
  struct timespec a, b; clock_gettime(CLOCK_MONOTONIC, &a);
  for (int t = 0; t < 500; t++) step(0.001f);
  clock_gettime(CLOCK_MONOTONIC, &b);
  printf("energy=%.3f time_ms=%.1f\n", kinetic(), (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6);
  return 0;
}
