#include <stdint.h>
static uint32_t sd=12345; static uint32_t rn(void){sd^=sd<<13;sd^=sd>>17;sd^=sd<<5;return sd;}
volatile uint32_t out;
static int A[16][16],B[16][16];int main(void){for(int k=0;k<6;k++)for(int i=0;i<16;i++)for(int j=0;j<16;j++){B[j][i]=A[i][j]+k;A[i][j]=B[j][i]^i;}out=B[3][5];return 0;}
