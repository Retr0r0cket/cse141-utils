#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
struct n{uint16_t l,r;uint32_t k;};static struct n N[100];static int cnt=1;int main(void){N[0].k=rn();for(int i=0;i<90;i++){uint32_t k=rn();int p=0;for(;;){uint16_t*q=k<N[p].k?&N[p].l:&N[p].r;if(!*q){N[cnt].k=k;*q=cnt++;break;}p=*q;}}uint32_t s=0;sd=2463534242u;for(int i=0;i<500;i++){uint32_t k=rn();int p=0;do{s+=N[p].k>>4;p=k<N[p].k?N[p].l:N[p].r;}while(p);}out=s;return 0;}
