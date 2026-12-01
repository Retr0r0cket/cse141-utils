#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
__attribute__((noinline)) static int f1(int x){return x*3+1;}__attribute__((noinline)) static int f2(int x){return f1(x)^(x>>2);}__attribute__((noinline)) static int f3(int x){return f2(x+1)+f1(x);}__attribute__((noinline)) static int ack(int n){return n<2?n:ack(n-1)+ack(n-2);}int main(void){int s=0;for(int i=0;i<300;i++)s+=f3(i);out=s+ack(11);return 0;}
