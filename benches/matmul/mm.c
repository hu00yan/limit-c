/* dense gemm C += A*B, N=1024, naive i-j-k loops (Polly / loop-tiling target) */
#include <stdio.h>
#define N 1024
static float A[N][N], B[N][N], C[N][N];
int main (void) {
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) { A[i][j] = (float) ((i * j) % 7) / 7; B[i][j] = (float) ((i + j) % 5) / 5; }
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) for (int k = 0; k < N; k++) C[i][j] += A[i][k] * B[k][j];
  double s = 0; for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) s += C[i][j];
  printf ("%.3f\n", s); return 0;
}
