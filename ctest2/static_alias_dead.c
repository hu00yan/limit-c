// Static functions reached only through an alias, a data table, a
// constructor, `used`, or a chain of other static functions must still be
// emitted; unreferenced ones may be dropped.
#include <stdio.h>
static int target(int x) { return x * 3; }
int via_alias(int) __attribute__((alias("target")));
static int tab_a(int x) { return x + 1; }
static int tab_b(int x) { return x + 2; }
static int (*const table[])(int) = {tab_a, tab_b};
static int ctor_ran;
static void __attribute__((constructor)) init(void) { ctor_ran = 7; }
static int __attribute__((used)) kept(void) { return 1; }
static int leaf(int x) { return x - 1; }
static int mid(int x) { return leaf(x) * 2; }
static inline int unused_inline(int x) { return x; }
static int unused_plain(int x) { return x + 100; }
static void *label_holder(int i) {
  static void *labels[] = {&&one, &&two};
  goto *labels[i];
one:
  return (void *)1;
two:
  return (void *)2;
}
int main(void) {
  int r = via_alias(2) + table[0](1) + table[1](1) + ctor_ran + mid(5) + (int)(long)label_holder(1);
  printf("%d\n", r);
  return r;
}
