/* A macro argument is expanded once however often it is used (C11 6.10.3.1):
   GLib's G_LIKELY pastes __COUNTER__ into a declaration and a use. */
#include <stdio.h>
#define PASTE2(a, b) a##b
#define PASTE(a, b) PASTE2(a, b)
#define IMPL(uniq, e) ({ int PASTE(v_, uniq) = 0; if (e) PASTE(v_, uniq) = 1; PASTE(v_, uniq); })
#define LIKELY(e) IMPL(__COUNTER__, e)
#define TWICE(x) x + x
int main(void) {
  int a = 3;
  printf("%d %d %d\n", LIKELY(a > 2), LIKELY(a > 5), TWICE(__COUNTER__));
  return 0;
}
