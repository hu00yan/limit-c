#include <stdio.h>
unsigned f1(unsigned,unsigned),f2(unsigned),f3(unsigned,unsigned),f4(unsigned),f5(unsigned,unsigned),f6(unsigned,unsigned);
int main(){unsigned long s=0; for(unsigned i=0;i<3000;i++){unsigned x=i*2654435761u,y=i*40503u+7; s=s*31+f1(x,y)+f2(x)*7+f3(x,y)*13+f4(x)+f5(x,y)*3+f6(x,y);} printf("%lu\n",s);}
