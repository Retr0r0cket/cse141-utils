#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
static int A[160];static void q(int l,int r){if(l>=r)return;int p=A[(l+r)>>1],i=l,j=r;while(i<=j){while(A[i]<p)i++;while(A[j]>p)j--;if(i<=j){int t=A[i];A[i]=A[j];A[j]=t;i++;j--;}}q(l,j);q(i,r);}int main(void){for(int i=0;i<160;i++)A[i]=rn()&0xffff;q(0,159);out=A[80];return 0;}
