/* Restricted-mode extension rules (tests/restricted/run_ext.sh). */
#include <setjmp.h>
#include <stdarg.h>
int counter;                 /* mutable global */
const int table[4] = {1, 2, 3, 4};
static jmp_buf jb;
volatile int flag;
static int helper(int x) { return x + table[x & 3]; }
#pragma limitc restricted
int fact(int n) { return n <= 1 ? 1 : n * fact(n - 1); }      /* no-recursion */
int even(int n);
int odd(int n) { return n == 0 ? 0 : even(n - 1); }           /* no-recursion (mutual) */
int even(int n) { return n == 0 ? 1 : odd(n - 1); }           /* no-recursion (mutual) */
int apply(int (*f)(int), int x) { return f(x); }               /* no-function-pointers */
int use_apply(int x) { return apply(helper, x); }              /* no-function-pointers */
int bump(void) { counter += 1; return counter; }               /* no-global-writes */
int *leak(void) { return &counter; }                           /* no-global-writes */
int jumpy(void) { if (setjmp(jb)) return 1; return flag; }     /* no-volatile-setjmp x2 */
int sum(int n, ...) {                                          /* no-varargs */
  va_list ap; va_start(ap, n); int s = 0;
  for (int i = 0; i < n; i++) s += va_arg(ap, int);
  va_end(ap); return s;
}
int clean(const int *a, int n) {                               /* no violations */
  int s = 0;
  for (int i = 0; i < n; i++) s += a[i] + table[i & 3] + helper(i);
  return s;
}
#pragma limitc unrestricted
int unrestricted_rec(int n) { return n ? unrestricted_rec(n - 1) : counter++; }
int main(void) { return clean(table, 4) == 0; }
