int f(int x) { switch (x) { case 1: return 1; case 2: return 2; case 1: return 3; } return 0; }
int main(void) { return f(1); }
