#import "VirtualDisplays.h"
#import <dispatch/dispatch.h>
#import <AppKit/AppKit.h>
#include <stdatomic.h>
#include <time.h>

// These local declarations describe only the private CoreGraphics selectors
// we call. Resolve the classes at runtime so missing APIs produce a useful
// startup error. For personal use, not suitable for App Store distribution.
@interface TDDescriptor : NSObject
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) NSString *name;
@property(nonatomic) unsigned int vendorID, productID, serialNum, serialNumber;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) CGPoint whitePoint, redPrimary, greenPrimary, bluePrimary;
@end

@interface TDMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width
                       height:(unsigned int)height
                  refreshRate:(double)rate;
@end

@interface TDSettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, strong) NSArray *modes;
@end

@interface TDDisplay : NSObject
- (instancetype)initWithDescriptor:(TDDescriptor *)descriptor;
- (BOOL)applySettings:(TDSettings *)settings;
@property(nonatomic, readonly) CGDirectDisplayID displayID;
@end

enum { ScreenWidth = 2560, ScreenHeight = 1440, MaxExisting = 32 };

static BOOL Fail(NSError **error, NSInteger code, NSString *reason) {
    if (error) {
        *error = [NSError errorWithDomain:@"TwinDesk.VirtualDisplays"
                                    code:code
                                userInfo:@{NSLocalizedDescriptionKey: reason}];
    }
    return NO;
}

static TDDisplay *NewScreen(NSString *name, unsigned int serial, NSError **error) {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    if (!descriptorClass || !settingsClass ||
        ![displayClass instancesRespondToSelector:@selector(initWithDescriptor:)] ||
        ![displayClass instancesRespondToSelector:@selector(applySettings:)] ||
        ![displayClass instancesRespondToSelector:@selector(displayID)] ||
        ![modeClass instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)]) {
        Fail(error, 1, @"This version of macOS lacks the virtual display APIs TwinDesk needs.");
        return nil;
    }

    TDDescriptor *descriptor = [[descriptorClass alloc] init];
    descriptor.name = name;
    descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    // macOS 14+ requires a nonzero vendor and distinct serials for both displays.
    descriptor.vendorID = 0x5444;
    descriptor.productID = 0x2700 + serial;
    descriptor.serialNum = serial;
    if ([descriptor respondsToSelector:@selector(setSerialNumber:)]) {
        descriptor.serialNumber = serial;
    }
    descriptor.maxPixelsWide = ScreenWidth;
    descriptor.maxPixelsHigh = ScreenHeight;
    descriptor.sizeInMillimeters = CGSizeMake(598, 336);
    descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
    descriptor.redPrimary = CGPointMake(0.64, 0.33);
    descriptor.greenPrimary = CGPointMake(0.30, 0.60);
    descriptor.bluePrimary = CGPointMake(0.15, 0.06);

    TDMode *mode = [(TDMode *)[modeClass alloc] initWithWidth:ScreenWidth
                                                     height:ScreenHeight
                                                refreshRate:60.0];
    TDSettings *settings = [[settingsClass alloc] init];
    if (!descriptor || !mode || !settings) {
        Fail(error, 2, @"macOS could not prepare the 2560 × 1440 display mode.");
        return nil;
    }
    settings.hiDPI = 0;
    settings.modes = @[mode];
    TDDisplay *display = [(TDDisplay *)[displayClass alloc] initWithDescriptor:descriptor];
    if (![display applySettings:settings] || !display.displayID) {
        Fail(error, 3, [NSString stringWithFormat:
            @"macOS could not create %@. Close other virtual display apps and retry.", name]);
        return nil;
    }
    return display;
}

static NSString *ScreenName(int side) {
    return side == TDRight ? @"TwinDesk Right" : @"TwinDesk Left";
}

static BOOL ContainsID(CGDirectDisplayID *ids, uint32_t count, CGDirectDisplayID wanted) {
    for (uint32_t i=0; i<count; ++i) if (ids[i]==wanted) return YES;
    return NO;
}

// Quartz can call back from a different thread. Never touch AppKit or
// dereference the registration token here, even during teardown. The layout
// belongs to the entire process, and Host runs one display session at a time.
// The low bit is set from the first "begin" until Quartz publishes new state.
static _Atomic(uint64_t) layoutGeneration;

