unsigned f1(unsigned x,unsigned y){return (x+y)-((x|y)<<1)+ (x^y);}
unsigned f2(unsigned x){return (x*3)-(x<<1);}
unsigned f3(unsigned x,unsigned y){return ((x&y)<<1)+(x^y)-y;}
unsigned f4(unsigned x){return ((x>>3)<<3) + (x&7);}
unsigned f5(unsigned x,unsigned y){return (x|y)+(x&y)-x;}
unsigned f6(unsigned x,unsigned y){return ((x^y)&~(x&y)) ^ (x|y);}
