#include "../Receiver/AnnexB.h"
#include <stdio.h>
#include <assert.h>
#include <stdlib.h>
int main() {
  const uint8_t key[] = {0,0,0,1,0x67,9,8,0,0,0,1,0x68,1,0,0,0,1,6,1,2,0,0,0,1,0x65,5,6,7};
  const uint8_t avcc[] = {0,0,0,3,6,1,2,0,0,0,4,0x65,5,6,7};
  uint8_t out[512];
  ParsedFrame parsed;
  assert(convertFrame(key,sizeof key,true,out,&parsed));
  assert(parsed.bytesWritten==sizeof avcc && !memcmp(avcc,out,sizeof avcc));
  assert(parsed.parameterLengths[0]==3 && parsed.parameterLengths[1]==2);
  assert(!convertFrame(key,sizeof key,false,out,&parsed));
  assert(!convertFrame(key,sizeof key-6,true,out,&parsed));
  assert(!convertFrame(key+13,sizeof key-13,true,out,&parsed));
  const uint8_t p[] = {0,0,0,1,1,1,0,0,3,1,3,0,0,0,1,1,4};
  assert(convertFrame(p,sizeof p,false,out,&parsed));
  assert(parsed.bytesWritten==sizeof p && out[3]==7 && out[14]==2);
  assert(!convertFrame(p,sizeof p,true,out,&parsed));
  for (int i=0; i<100000; i++) {
    size_t n=rand()%sizeof out;
    uint8_t *data=malloc(n);
    for (size_t j=0;j<n;j++) data[j]=(j<4 ? (j==3) : rand()%9);
    if (convertFrame(data,n,i%2,out,&parsed)) assert(parsed.bytesWritten<=n);
    free(data);
  }
  puts("Passed AVC conversion + 100000 random payloads");
}