static void LayoutChanged(CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags,
                          void *token) {
    (void)display;
    (void)token;
    uint64_t old = atomic_load(&layoutGeneration), next;
    uint64_t changing = (flags & kCGDisplayBeginConfigurationFlag) ? 1 : 0;
    do {
        next = ((old + 2) & ~UINT64_C(1)) | changing;
    } while (!atomic_compare_exchange_weak(&layoutGeneration, &old, next));
}

// Called on main. Check both directions of mirroring. Quartz also includes
// hardware mirror destinations in the online list.
static TDStatus Observe(CGDirectDisplayID display) {
    CGDirectDisplayID active[MaxExisting], online[MaxExisting];
    uint32_t na=0, no=0;
    if (!display || CGGetOnlineDisplayList(MaxExisting,online,&no)!=kCGErrorSuccess ||
        CGGetActiveDisplayList(MaxExisting,active,&na)!=kCGErrorSuccess ||
        no>=MaxExisting || !na || na>=MaxExisting) return TDPending;

    if (!ContainsID(online,no,display)) return TDPending;
    uint32_t unit=CGDisplayUnitNumber(display);
    CGRect frame = CGDisplayBounds(display);
    TDObservation x = {
        .online = true,
        .activeList = ContainsID(active,na,display),
        .asleep = CGDisplayIsAsleep(display)==1,
        .positiveBounds = !CGRectIsEmpty(frame),
        .mirrorsAnother = CGDisplayMirrorsDisplay(display)!=kCGNullDirectDisplay,
    };
    for (uint32_t i=0;i<no;i++) {
        if (online[i]!=display && unit!=UINT32_MAX && CGDisplayUnitNumber(online[i])==unit)
            x.unitConflict = true;
        if (online[i]!=display && CGDisplayMirrorsDisplay(online[i])==display)
            x.mirroredByAnother = true;
    }
    for (uint32_t i=0;i<na;i++) {
        if (active[i]!=display && CGRectIntersectsRect(frame,CGDisplayBounds(active[i])))
            x.overlaps = true;
    }
    for (NSScreen *screen in NSScreen.screens) {
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == display) {
            x.desktop = true;
            break;
        }
    }
    // A known hardware mirror must never pass even if the master is unknown.
    if (CGDisplayIsInMirrorSet(display)==1 && !x.mirroredByAnother) x.mirrorsAnother=true;
    return TDClassify(x);
}

@implementation VirtualDisplays {
    TDDisplay *_virtual[3];
    CGDirectDisplayID _previous[MaxExisting];
    CGRect _frames[MaxExisting];
    uint32_t _count;
    int _sides, _waiting;
    TDRegistration _registration[3];
    TDStatus _state[3];
    CGError _lastError[3];
    BOOL _retried[3];
    unsigned _generation[3];
    int _replacing, _cooldown;
    CGDirectDisplayID _retired;
    BOOL _watching;
    uint64_t _checkedGeneration[3], _validUntil[3];
}

- (BOOL)addSide:(int)side error:(NSError **)error {
    @try {
        // Stable, distinct identities, independent of v0.1's saved layout.
        unsigned serial=(side==TDRight?2017:2013)+_generation[side]*32;
        _virtual[side] = NewScreen(ScreenName(side),serial,error);
        if (!_virtual[side]) return NO;
        CGDirectDisplayID d = _virtual[side].displayID;
        if (!d || d==_leftID || d==_rightID || ContainsID(_previous,_count,d))
            return Fail(error,6,@"macOS did not assign a unique virtual display ID.");
        if (side==TDLeft) _leftID=d; else _rightID=d;
    } @catch (NSException *exception) {
        return Fail(error,5,[NSString stringWithFormat:@"Virtual display API failed. %@",
                              exception.reason ?: exception.name]);
    }
    _lastError[side]=0;
    _registration[side]=(TDRegistration){0};
    _state[side]=TDPending;
    _waiting=side;
    return YES;
}

- (BOOL)startWithSides:(int)sides error:(NSError **)error {
    if (sides < TDLeft || sides > TDBoth || _sides)
        return Fail(error,4,@"Stop the current session before starting another.");
    if (CGGetActiveDisplayList(MaxExisting,_previous,&_count)!=kCGErrorSuccess ||
        !_count || _count>MaxExisting-3)
        return Fail(error,4,@"Cannot read the current displays. Wake your Mac and try again.");
    for (uint32_t i=0; i<_count; ++i) _frames[i]=CGDisplayBounds(_previous[i]);
    for (int i=1;i<=2;i++) {
        NSString *key=[ScreenName(i) stringByAppendingString:@"Identity"];
        _generation[i]=(unsigned)[NSUserDefaults.standardUserDefaults integerForKey:key]%256;
    }
    _sides=sides;
    return [self addSide:(sides & TDRight) ? TDRight : TDLeft error:error];
}

