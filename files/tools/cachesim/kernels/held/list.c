#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
struct n{struct n*x;uint32_t v;};static struct n N[96];int main(void){for(int i=0;i<96;i++){N[i].v=rn();N[i].x=&N[(i*37+1)%96];}uint32_t s=0;struct n*p=N;for(int i=0;i<3000;i++){s+=p->v;p=p->x;}out=s;return 0;}
