#include <stdint.h>
#include <stddef.h>
static uint32_t sd=2463534242u; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
#define NI __attribute__((noinline))
static uint32_t h[129];static int n;NI static void push(uint32_t v){int i=++n;while(i>1&&h[i/2]>v){h[i]=h[i/2];i/=2;}h[i]=v;}NI static uint32_t pop(void){uint32_t r=h[1],v=h[n--];int i=1;while(2*i<=n){int c=2*i;if(c<n&&h[c+1]<h[c])c++;if(h[c]>=v)break;h[i]=h[c];i=c;}h[i]=v;return r;}int main(void){uint32_t s=0;for(int i=0;i<100;i++)push(rn()>>8);for(int i=0;i<150;i++){s^=pop();push(rn()>>8);}out=s;return 0;}
