#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
NI static uint32_t a(uint32_t x){return x+1;}NI static uint32_t b(uint32_t x){return x*3;}NI static uint32_t c(uint32_t x){return x^0x1234;}NI static uint32_t d(uint32_t x){return x>>1;}static uint32_t(*const T[4])(uint32_t)={a,b,c,d};int main(void){uint32_t s=7;for(int i=0;i<1500;i++)s=T[(s^i)&3](s);out=s;return 0;}
