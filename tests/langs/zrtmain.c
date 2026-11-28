#include <stdio.h>
long zmul(long, long);
int main(void){ printf("%ld %ld\n", zmul(123456789, -987654321), zmul(1L<<40, 1L<<40)); return 0; }
