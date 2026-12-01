#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static uint8_t s1[300],s2[300];int main(void){uint32_t t=0;for(int i=0;i<300;i++)s1[i]=rn();for(int k=0;k<6;k++){for(int i=0;i<300;i++)s2[299-i]=s1[i];for(int i=0;i<300;i++)if(s1[i]==s2[i])t++;}out=t;return 0;}
