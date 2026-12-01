#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static int16_t x[256],c[24];int main(void){for(int i=0;i<256;i++)x[i]=rn();for(int i=0;i<24;i++)c[i]=rn();int32_t s=0;for(int i=24;i<256;i++){int32_t y=0;for(int k=0;k<24;k++)y+=x[i-k]*c[k];s^=y;}out=s;return 0;}
