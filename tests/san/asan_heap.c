#include <stdlib.h>
#include <stdio.h>
int main(int argc, char **argv) {
  int *a = malloc(10 * sizeof(int));
  for (int i = 0; i <= 10 + argc - 1; i++) a[i] = i; /* writes a[10] */
  printf("%d\n", a[3]);
  free(a);
  return 0;
}
