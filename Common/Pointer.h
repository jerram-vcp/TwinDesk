#pragma once
#include "Wire.h"
// Secondary connection. Authenticate with the same TLS settings, then
// return a fresh challenge over the already-paired video connection.
enum { TDPointerOffer=0x80, TDPointerBind=0xa2, TDPointerAck=0xc1, TDTicketSize=16,
       TDCursorBytes=5, TDHidden=255, TDMaxPointerFlight=2 };
static inline void TDCursorPack(uint8_t *p, uint16_t x, uint16_t y, uint8_t shape) {
    p[0]=shape; p[1]=x>>8; p[2]=x; p[3]=y>>8; p[4]=y;
}
static inline uint16_t TDCoord(const uint8_t *p) {
    return (uint16_t)((p[0]<<8) | p[1]);
}
static inline bool TDPointerPacket(const uint8_t *p) {
    return p[0]<=7 || p[0]==TDHidden;
}
static inline bool TDPointerDue(unsigned flight, bool changed, double since) {
    return flight<TDMaxPointerFlight && (changed || since>=0.75);
}
