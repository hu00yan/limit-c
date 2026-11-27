/* Public C ABI of the restricted physics module (usable from C and C++). */
#ifndef PHYSICS_H
#define PHYSICS_H
#ifdef __cplusplus
extern "C" {
#endif
struct Point { float x, y; };
struct Stats { double energy; float max_speed; int count; };
void sim_init(int n, unsigned seed);
void sim_step(float dt);
struct Stats sim_stats(void);
void saxpy(float *y, const float *x, float a, int n);
void scale_points(struct Point *pts, int n, float k);
double dot(const float *a, const float *b, int n);
long checksum_bytes(const unsigned char *p, int n);
#ifdef __cplusplus
}
#endif
#endif