// A mirrored target must first be
// detached, then positioned after WindowServer has applied that transaction.
- (CGError)configure:(int)side detach:(BOOL)detach {
    CGDirectDisplayID d=_virtual[side].displayID;
    if (!d || ContainsID(_previous,_count,d)) return kCGErrorIllegalArgument;
    CGRect anchor=_frames[0];
    for (uint32_t i=1;i<_count;i++) {
        if (side==TDLeft ? CGRectGetMinX(_frames[i])<CGRectGetMinX(anchor)
                         : CGRectGetMaxX(_frames[i])>CGRectGetMaxX(anchor)) anchor=_frames[i];
    }
    int32_t x=(int32_t)(side==TDLeft?CGRectGetMinX(anchor)-ScreenWidth:CGRectGetMaxX(anchor));
    int32_t y=(int32_t)CGRectGetMidY(anchor)-ScreenHeight/2;
    CGDisplayConfigRef config=NULL;
    CGError e=CGBeginDisplayConfiguration(&config);
    if (e!=kCGErrorSuccess) return e;
    if (detach) {
        // A physical display can end up following a newly registered virtual
        // display. Remove just that new relationship. Leave other pairs alone.
        CGDirectDisplayID list[MaxExisting];
        uint32_t n=0;
        e=CGGetOnlineDisplayList(MaxExisting,list,&n);
        BOOL follower=NO;
        for (uint32_t j=0;e==kCGErrorSuccess && j<n;j++) {
            if (list[j]!=d && CGDisplayMirrorsDisplay(list[j])==d) {
                e=CGConfigureDisplayMirrorOfDisplay(config,list[j],kCGNullDirectDisplay);
                follower=YES;
            }
        }
        if (!follower && e==kCGErrorSuccess)
            e=CGConfigureDisplayMirrorOfDisplay(config,d,kCGNullDirectDisplay);
    } else e=CGConfigureDisplayOrigin(config,d,x,y);
    if (e!=kCGErrorSuccess) {
        CGCancelDisplayConfiguration(config);
        return e;
    }
    return CGCompleteDisplayConfiguration(config,detach?kCGConfigureForSession:kCGConfigureForAppOnly);
}

- (BOOL)advanceWithError:(NSError **)error {
    if (_replacing) {
        CGDirectDisplayID online[MaxExisting];
        uint32_t n=0;
        BOOL gone=CGGetOnlineDisplayList(MaxExisting,online,&n)==kCGErrorSuccess &&
                  !ContainsID(online,n,_retired);
        if (++_cooldown < 3 || !gone) {
            if (_cooldown>16) return Fail(error,12,@"macOS has not released the previous desktop. Quit Host and reopen it.");
            return NO;
        }
        int side=_replacing;
        _replacing=0;
        [self addSide:side error:error];
        return NO;
    }
    int ready=0;
    for (int i=TDRight; i>=TDLeft; --i) {
        if (!_virtual[i]) continue;
        _state[i] = Observe(_virtual[i].displayID);
        // One fresh product and serial for an unregistered or inactive
        // screen. Only recreate the newest display to avoid unit collisions.
        if (TDNeedsNewID(&_registration[i],_state[i],_retried[i]) &&
            (i==TDLeft || !_leftID)) {
            _waiting=_replacing=i;
            _cooldown=0;
            _retired=_virtual[i].displayID;
            _virtual[i]=nil;
            if (i==TDRight) _rightID=0; else _leftID=0;
            _retried[i]=YES;
            _generation[i]=(_generation[i]+1)%256;
            return NO;
        }
        TDAction a = TDNext(&_registration[i],_state[i]);
        if (a==TDProceed) { ready |= i; continue; }
        _waiting=i;
        if (a==TDPlace || a==TDDetach) {
            _lastError[i]=[self configure:i detach:a==TDDetach];
            return NO;
        }
    }
    // Adding two displays in one run-loop turn can race registration.
    if ((_sides==TDBoth) && !_leftID && (ready&TDRight)) {
        [self addSide:TDLeft error:error];
        return NO;
    }
    if (!TDAllReady(_sides,ready)) return NO;
    for (int i=1;i<=2;i++) if (_retried[i])
        [NSUserDefaults.standardUserDefaults setInteger:_generation[i]
            forKey:[ScreenName(i) stringByAppendingString:@"Identity"]];
    [self watchLayout];
    return YES;
}

