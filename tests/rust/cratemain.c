#include <stdio.h>
#include <string.h>
#include <stdint.h>
uint32_t demo_crc(const unsigned char *, unsigned long);
unsigned long demo_join(const long *, unsigned long, char *, unsigned long);
uint64_t demo_weighted(uint32_t, uint32_t);
uint32_t c_weight(uint32_t x) { return (x >> 7) & 1023; }
int main(void) {
  const char *s = "limitc optimises C, C++ and Rust together";
  long xs[] = {0, -1, 42, 9223372036854775807L, -9223372036854775807L - 1};
  char buf[256];
  demo_join(xs, 5, buf, sizeof buf);
  printf("crc=%08x join=%s weighted=%llu\n", demo_crc((const unsigned char *)s, strlen(s)), buf,
         (unsigned long long)demo_weighted(7, 5000000));
  return 0;
}
