#import "UI.h"
#import "Updater.h"
#import "Link.h"
#import "VirtualDisplays.h"
#import "Capture.h"
#import "Pacing.h"
#import "PointerSender.h"
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>

static NSString *Addresses(void) {
    struct ifaddrs *list = NULL;
    NSMutableOrderedSet *addresses = [NSMutableOrderedSet orderedSet];
    if (getifaddrs(&list) == 0) {
        for (struct ifaddrs *p = list; p; p = p->ifa_next) {
            if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET ||
                !(p->ifa_flags & IFF_UP) || (p->ifa_flags & (IFF_LOOPBACK|IFF_POINTOPOINT))) continue;
            if (strncmp(p->ifa_name,"en",2) && strncmp(p->ifa_name,"bridge",6)) continue;
            char ip[INET_ADDRSTRLEN];
            if (inet_ntop(AF_INET, &((struct sockaddr_in *)p->ifa_addr)->sin_addr, ip, sizeof(ip)))
                [addresses addObject:@(ip)];
        }
        freeifaddrs(list);
    }
    return addresses.count ? [addresses.array componentsJoinedByString:@"   /   "] : @"Connect to Ethernet or Wi-Fi";
}

@interface Host : NSObject <NSApplicationDelegate, NSWindowDelegate>
@end
@implementation Host {
    NSWindow *_panel;
    NSButton *_toggle, *_copy;
    NSTextField *_code, *_status, *_address, *_state[3];
    NSSegmentedControl *_preset, *_mode;
    int _sides, _ready;
    unsigned _invalid[3];
    VirtualDisplays *_displays;
    Capture *_capture[3];
    nw_listener_t _listener;
    NSMutableSet *_pending;
    nw_connection_t _peer[3];
    TDFlow _flow[3];
    TDProfile _profile;
    TDPacer _stats[3];
    BOOL _windowOpen[3];
    NSTextField *_format[3], *_presetNote;
    PointerSender *_pointer[3];
    id _activity;
    NSUInteger _epoch;
    BOOL _listening;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    InstallMenu(@"TwinDesk Host");
    NSMenu *appMenu = [NSApp.mainMenu itemAtIndex:0].submenu;
    [appMenu insertItemWithTitle:@"Check for Updates…" action:@selector(checkForUpdates:) keyEquivalent:@"" atIndex:0].target = self;
    [appMenu insertItem:[NSMenuItem separatorItem] atIndex:1];
    _panel = Panel(@"Host",550,560);
    _panel.title = [@"TwinDesk Host " stringByAppendingString:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]];
    _panel.delegate = self;
    NSView *v = _panel.contentView;
    Action(v,@"Updates…",NSMakeRect(284,26,102,35),self,@selector(checkForUpdates:));
    _toggle = Action(v,@"Start displays",NSMakeRect(388,26,140,35),self,@selector(toggle:));
    _toggle.keyEquivalent = @"\r";
    NSView *card = Card(v, NSMakeRect(26,85,498,107));
    Label(card,@"Pairing code",NSMakeRect(18,13,330,20),13,Subtle());
    _code = Label(card,@"—",NSMakeRect(18,36,360,33),22,nil);
    _code.font = [NSFont monospacedSystemFontOfSize:22 weight:NSFontWeightMedium];
    _code.selectable = YES;
    _copy = Action(card,@"Copy code",NSMakeRect(358,31,125,34),self,@selector(copyCode:));
    _copy.enabled = NO;
    _address = Label(card,@"",NSMakeRect(18,75,465,22),13,Subtle());
    _address.selectable = YES;
    [self refreshAddress];
    for (int i=1;i<=2;i++) {
        NSView *tile = Card(v, NSMakeRect(i==1?26:282,205,242,94));
        Label(tile,i==1?@"Left   ·   2013 iMac":@"Right   ·   2017 iMac",NSMakeRect(15,12,215,25),17,nil);
        _format[i] = Label(tile,@"2560 × 1440",NSMakeRect(15,39,210,19),13,Subtle());
        _state[i] = Label(tile,@"Offline",NSMakeRect(15,62,210,22),14,Subtle());
    }
    Label(v,@"Use displays",NSMakeRect(28,323,135,22),14,nil);
    _mode = [NSSegmentedControl segmentedControlWithLabels:@[@"2017 only",@"2013 only",@"Both iMacs"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(modeChanged:)];
    _mode.frame = NSMakeRect(166,317,358,33);
    _mode.selectedSegment = 0;
    [v addSubview:_mode];
    Label(v,@"Video",NSMakeRect(28,368,129,21),14,nil);
    _preset = [NSSegmentedControl segmentedControlWithLabels:@[@"Fast Wi-Fi",@"Sharp 60",@"Sharp 30"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(presetChanged:)];
    _preset.frame = NSMakeRect(166,362,358,33);
    _preset.selectedSegment = 0;
    [v addSubview:_preset];
    _presetNote = Label(v,@"",NSMakeRect(28,409,490,40),13,Subtle());
    Action(v,@"Arrange screens…",NSMakeRect(364,455,164,34),self,@selector(settings:));
    _status = Label(v,@"",NSMakeRect(28,458,325,94),14,nil);
    [self presetChanged:nil];
    [self modeChanged:nil];
    [_panel makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    TDScheduleUpdates(_panel, ^BOOL{ return self->_displays != nil; });
}
- (void)checkForUpdates:(id)sender {
    [_panel makeKeyAndOrderFront:nil];
    TDShowUpdates(_panel, _displays != nil);
}
- (void)presetChanged:(id)sender {
    _profile=TDProfileAt((int)_preset.selectedSegment);
    NSString *format=[NSString stringWithFormat:@"%d × %d   ·   up to %d fps",_profile.width,_profile.height,_profile.fps];
    for (int i=1;i<=2;i++) {
        _format[i].stringValue=format;
        _state[i].toolTip=@"FPS counts video frames acknowledged. Round trip includes delivery and receiver submission, before display scanout.";
    }
    _presetNote.stringValue = _preset.selectedSegment==0 ?
        @"Streams at 1080p for quicker response. Choose Sharp for finer text. All modes keep the 2560 × 1440 desktop." :
        @"Streams the full 2560 × 1440 desktop. Choose Fast Wi-Fi if you notice lag while scrolling.";
}
- (void)modeChanged:(id)sender {
    _sides=TDSelected((int)_mode.selectedSegment);
    for (int i=1;i<=2;i++) _state[i].stringValue=(_sides&i)?@"Offline":@"Off";
    _status.stringValue = _sides==TDBoth ? @"Start displays, then enter the same code on both iMacs." :
        [NSString stringWithFormat:@"Start displays, then open Receiver on the %@ iMac and choose %@.",
            _sides==TDRight?@"2017":@"2013",_sides==TDRight?@"Right":@"Left"];
}
- (void)refreshAddress {
    _address.stringValue = [@"Manual address   " stringByAppendingString:Addresses()];
    Later(10, ^{ [self refreshAddress]; });
}
- (void)settings:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Displays-Settings.extension"]];
}
- (void)copyCode:(id)sender {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:_code.stringValue forType:NSPasteboardTypeString];
}
- (void)toggle:(id)sender {
    if (_panel.attachedSheet) return;
    if (_displays) { [self stop:@"Stopped. Starting again creates a new code."]; return; }
    if (!CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess()) {
        _status.stringValue = @"Allow TwinDesk Host in Privacy & Security → Screen & System Audio Recording. Quit and reopen this app, then start again.";
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
        return;
    }
    _epoch++;
    _displays = [VirtualDisplays new];
    _activity=[NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
        reason:@"Serving live TwinDesk displays"];
    _preset.enabled = _mode.enabled = NO;
    _toggle.title = @"Stop displays";
    _status.stringValue = @"Adding extended desktop…";
    NSError *error = nil;
    if (![_displays startWithSides:_sides error:&error]) { [self stop:error.localizedDescription]; return; }
    [self arrange:_epoch];
}
- (void)arrange:(NSUInteger)epoch {
    if (epoch != _epoch) return;
    NSError *error = nil;
    if (![_displays advanceWithError:&error]) {
        if (error) { [self stop:error.localizedDescription]; return; }
        for (int i=1;i<=2;i++) _state[i].stringValue=[_displays progressForSide:i];
        _status.stringValue=[_displays setupHint];
        Later(0.25, ^{ [self arrange:epoch]; });
        return;
    }
    _status.stringValue = @"Starting screen capture…";
    Later(20, ^{
        if (epoch==self->_epoch && !TDAllReady(self->_sides,self->_ready))
            [self stop:@"No video from the new desktop. Check Screen Recording permission, then reopen Host."];
    });
    for (int i=1;i<=2;i++) {
        if (!(_sides & i)) continue;
        _state[i].stringValue = @"Starting…";
        CGDirectDisplayID display = i==1 ? _displays.leftID : _displays.rightID;
        _capture[i] = [[Capture alloc] initWithDisplay:display fps:_profile.fps
            width:_profile.width height:_profile.height bitrate:_profile.start
            frame:^(NSData *data, BOOL key) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (epoch == self->_epoch) [self frame:data key:key side:i display:display];
                });
            } error:^(NSString *message) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (epoch == self->_epoch) [self stop:[NSString stringWithFormat:@"%@ — %@",i==TDLeft?@"Left":@"Right",message]];
                });
            }];
        _pointer[i]=[[PointerSender alloc] initWithCapture:_capture[i] displays:_displays display:display];
        [_capture[i] start];
    }
}
- (void)frame:(NSData *)data key:(BOOL)key side:(int)i display:(CGDirectDisplayID)display {
    // Never transmit a frame from a mirror or an ambiguous desktop.
    // During a transient layout change, drop frames until a new keyframe.
    if (![_displays isIndependent:display]) {
        if (_peer[i]) _flow[i].needsIDR = true;
        [_capture[i] grantFrames:1];
        if (++_invalid[i]==1) {
            _state[i].stringValue=@"Checking layout…";
            NSUInteger epoch=_epoch;
            Later(2.5, ^{
                if (self->_epoch==epoch && self->_invalid[i] && ![self->_displays isIndependent:display])
                    [self stop:@"The desktop is no longer independent. Start again to restore extended mode."];
            });
        }
        return;
    }
    if (_invalid[i]) {
        _invalid[i]=0;
        if (_listening) [self update];
        else _state[i].stringValue=@"Ready";
        if (!key) [_capture[i] requestKeyframe];
    }
    if (!(_ready & i)) {
        _ready |= i;
        _state[i].stringValue = @"Ready";
        if (TDAllReady(_sides,_ready)) {
            _status.stringValue=@"Starting the local connection…";
            [self listen];
        }
    }
    // Every encoder delivery owns one credit. Keep it in flight until ACK,
    // or return it immediately if we did not hand this frame to the socket.
    if (!_peer[i]) {
        [_capture[i] setPaused:YES];
        [_capture[i] grantFrames:1];
        return;
    }
    if (data.length>TDMaxBytes || !data.length) { [self stop:@"Video frame too large. Try Fast Wi-Fi."]; return; }
    if (!TDAdmit(&_flow[i],key)) {
        [_capture[i] requestKeyframe];
        [_capture[i] grantFrames:1];
        return;
    }
    TDMarkSent(&_stats[i],_flow[i].inFlight,CACurrentMediaTime());
    TDSendFrame(_peer[i],data,key);
}
- (void)listen {
    _pending = [NSMutableSet set];
    NSString *code = TDNewCode();
    _listener = nw_listener_create_with_port(TD_PORT,TDParameters(code));
    if (!_listener) { [self stop:@"Cannot start network listener."]; return; }
    nw_listener_set_queue(_listener,dispatch_get_main_queue());
    nw_listener_set_advertise_descriptor(_listener,
        nw_advertise_descriptor_create_bonjour_service("TwinDesk", "_twindesk._tcp", "local."));
    NSUInteger epoch = _epoch;
    nw_listener_set_state_changed_handler(_listener, ^(nw_listener_state_t state, nw_error_t error) {
        if (self->_epoch != epoch) return;
        if (state == nw_listener_state_ready) {
            self->_code.stringValue = code;
            self->_copy.enabled = YES;
            self->_listening = YES;
            [self update];
        } else if (state == nw_listener_state_failed) {
            [self stop:[NSString stringWithFormat:@"Cannot listen on TCP 49821 (error %d). Check Local Network access and close any other TwinDesk Host.",nw_error_get_error_code(error)]];
        } else if (state == nw_listener_state_waiting) {
            self->_status.stringValue = @"Waiting for local network access…";
        }
    });
    nw_listener_set_new_connection_handler(_listener, ^(nw_connection_t c) {
        if (self->_epoch == epoch && self->_pending.count < 8) [self accept:c];
        else nw_connection_cancel(c);
    });
    nw_listener_start(_listener);
}
- (void)update {
    if (!_listening) return;
    for (int i=1;i<=2;i++) {
        if (!(_sides & i)) continue;
        _state[i].stringValue = _peer[i] ? @"●  Connected" : @"Waiting for iMac";
        _state[i].textColor = _peer[i] ? Mint() : Subtle();
    }
    if (_sides!=TDBoth) {
        _status.stringValue = _peer[_sides] ? @"Connected. Drag a window to the iMac. Keep Host running." :
            [NSString stringWithFormat:@"On the %@ iMac, enter this code in Receiver, choose %@ and click Connect.",
                _sides==TDRight?@"2017":@"2013",_sides==TDRight?@"Right":@"Left"];
        return;
    }
    _status.stringValue = _peer[1] && _peer[2] ?
        @"Both iMacs are connected. Drag windows to either side. Keep this app running." :
        @"On each iMac, open Receiver and enter the code above. Choose Left on one iMac and Right on the other.";
}
- (void)accept:(nw_connection_t)c {
    [_pending addObject:c];
    nw_connection_set_queue(c,dispatch_get_main_queue());
    __weak nw_connection_t weak = c;
    nw_connection_set_state_changed_handler(c, ^(nw_connection_state_t state, nw_error_t error) {
        nw_connection_t link = weak;
        if (!link) return;
        if (state == nw_connection_state_ready && [self->_pending containsObject:link]) {
            TDRead(link,1,^(NSData *d) {
                if (![self->_pending containsObject:link]) return;
                int i = d ? *(const uint8_t *)d.bytes : 0;
                if (i==(TDPointerOffer|TDLeft) || i==(TDPointerOffer|TDRight)) {
                    int side=i & ~TDPointerOffer;
                    if (!self->_peer[side]) { [self drop:link]; return; }
                    [self->_pending removeObject:link];
                    [self->_pointer[side] offer:link];
                    return;
                }
                if (i!=TDLeft && i!=TDRight) { [self drop:link]; return; }
                if (!(self->_sides & i) || self->_peer[i]) {
                    if (!(self->_sides & i)) self->_status.stringValue =
                        self->_sides==TDRight?@"Choose Right in Receiver to connect to the 2017 display.":@"Choose Left in Receiver to connect to the 2013 display.";
                    TDByte(link,0);
                    Later(0.5, ^{ [self drop:link]; });
                    return;
                }
                [self->_pending removeObject:link];
                self->_peer[i] = link;
                self->_flow[i] = (TDFlow){0,true};
                TDByte(link,i);
                [self ack:link side:i];
                self->_stats[i]=(TDPacer){.sampleStart=CACurrentMediaTime(),.bitrate=self->_profile.start};
                Capture *capture=self->_capture[i];
                [capture setBitrate:self->_profile.start];
                [capture requestKeyframe];
                if (!self->_windowOpen[i]) {
                    self->_windowOpen[i]=YES;
                    [capture grantFrames:TDWindow-1];
                }
                [capture setPaused:NO];
                [self update];
            });
        } else if (state == nw_connection_state_failed || state == nw_connection_state_cancelled) {
            [self drop:link];
        }
    });
    nw_connection_start(c);
    Later(12, ^{ if ([self->_pending containsObject:c]) [self drop:c]; });
}
- (void)ack:(nw_connection_t)c side:(int)i {
    TDRead(c,1,^(NSData *d) {
        if (c!=self->_peer[i]) return;
        if (d && *(const uint8_t *)d.bytes==TDPointerBind) {
            TDRead(c,TDTicketSize,^(NSData *ticket){
                if (self->_peer[i]!=c) return;
                if (!ticket) { [self drop:c]; return; }
                [self->_pointer[i] bind:ticket];
                [self ack:c side:i];
            });
            return;
        }
        TDFlow *f = &self->_flow[i];
        if (!d || !TDAcknowledge(f,*(const uint8_t *)d.bytes)) { [self drop:c]; return; }
        [self->_capture[i] grantFrames:1];
        TDPacer *p=&self->_stats[i];
        int previous=p->bitrate;
        if (TDMarkAck(p,self->_profile,CACurrentMediaTime())) {
            if (previous!=p->bitrate) [self->_capture[i] setBitrate:p->bitrate];
            NSString *rate=p->lastRate<2.5 ? @"Idle" : [NSString stringWithFormat:@"%.0f fps",p->lastRate];
            self->_state[i].stringValue=[NSString stringWithFormat:@"%@  ·  %.0f ms round trip",rate,p->smoothMs];
        }
        [self ack:c side:i];
    });
}
- (void)drop:(nw_connection_t)c {
    if (!c) return;
    [_pending removeObject:c];
    for (int i=1;i<=2;i++) {
        [_pointer[i] ended:c];
        if (_peer[i]!=c) continue;
        _peer[i]=nil;
        [_capture[i] setPaused:YES];
        [_capture[i] grantFrames:_flow[i].inFlight];
        _flow[i]=(TDFlow){0,true};
        [_pointer[i] close];
        [self update];
    }
    nw_connection_cancel(c);
}
- (void)stop:(NSString *)reason {
    _epoch++;
    _listening = NO;
    if (_listener) nw_listener_cancel(_listener);
    _listener = nil;
    for (nw_connection_t c in _pending) nw_connection_cancel(c);
    _pending = nil;
    for (int i=1;i<=2;i++) {
        if (_peer[i]) nw_connection_cancel(_peer[i]);
        _peer[i] = nil;
        [_pointer[i] close];
        _pointer[i]=nil;
        _windowOpen[i]=NO;
        [_capture[i] stop];
        _capture[i] = nil;
        _invalid[i] = 0;
        _state[i].stringValue = (_sides&i)?@"Offline":@"Off";
        _state[i].textColor = Subtle();
    }
    if (_activity) [NSProcessInfo.processInfo endActivity:_activity];
    _activity=nil;
    [_displays stop];
    _displays = nil;
    _code.stringValue = @"—";
    _copy.enabled = NO;
    _ready = 0;
    _preset.enabled = _mode.enabled = YES;
    _toggle.title = @"Start displays";
    _status.stringValue = reason ?: @"Stopped";
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
- (void)applicationWillTerminate:(NSNotification *)note { [self stop:@""]; }
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) Host *delegate = [Host new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
