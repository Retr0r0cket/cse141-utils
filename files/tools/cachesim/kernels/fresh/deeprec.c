#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
NI static int r(int n,int a,int b,int c){if(!n)return a+b+c;int t=r(n-1,b,c,a);return t^r(n>4?0:n-1,a,t,b);}int main(void){int s=0;for(int i=0;i<40;i++)s+=r(30,i,2,3);out=s;return 0;}
