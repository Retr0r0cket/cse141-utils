#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
static uint8_t I[256];static int R[16];int main(void){for(int i=0;i<256;i++)I[i]=rn();int s=0;for(int k=0;k<14;k++)for(int i=0;i<256;i++){int b=I[i],r=b&15;switch(b>>4){case 0:R[r]+=i;break;case 1:R[r]-=k;break;case 2:R[r]^=s;break;case 3:R[r]<<=1;break;case 4:R[r]>>=1;break;case 5:s+=R[r];break;case 6:s^=R[r];break;case 7:R[r]=s;break;case 8:if(s&1)R[r]++;break;case 9:R[r]=R[(r+1)&15];break;case 10:R[r]*=3;break;case 11:s-=R[r];break;case 12:R[r]&=0xffff;break;case 13:R[r]|=1;break;case 14:s=R[r]+k;break;default:R[r]=-R[r];}}out=s;return 0;}
