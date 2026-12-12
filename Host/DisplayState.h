#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "Wire.h"

// The receiver protocol uses 1 and 2. They double as bits for selected screens.
enum { TDBoth = TDLeft | TDRight };
static inline int TDSelected(int index) {
    return index==0 ? TDRight : index==1 ? TDLeft : TDBoth;
}
// A single screen goes to whichever iMac pairs. Both mode honours the requested side.
static inline int TDRouteSide(int selected,int requested) {
    if (requested!=TDLeft && requested!=TDRight) return 0;
    if (selected==TDLeft || selected==TDRight) return selected;
    return selected==TDBoth ? requested : 0;
}
static inline bool TDAllReady(int selected, int ready) {
    return selected && (ready & selected) == selected;
}

typedef enum {
    TDPending, TDMirrorTarget, TDMirrorSource, TDAsleep, TDInactive,
    TDOverlap, TDConflict, TDExtended
} TDStatus;
typedef struct {
    bool online, activeList, asleep, desktop, positiveBounds, overlaps;
    bool mirrorsAnother, mirroredByAnother, unitConflict;
} TDObservation;

// Use the actual source/destination relationships and independent desktop
// geometry. Neither a single boolean mirror flag nor "online" establishes
// whether a display is drawing its own desktop.
static inline TDStatus TDClassify(TDObservation x) {
    if (!x.online) return TDPending;
    if (x.mirrorsAnother) return TDMirrorTarget;
    if (x.mirroredByAnother) return TDMirrorSource;
    if (x.unitConflict) return TDConflict;
    if (x.asleep) return TDAsleep;
    if (!x.activeList || !x.desktop || !x.positiveBounds) return TDInactive;
    if (x.overlaps) return TDOverlap;
    return TDExtended;
}

typedef struct { unsigned polls, stable, unavailable; bool positioned; } TDRegistration;
static inline bool TDNeedsNewID(TDRegistration *s, TDStatus current, bool replaced) {
    if (current==TDPending || current==TDInactive || current==TDConflict) s->unavailable++;
    else s->unavailable=0;
    return !replaced && s->unavailable>=20;
}
typedef enum { TDWait, TDPlace, TDDetach, TDProceed } TDAction;
static inline TDAction TDNext(TDRegistration *s, TDStatus current) {
    unsigned tick = ++s->polls;
    if (current!=TDExtended) s->stable = 0;
    // Bounded nudges leave the display available for manual changes
    // afterwards. Only detach mirror relationships involving our screens.
    if (current==TDExtended && !s->positioned && tick>=3 && tick<17) {
        s->positioned=true;
        s->stable=0;
        return TDPlace;
    }
    if (tick==3 || ((tick==8 || tick==16) && current!=TDExtended)) {
        if (current==TDMirrorTarget || current==TDMirrorSource) { s->positioned=false; return TDDetach; }
        if (current==TDInactive || current==TDOverlap || current==TDExtended) {
            s->stable=0;
            return TDPlace;
        }
    }
    if (current==TDExtended && tick>=4 && ++s->stable>=2) return TDProceed;
    return TDWait;
}
