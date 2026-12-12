#pragma once
#include "Wire.h"
#include <math.h>

typedef struct { int width,height,fps,start,min,max; } TDProfile;
static inline TDProfile TDProfileAt(int index) {
    // Same 2560x1440 logical desktop in all modes. Only the stream changes.
    if (index==1) return (TDProfile){2560,1440,60,24000000,8000000,36000000};
    if (index==2) return (TDProfile){2560,1440,30,18000000,6000000,25000000};
    return (TDProfile){1920,1080,60,12000000,4000000,18000000};
}

typedef struct {
    double sent[TDWindow], sampleStart, lastAck, smoothMs, sumMs, lastRate;
    unsigned head, samples, calm;
    int bitrate;
} TDPacer;

static inline void TDMarkSent(TDPacer *p, unsigned inflight, double now) {
    p->sent[(p->head+inflight-1)%TDWindow]=now;
}
// Frame round-trip includes transport and receiver submission. It does
// not measure the iMac's scanout, or time spent in capture and encoding.
static inline bool TDMarkAck(TDPacer *p, TDProfile mode, double now) {
    double ms=1000.0*(now-p->sent[p->head]);
    p->head=(p->head+1)%TDWindow;
    p->smoothMs = (!p->lastAck || now-p->lastAck>0.45) ? ms : p->smoothMs*0.8+ms*0.2;
    p->lastAck=now;
    p->sumMs+=ms;
    p->samples++;
    double elapsed=now-p->sampleStart;
    if (elapsed<0.75) return false;
    p->lastRate=p->samples/elapsed;
    double mean=p->sumMs/p->samples;
    // Back off quickly under sustained Wi-Fi pressure. Do not change
    // target rates from desktop heartbeats or a single large keyframe.
    if (p->samples>=4) {
        double period=1000.0/mode.fps;
        if (mean>period*1.7) {
            p->bitrate=(int)(p->bitrate*0.75);
            p->calm=0;
        } else if (mean<period*1.10 && p->samples>=10) {
            if (++p->calm>=3) { p->bitrate+=1000000; p->calm=0; }
        } else p->calm=0;
    } else p->calm=0;
    if (p->bitrate<mode.min) p->bitrate=mode.min;
    if (p->bitrate>mode.max) p->bitrate=mode.max;
    p->samples=0; p->sumMs=0; p->sampleStart=now;
    return true;
}
