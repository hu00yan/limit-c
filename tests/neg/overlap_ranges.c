int f(int x) { switch (x) { case 0 ... 63: return 1; case 63 ... 200: return 2; } return 0; }
int main(void) { return f(63); }
