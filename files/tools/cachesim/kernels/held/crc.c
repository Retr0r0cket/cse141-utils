#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
static uint32_t T[256];static uint8_t D[512];int main(void){for(uint32_t i=0;i<256;i++){uint32_t c=i;for(int k=0;k<8;k++)c=(c&1)?0xEDB88320u^(c>>1):c>>1;T[i]=c;}for(int i=0;i<512;i++)D[i]=rn();uint32_t c=~0u;for(int k=0;k<3;k++)for(int i=0;i<512;i++)c=T[(c^D[i])&255]^(c>>8);out=c;return 0;}
