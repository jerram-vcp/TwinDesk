// TwinDesk v1. One authenticated TCP stream per iMac. The client sends
// side (1 or 2), then the server echoes it, or sends 0 for a busy screen.
// For each received frame the client returns one acknowledgement byte.
#pragma once
#include <stdint.h>
#include <stdbool.h>
enum { TDLeft = 1, TDRight = 2, TDAck = 0xa1, TDEndDisplay = 0xe0, TDMaxBytes = 8*1024*1024,
       TDHeaderSize = 5, TDWindow = 2 };
#define TD_PORT "49821"

static inline void TDHeader(uint8_t *p, uint32_t n, bool key) {
    p[0] = key; p[1] = n>>24; p[2] = n>>16; p[3] = n>>8; p[4] = n;
}
static inline uint32_t TDLength(const uint8_t *p) {
    uint32_t n = (uint32_t)p[1]<<24 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<8 | p[4];
    return p[0] <= 1 && n <= TDMaxBytes ? n : 0;
}
typedef struct { unsigned inFlight; bool needsIDR; } TDFlow;
static inline bool TDAdmit(TDFlow *f, bool key) {
    if (f->inFlight >= TDWindow) { f->needsIDR = true; return false; }
    if (f->needsIDR && !key) return false;
    f->needsIDR = false;
    f->inFlight++;
    return true;
}
static inline bool TDAcknowledge(TDFlow *f, uint8_t byte) {
    if (!f->inFlight || byte != TDAck) return false;
    f->inFlight--;
    return true;
}
