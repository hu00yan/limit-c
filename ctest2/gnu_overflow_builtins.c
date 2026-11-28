/* __builtin_{add,sub,mul}_overflow and the typed s/u forms, same and mixed types. */
#include <stdio.h>
#include <limits.h>
int main(void) {
  int r; long lr; unsigned ur; unsigned long ulr; short sr; long long llr;
  printf("%d", __builtin_sadd_overflow(INT_MAX, 1, &r)); printf(" %d", r);
  printf(" %d", __builtin_saddll_overflow(5, 6, &llr)); printf(" %lld", llr);
  printf(" %d", __builtin_smulll_overflow(LLONG_MAX, 2, &llr)); printf(" %lld", llr);
  printf(" %d", __builtin_usub_overflow(1u, 2u, &ur)); printf(" %u", ur);
  printf(" %d", __builtin_umull_overflow(ULONG_MAX, 3, &ulr)); printf(" %lu", ulr);
  printf(" %d", __builtin_add_overflow(30000, 30000, &sr)); printf(" %d", sr);
  printf(" %d", __builtin_mul_overflow(-3, 4u, &lr)); printf(" %ld", lr);
  printf(" %d", __builtin_sub_overflow(0u, 1, &ur)); printf(" %u", ur);
  printf(" %d", __builtin_mul_overflow(ULONG_MAX, ULONG_MAX, &ulr)); printf(" %lu", ulr);
  printf(" %d", __builtin_mul_overflow(4294967296ul, 4294967295ul, &ulr)); printf(" %lu", ulr);
  printf(" %d", __builtin_mul_overflow(-1L, ULONG_MAX, &lr)); printf(" %ld", lr);
  printf(" %d", __builtin_add_overflow(-1, 1u, &ulr)); printf(" %lu", ulr);
  printf(" %d", __builtin_mul_overflow(LONG_MIN, -1L, &lr)); printf(" %ld", lr);
#if __has_builtin(__builtin_add_overflow)
  printf(" has");
#endif
  printf("\n");
  return 0;
}
