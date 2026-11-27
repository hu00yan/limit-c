#include <stdio.h>
int idx(int i) { return i; }
int main(int argc, char **argv) { int buf[8]; for (int i = 0; i < 8; i++) buf[i] = i; printf("%d\n", buf[idx(7 + argc)]); return 0; }
