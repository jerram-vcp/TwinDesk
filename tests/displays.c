#include "../Host/DisplayState.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    assert(TDRouteSide(0,TDLeft)==0 && TDRouteSide(TDLeft,0)==0);
    for (int i=TDLeft;i<=TDRight;i++) {
        assert(TDRouteSide(TDLeft,i)==TDLeft);
        assert(TDRouteSide(TDRight,i)==TDRight);
        assert(TDRouteSide(TDBoth,i)==i);
    }
    assert(TDSelected(0)==TDRight);
    assert(TDSelected(1)==TDLeft);
    assert(TDSelected(2)==TDBoth);
    for (int selection=TDLeft;selection<=TDBoth;selection++) {
        assert(!TDAllReady(selection,0));
        assert(TDAllReady(selection,TDRight)==(selection==TDRight));
        assert(TDAllReady(selection,TDLeft)==(selection==TDLeft));
        assert(TDAllReady(selection,TDBoth));
    }
    for (int mask=0;mask<512;mask++) {
        TDObservation x = {
            .online=mask&1, .activeList=mask&2, .desktop=mask&4, .positiveBounds=mask&8,
            .asleep=mask&16, .overlaps=mask&32, .mirrorsAnother=mask&64,
            .mirroredByAnother=mask&128, .unitConflict=mask&256
        };
        assert((TDClassify(x)==TDExtended)==(mask==15));
    }
    TDRegistration s={0};
    for (int i=0;i<19;i++) {
        assert(!TDNeedsNewID(&s,TDPending,false));
        assert(TDNext(&s,TDPending)==TDWait);
    }
    assert(TDNeedsNewID(&s,TDPending,false));
    for (int i=0;i<60;i++) assert(!TDNeedsNewID(&s,TDInactive,true));
    s=(TDRegistration){0};
    assert(TDNext(&s,TDPending)==TDWait);
    assert(TDNext(&s,TDExtended)==TDWait);
    assert(TDNext(&s,TDExtended)==TDPlace);
    assert(TDNext(&s,TDExtended)==TDWait);
    assert(TDNext(&s,TDExtended)==TDProceed);
    assert(TDNext(&s,TDMirrorTarget)==TDWait);
    assert(TDNext(&s,TDMirrorTarget)==TDWait);
    assert(TDNext(&s,TDMirrorTarget)==TDDetach);
    assert(TDNext(&s,TDExtended)==TDPlace);
    assert(TDNext(&s,TDExtended)==TDWait);
    assert(TDNext(&s,TDExtended)==TDProceed);
    for (TDStatus mode=TDMirrorTarget;mode<=TDMirrorSource;mode++) {
        s=(TDRegistration){0};
        int detaches=0;
        for (int i=1;i<121;i++) {
            assert(!TDNeedsNewID(&s,mode,false));
            TDAction a=TDNext(&s,mode);
            assert(a==TDWait || a==TDDetach);
            detaches+=a==TDDetach;
        }
        assert(detaches==3);
        assert(TDNext(&s,TDExtended)==TDWait);
        assert(TDNext(&s,TDExtended)==TDProceed);
    }
    puts("Side selection, readiness, 512 display states, retry and manual unmirror recovery passed");
}
