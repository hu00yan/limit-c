#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) { int *a = malloc(4 * sizeof(int)); a[0] = 1; if (a[argc]) puts("yes"); else puts("no"); free(a); return 0; }
