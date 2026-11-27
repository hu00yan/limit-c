// GNU case ranges of every size and signedness, checked against gcc.
#include <stdio.h>
#include <stdint.h>

static int s32(int x) {
  switch (x) {
  case -5:
    return 1;
  case 0 ... 10:
    return 2;
  case 11 ... 74: // 64 values: compare
    return 3;
  case 75 ... 137: // 63 values: table
    return 4;
  case 1000 ... 100000:
    return 5;
  case -2147483647 - 1 ... -1000:
    return 6;
  case 2147483000 ... 2147483647:
    return 7;
  case 500 ... 400: // empty range, ignored
    return 8;
  default:
    return 0;
  }
}

static int u32(unsigned x) {
  switch (x) {
  case 0x7fffff00u ... 0x80000100u: // crosses the signed boundary
    return 1;
  case 0xffffff00u ... 0xffffffffu:
    return 2;
  case 3:
    return 3;
  case 0x10 ... 0x4f:
    return 4;
  }
  return 0;
}

static int u64(uint64_t x) {
  switch (x) {
  case 0x7fffffffffffff00ull ... 0x8000000000000100ull:
    return 1;
  case 0xffffffffffffff00ull ... 0xffffffffffffffffull:
    return 2;
  case 1 ... 70:
    return 3;
  }
  return 0;
}

static int s64(long long x) {
  switch (x) {
  case -0x7fffffffffffffffll - 1 ... -0x7fffffffffffff00ll:
    return 1;
  case -100 ... 100:
    return 2;
  case 0x7fffffffffffff00ll ... 0x7fffffffffffffffll:
    return 3;
  }
  return 0;
}

static int sch(signed char c) {
  switch (c) { // promoted to int
  case -128 ... -65:
    return 1;
  case 'a' ... 'z':
    return 2;
  }
  return 0;
}

static int uch(unsigned char c) {
  switch (c) {
  case 128 ... 255:
    return 1;
  case 0 ... 127:
    return 2;
  }
  return 0;
}

int main(void) {
  unsigned long h = 0;
  int iv[] = {-5, -4, 0, 10, 11, 74, 75, 137, 138, 999, 1000, 100000, 100001,
              -2147483647 - 1, -1000, -999, 2147483000, 2147483647, 450, 2147482999};
  for (unsigned i = 0; i < sizeof iv / sizeof *iv; i++) h = h * 31 + s32(iv[i]);
  for (int x = -300; x <= 300; x++) h = h * 31 + s32(x);
  unsigned uv[] = {0x7ffffeffu, 0x7fffff00u, 0x80000000u, 0x80000100u, 0x80000101u,
                   0xfffffeffu, 0xffffff00u, 0xffffffffu, 3, 0xf, 0x10, 0x4f, 0x50};
  for (unsigned i = 0; i < sizeof uv / sizeof *uv; i++) h = h * 31 + u32(uv[i]);
  uint64_t qv[] = {0x7ffffffffffffeffull, 0x7fffffffffffff00ull, 0x8000000000000000ull,
                   0x8000000000000100ull, 0x8000000000000101ull, 0xffffffffffffffffull,
                   0xfffffffffffffeffull, 0, 1, 70, 71};
  for (unsigned i = 0; i < sizeof qv / sizeof *qv; i++) h = h * 31 + u64(qv[i]);
  long long lv[] = {-0x7fffffffffffffffll - 1, -0x7fffffffffffff00ll, -0x7ffffffffffffeffll,
                    -101, -100, 0, 100, 101, 0x7fffffffffffffffll, 0x7ffffffffffffeffll};
  for (unsigned i = 0; i < sizeof lv / sizeof *lv; i++) h = h * 31 + s64(lv[i]);
  for (int c = -128; c < 128; c++) h = h * 31 + sch((signed char)c);
  for (int c = 0; c < 256; c++) h = h * 31 + uch((unsigned char)c);
  printf("%lu\n", h);
  return (int)(h & 63);
}
