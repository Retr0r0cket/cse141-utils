#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static uint32_t a[700];int main(void){for(int k=0;k<8;k++){uint32_t*p=a;for(int i=0;i<700;i++)*p++=k;}out=a[5];return 0;}
