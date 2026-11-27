#include <stdio.h>
struct Acct { double bal; char name[24]; long id; double rate; int flags; long created; };
static struct Acct accts[100000] = { [0] = { 1.5, "first", 7, 0.01, 3, 1234 } };
static void init(void) {
  for (int i = 0; i < 100000; i++) {
    accts[i].bal = i * 0.5;
    accts[i].rate = 0.001 * (i % 7);
    accts[i].id = i;
    accts[i].flags = i & 3;
    accts[i].created = 1000 + i;
  }
}
static double step(int rounds) {
  double s = 0;
  for (int r = 0; r < rounds; r++)
    for (int i = 0; i < 100000; i++) {
      accts[i].bal += accts[i].bal * accts[i].rate;
      s += accts[i].bal;
    }
  return s;
}
int main(void) {
  printf("%s %ld %d %ld\n", accts[0].name, accts[0].id, accts[0].flags, accts[0].created);
  init();
  double s = step(200);
  long c = 0;
  for (int i = 0; i < 100000; i++) c += accts[i].id + accts[i].flags + accts[i].created;
  printf("%.6e %ld\n", s, c);
  return 0;
}
