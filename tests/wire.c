#include "../Common/Wire.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    uint8_t header[5];
    for (unsigned n=1; n<=TDMaxBytes; ++n) {
        TDHeader(header,n,n&1);
        assert(header[0]==(n&1) && TDLength(header)==n);
    }
    TDHeader(header,TDMaxBytes+1,0);
    assert(!TDLength(header));
    TDHeader(header,0xffffffff,0);
    assert(!TDLength(header));
    TDHeader(header,1,0);
    header[0]=3;
    assert(!TDLength(header));

    TDFlow left = {0,true}, right = {0,true};
    assert(!TDAcknowledge(&left,TDAck));
    assert(!TDAdmit(&left,false));
    assert(TDAdmit(&left,true));
    for (int i=1;i<TDWindow;i++) assert(TDAdmit(&left,false));
    for (int i=0;i<1000;i++) {
        assert(!TDAdmit(&left,i%30==0));
        assert(TDAdmit(&right,i%30==0));
        assert(TDAcknowledge(&right,TDAck));
    }
    assert(left.needsIDR && !right.needsIDR);
    assert(!TDAcknowledge(&left,0));
    assert(TDAcknowledge(&left,TDAck));
    assert(!TDAdmit(&left,false));
    assert(TDAdmit(&left,true));
    assert(!left.needsIDR);
    puts("Frame sizes, independent windows and keyframe recovery passed");
}
