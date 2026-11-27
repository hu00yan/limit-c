#include <stdio.h>
static int add1(int x) { return x + 1; }
static int big(int *a, int n) { int s = 0; for (int i = 0; i < n; i++) { if (a[i] & 1) s += a[i] * 3; else s ^= a[i]; switch (a[i] % 5) { case 0: s++; break; case 1: s--; break; case 2: s *= 2; break; default: s += 7; } } return s; }
int bump(int y) { return add1(y); }
unsigned mix(unsigned a, unsigned b) { volatile unsigned k = 0; unsigned x = (a + b) - b; return (x ^ a) + k; }
int main(int argc, char **argv) { int arr[10]; for (int i = 0; i < 10; i++) arr[i] = i * argc; printf("%d %d %u\n", bump(argc), big(arr, 10), mix(3, 4)); return 0; }