- (NSString *)progressForSide:(int)side {
    if (!(_sides & side)) return @"Off";
    if (_replacing==side) return @"Retrying…";
    if (!_virtual[side]) return @"Queued";
    switch (_state[side]) {
        case TDMirrorTarget: return @"Mirroring another display";
        case TDMirrorSource: return @"Being mirrored";
        case TDAsleep: return @"Asleep";
        case TDInactive: return @"Waiting for a desktop";
        case TDConflict: return @"Display ID conflict";
        case TDOverlap: return @"Overlapping displays";
        case TDPending: return @"Registering…";
        case TDExtended: return @"Extended";
    }
}
- (NSString *)setupHint {
    int i=_waiting;
    NSString *name=ScreenName(i);
    if (_replacing) return @"Retrying with a new display ID…";
    if (_state[i]==TDConflict && (_retried[i] || (i==TDRight && _leftID)) && _registration[i].polls>=18)
        return @"Two screens share a display unit. Stop Host, close other virtual display apps and start again.";
    if (_registration[i].polls<20) return [NSString stringWithFormat:@"Setting up %@…",name];
    if (_state[i]==TDAsleep) return @"Wake the MacBook and its connected displays. Setup will continue automatically.";
    if (_state[i]==TDPending) return [NSString stringWithFormat:@"macOS did not register %@ after a retry. Quit Host, close any other virtual display apps and reopen Host.", name];
    NSString *detail = _lastError[i] ? [NSString stringWithFormat:@" (Quartz %d)",(int)_lastError[i]] : @"";
    return [NSString stringWithFormat:@"Open Arrange screens… and set %@ to Use as → Extended display. Keep Host running. It will continue automatically.%@",name,detail];
}

- (void)screenParametersChanged:(NSNotification *)notification {
    // Invalidate both checks without overriding a pending Quartz change.
    atomic_fetch_add(&layoutGeneration, 2);
}

- (void)watchLayout {
    if (_watching) return;
    // The previous session may have stopped between begin and completion.
    LayoutChanged(0, 0, NULL);
    _watching = CGDisplayRegisterReconfigurationCallback(LayoutChanged, (__bridge void *)self)
        == kCGErrorSuccess;
    if (_watching) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenParametersChanged:)
            name:NSApplicationDidChangeScreenParametersNotification object:nil];
    }
}

- (void)unwatchLayout {
    if (!_watching) return;
    _watching = NO;
    [NSNotificationCenter.defaultCenter removeObserver:self
        name:NSApplicationDidChangeScreenParametersNotification object:nil];
    CGDisplayRemoveReconfigurationCallback(LayoutChanged, (__bridge void *)self);
    _validUntil[TDLeft] = _validUntil[TDRight] = 0;
}

- (void)dealloc {
    [self unwatchLayout];
}

- (BOOL)isIndependent:(CGDirectDisplayID)display {
    if (!display || (display!=_leftID && display!=_rightID)) return NO;
    if (!_watching) return Observe(display)==TDExtended;

    // Only cache successful checks, never the setup observations. Recheck
    // even on a quiet desktop to bound the effect of delayed notifications.
    int side = display==_leftID ? TDLeft : TDRight;
    uint64_t generation = atomic_load(&layoutGeneration);
    if (generation & 1) return NO;
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (_checkedGeneration[side]!=generation || now>=_validUntil[side]) {
        if (Observe(display)!=TDExtended) return NO;
        _checkedGeneration[side] = generation;
        _validUntil[side] = now + 60 * NSEC_PER_MSEC;
    }
    // A change can race a full observation or a cache hit. Drop that frame.
    return generation==atomic_load(&layoutGeneration);
}
- (void)stop {
    [self unwatchLayout];
    _sides=0;
    _leftID=_rightID=kCGNullDirectDisplay;
    _virtual[TDLeft]=nil;
    _virtual[TDRight]=nil;
}
@end
