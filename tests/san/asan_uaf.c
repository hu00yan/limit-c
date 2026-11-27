#include <stdlib.h>
#include <string.h>
#include <stdio.h>
static char *keep(const char *s) { char *p = strdup(s); free(p); return p; }
int main(void) { char *p = keep("hello"); printf("%c\n", p[1]); return 0; }
