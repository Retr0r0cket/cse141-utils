#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static uint32_t q[64];int main(void){int h=0,t=0;uint32_t s=0;for(int i=0;i<3000;i++){if((rn()&3)&&t-h<64)q[t++&63]=i;else if(h<t)s+=q[h++&63];}out=s;return 0;}
