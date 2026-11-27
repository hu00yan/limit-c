#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
static long c; static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static void *w(void *p) { for (int i = 0; i < 1000; i++) { pthread_mutex_lock(&mu); c++; pthread_mutex_unlock(&mu); } return p; }
int main(void) { int *a = calloc(16, sizeof(int)); for (int i = 0; i < 16; i++) a[i] = i * i; long s = 0; for (int i = 0; i < 16; i++) s += a[i]; free(a);
  pthread_t t1, t2; pthread_create(&t1, 0, w, 0); pthread_create(&t2, 0, w, 0); pthread_join(t1, 0); pthread_join(t2, 0); printf("%ld %ld\n", s, c); return 0; }
