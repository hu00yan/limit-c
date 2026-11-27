/* Every function here violates restricted mode; limitc must reject them. */
#include <stdlib.h>
#pragma limitc restricted
void add(float *dst, const float *src, int n) { for (int i = 0; i < n; i++) dst[i] += src[i]; }
float *heap(int n) { return malloc(n * sizeof(float)); }                 /* no-dynamic-memory */
void self_alias(float *v, int n) { add(v, v + 1, n - 1); }                /* no-alias */
int punning(float *f) { return *(int *)f; }                                /* no-type-punning */
union U { float f; unsigned u; };
unsigned via_union(float f) { union U u; u.f = f; return u.u; }           /* no-type-punning */
int *from_int(long a) { return (int *)a; }                                 /* no-layout-tricks */
int vla(int n) { int buf[n]; buf[0] = n; return buf[0]; }                 /* no-dynamic-memory */
void fence(void) { __asm__ volatile("" ::: "memory"); }                    /* no-inline-asm */
