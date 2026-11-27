#include <stdio.h>
#include <string.h>
struct P { double x; long tag; char pad[16]; };
static struct P ps[64];
static struct P qs[64];
static double sum(struct P *p, int n) { double s = 0; for (int i = 0; i < n; i++) s += p[i].x; return s; }
int main(void) {
  for (int i = 0; i < 64; i++) { ps[i].x = i; ps[i].tag = i * 3; qs[i].x = 2 * i; qs[i].tag = i; }
  memcpy(&qs[1], &qs[2], sizeof qs[1]);           /* whole-element use: qs must stay AoS */
  struct P *pp = ps;                               /* decayed pointer: ps must stay AoS */
  long t = 0; for (int i = 0; i < 64; i++) t += ps[i].tag + qs[i].tag;
  printf("%.1f %.1f %ld\n", sum(pp, 64), qs[1].x, t);
  return 0;
}
