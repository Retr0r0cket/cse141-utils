#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
static uint32_t K[128],V[128];int main(void){uint32_t s=0;for(int i=0;i<700;i++){uint32_t k=(rn()&127)|1;uint32_t h=(k*2654435761u)>>25;while(K[h]&&K[h]!=k)h=(h+1)&127;K[h]=k;V[h]+=i;s+=V[h];}out=s;return 0;}
