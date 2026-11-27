int f(int x) { switch (x) { case 0 ... 63: return 1; case 64 ... 200: return 2; case 500 ... 400: return 3; case 450: return 4; } return 0; }
int main(void) { return f(63) + f(64) * 10 + f(450) * 100 - 421; }
