// Arrays sized by their initializer: element counts for scalar elements
// with nested brackets, braces, commas inside calls, designators and ranges.
#include <stdio.h>
struct P { int x, y; };
static int f(int a, int b) { return a * 10 + b; }
#define PAIR(a, b) f(a, b)
int g1[] = {1, 2, 3,};
long g3[] = {[5] = 1, 2, [1] = 3};
int g4[] = {[2 ... 6] = 7, 1};
const char *g5[] = {"a,b", "}", "{", "(,", 0};
double g6[] = {1.5, 2.5e3, -1};
int *g7[] = {&g1[0], &g1[1], g1 + 2};
struct P g8[] = {1, 2, 3, 4, 5}; // brace elision: 3 elements
char g9[][4] = {"ab", "cd", {'x', 'y'}};
_Bool g10[] = {0, 1, 2, -1};
int g11[] = {_Generic(1, int: 1, default: 2), _Generic(1.0, int: 3, default: 4)};
int main(void) {
  int g2[] = {f(1, 2), (3, 4), {5}, PAIR(6, 7), sizeof(int[3]), (int){8}, 1 ? 9 : 10};
  int l1[] = {({ int t = 3, u = 4; t + u; }), 2};
  unsigned long h = 0;
#define N(a) (sizeof(a) / sizeof((a)[0]))
  unsigned long n[] = {N(g1), N(g2), N(g3), N(g4), N(g5), N(g6), N(g7), N(g8), N(g9), N(g10), N(g11), N(l1)};
  for (unsigned i = 0; i < N(n); i++) { printf("%lu ", n[i]); h = h * 31 + n[i]; }
  for (unsigned i = 0; i < N(g2); i++) h = h * 31 + g2[i];
  for (unsigned i = 0; i < N(g3); i++) h = h * 31 + g3[i];
  for (unsigned i = 0; i < N(g4); i++) h = h * 31 + g4[i];
  h = h * 31 + g8[2].x + l1[0] + g10[3] + g11[1] + g9[2][1];
  printf("\n%lu\n", h);
  return (int)(h & 127);
}
