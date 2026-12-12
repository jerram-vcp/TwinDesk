#include "../Host/Pacing.h"
#include "../Common/Pointer.h"
#include <stdio.h>
#include <assert.h>

// Exercise the same credit accounting over repeated stalls and reconnects.
// If both outstanding frames are stalled the newest input replaces the old
// one BEFORE compression, without dropping an H.264 reference picture.
static void stalledLink(void) {
    TDFlow f={0,true};
    int credits=TDWindow;
    int next=0, last=0;
    for (int t=1;t<=10000;t++) {
        next=t;
        if (t%137==0) { // disconnect
            credits+=f.inFlight;
            f=(TDFlow){0,true};
        }
        if (t%7==0 && f.inFlight) {
            assert(TDAcknowledge(&f,TDAck)); credits++;
        }
        if (credits) {
            assert(TDAdmit(&f,f.needsIDR));
            last=next;
            --credits;
        }
        assert(credits>=0 && credits+f.inFlight==TDWindow);
        assert(t-last<7);
        if (t%7==0) assert(last==t);
    }
}

static void feed(TDPacer *p, TDProfile mode, double now, double delay) {
    int before=p->bitrate;
    TDMarkSent(p,1,now-delay);
    if (!TDMarkAck(p,mode,now)) assert(p->bitrate==before);
    assert(p->bitrate>=mode.min && p->bitrate<=mode.max);
}
int main(void) {
    assert(TDWindow==2);
    stalledLink();
    uint8_t msg[TDCursorBytes];
    for (unsigned i=0;i<=65535;i++) {
        TDCursorPack(msg,i,65535-i,i%8);
        assert(TDPointerPacket(msg) && TDCoord(msg+1)==i && TDCoord(msg+3)==65535-i);
    }
    msg[0]=TDHidden; assert(TDPointerPacket(msg));
    msg[0]=8; assert(!TDPointerPacket(msg));
    assert(TDPointerDue(1,true,0.01));
    assert(!TDPointerDue(2,true,0.01));
    assert(!TDPointerDue(0,false,0.03));
    assert(TDPointerDue(0,false,0.80));
    for (int mode=0;mode<3;mode++) {
        TDProfile profile=TDProfileAt(mode);
        TDPacer left={.bitrate=profile.start}, right=left;
        // Both frames outstanding. Verify FIFO timing under different delays.
        TDMarkSent(&left,1,0.01); TDMarkSent(&left,2,0.02);
        TDMarkAck(&left,profile,0.03); TDMarkAck(&left,profile,0.04);
        assert(fabs(left.smoothMs-20)<0.01);
        double now=0.05;
        for (int k=0;k<250;k++) {
            now+=0.08; feed(&left,profile,now,0.080);
            feed(&right,profile,now,0.006);
        }
        assert(left.bitrate==profile.min && right.bitrate>=profile.start);
        for (int k=0;k<6000;k++) {
            now+=1.0/profile.fps; feed(&left,profile,now,0.009);
        }
        assert(left.bitrate==profile.max);
        for (int k=0;k<20;k++) {
            now+=1.2; feed(&left,profile,now,0.16);
        }
        assert(left.bitrate==profile.max);
    }
    puts("PASS: stalled links, reconnects, cursor coordinates, packet limits, ACKs, adaptive bitrates and recovery");
}
