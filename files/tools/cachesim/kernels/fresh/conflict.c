#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static uint32_t a[8][16*16];int main(void){uint32_t s=0;for(int k=0;k<120;k++)for(int i=0;i<8;i++){s+=a[i][0];a[i][1]=s;}out=s;return 0;}
