int f(unsigned char c) { switch (c) { case 255: return 1; case 0xff: return 2; } return 0; }
int main(void) { return f(255); }
