int f(unsigned x) { switch (x) { case 0x7fffff00u ... 0x80000100u: return 1; case 0x80000000u: return 2; } return 0; }
int main(void) { return f(0x80000000u); }
