int f(int x) { switch (x) { case 0 ... 100: return 1; case 50: return 2; } return 0; }
int main(void) { return f(50); }
