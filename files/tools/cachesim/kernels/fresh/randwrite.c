#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static uint32_t a[512];int main(void){for(int i=0;i<2500;i++)a[rn()&511]+=i;out=a[3];return 0;}
