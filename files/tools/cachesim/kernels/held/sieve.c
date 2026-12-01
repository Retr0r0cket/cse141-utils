#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
static uint8_t F[1200];int main(void){int c=0;for(int i=2;i<1200;i++){if(!F[i]){c++;for(int j=i+i;j<1200;j+=i)F[j]=1;}}out=c;return 0;}
