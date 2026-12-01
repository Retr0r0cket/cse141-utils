#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
static uint16_t D[49][49];static uint8_t a[48],b[48];int main(void){for(int i=0;i<48;i++){a[i]=rn()&3;b[i]=rn()&3;}for(int i=1;i<49;i++)for(int j=1;j<49;j++)D[i][j]=a[i-1]==b[j-1]?D[i-1][j-1]+1:(D[i-1][j]>D[i][j-1]?D[i-1][j]:D[i][j-1]);out=D[48][48];return 0;}
