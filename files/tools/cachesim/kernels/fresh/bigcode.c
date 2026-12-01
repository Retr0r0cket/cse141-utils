#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
#define F(n) NI static uint32_t f##n(uint32_t x){x^=x<<(n%7+1);x+=n*77;x^=x>>(n%5+3);if(x&n)x+=3;else x^=0x55;return x*(n+3);}
F(1)F(2)F(3)F(4)F(5)F(6)F(7)F(8)F(9)F(10)F(11)F(12)F(13)F(14)F(15)F(16)F(17)F(18)
int main(void){uint32_t s=1;for(int k=0;k<90;k++){s=f1(s);s=f2(s);s=f3(s);s=f4(s);s=f5(s);s=f6(s);s=f7(s);s=f8(s);s=f9(s);s=f10(s);s=f11(s);s=f12(s);s=f13(s);s=f14(s);s=f15(s);s=f16(s);s=f17(s);s=f18(s);}out=s;return 0;}
