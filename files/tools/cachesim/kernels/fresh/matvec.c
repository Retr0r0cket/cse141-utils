#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static int32_t A[24][24],x[24],y[24];int main(void){for(int i=0;i<24;i++)for(int j=0;j<24;j++)A[i][j]=rn()&255;for(int i=0;i<24;i++)x[i]=i;for(int k=0;k<5;k++){for(int i=0;i<24;i++){int32_t s=0;for(int j=0;j<24;j++)s+=A[i][j]*x[j];y[i]=s;}for(int i=0;i<24;i++)x[i]=y[i]&255;}out=x[2];return 0;}
