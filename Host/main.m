#import "UI.h"
#import "Updater.h"
#import "UpdateRelay.h"
#import "PairService.h"
#import "Invitation.h"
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

@interface Host : NSObject <TDMenuOwner>
@end
@implementation Host {
    NSWindow *_panel;
    NSButton *_toggle, *_copy;
    NSTextField *_code, *_status, *_address, *_state[3];
    NSPopUpButton *_preset;
    int _preferred;
    BOOL _pendingOpen;
    TDInvitationClient *_invitation;
    NSString *_sessionSecret, *_receiverAddress, *_receiverSecret, *_hostCode;
    BOOL _initiating;
    int _inviteSide;
    int _sides, _ready;
    unsigned _invalid[3];
    VirtualDisplays *_displays;
    Capture *_capture[3];
    nw_listener_t _listener;
    TDPairService *_pairService;
    NSMutableSet *_pending;
    nw_connection_t _peer[3];
    TDFlow _flow[3];
    TDProfile _profile;
    TDPacer _stats[3];
    BOOL _windowOpen[3];
    NSTextField *_presetNote;
    PointerSender *_pointer[3];
    id _activity;
    NSUInteger _epoch;
    BOOL _listening;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _panel=Panel(@"Host",self);
    NSView *v=TDPage(_panel,0);
    NSView *card=Card(v,NSMakeRect(14,51,296,49));
    _code=Label(card,@"",NSMakeRect(13,7,157,37),26,nil);
    _code.font=[NSFont monospacedDigitSystemFontOfSize:26 weight:NSFontWeightSemibold];
    _code.selectable=YES; _code.accessibilityLabel=@"Pairing code";
    _copy=Action(card,@"Copy Code",NSMakeRect(177,8,110,32),self,@selector(copyCode:));
    _copy.hidden=YES;
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    _sides=TDSelected((int)MAX(0,MIN(2,[prefs integerForKey:@"DisplayMode"])));
    _preferred=_sides==TDBoth ? ([prefs boolForKey:@"FirstOnLeft"]?TDLeft:TDRight) : _sides;
    _status=TDStatusLabel(v);
    _toggle=Action(v,@"Disconnect",NSMakeRect(167,151,146,33),self,@selector(disconnectMenu:));
    _toggle.enabled=NO;
    NSView *settings=TDPage(_panel,1);
    NSView *picture=Card(settings,NSMakeRect(14,49,296,70));
    Label(picture,@"Picture",NSMakeRect(12,13,100,21),13,nil);
    _preset=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(129,6,157,30) pullsDown:NO];
    [_preset addItemsWithTitles:@[@"Fast Wi-Fi",@"Sharp 60",@"Sharp 30"]];
    _preset.target=self; _preset.action=@selector(presetChanged:);
    _preset.accessibilityLabel=@"Picture quality";
    [_preset selectItemAtIndex:MAX(0,MIN(2,[prefs integerForKey:@"QualityMode"]))];
    [picture addSubview:_preset];
    _presetNote=Label(picture,@"",NSMakeRect(12,42,274,21),12,Subtle());
    NSView *screens=Card(settings,NSMakeRect(14,127,296,77));
    for (int i=1;i<=2;i++) {
        CGFloat y=i==1?11:49;
        Label(screens,i==1?@"Left":@"Right",NSMakeRect(12,y,65,19),13,nil);
        _state[i]=Label(screens,@"Off",NSMakeRect(75,y,208,19),12,Subtle());
        _state[i].alignment=NSTextAlignmentRight;
        _state[i].toolTip=@"Acknowledged frames and network round trip to the iMac.";
    }
    TDRule(screens,38);
    _address=Label(settings,@"",NSMakeRect(17,214,143,38),12,Subtle());
    _address.selectable=YES; _address.accessibilityLabel=@"MacBook address";
    Action(settings,@"Arrange Screens…",NSMakeRect(155,214,158,32),self,@selector(settings:));
    [self presetChanged:nil];
    [self resetStats];
    _code.stringValue=@"Offline";
    _status.stringValue=@"Choose Connect in the menu bar.";
    TDScheduleUpdates(_panel, ^BOOL{ return self->_displays != nil || self->_panel.visible; });
    if (_pendingOpen) { _pendingOpen=NO; Later(.2,^{ TDOpenMenu(self->_panel,YES); }); }
}
- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls) {
        if (![url.scheme.lowercaseString isEqual:@"twindesk-host"] || ![url.host.lowercaseString isEqual:@"connect"]) continue;
        // A widget can open the chooser. It cannot select a peer or start capture.
        if (_panel) Later(.1,^{ TDOpenMenu(self->_panel,YES); });
        else _pendingOpen=YES;
        break;
    }
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (!visible) Later(.1,^{ TDOpenMenu(self->_panel,NO); });
    return NO;
}
- (void)checkForUpdates:(id)sender {
    TDPresent(_panel,0);
    TDShowUpdates(_panel,_displays != nil);
}
- (void)disconnectMenu:(id)sender {
    if (_displays) [self stop:@"Disconnected."];
    [_panel orderOut:nil];
}
- (void)resetStats {
    for (int i=1;i<=2;i++) _state[i].stringValue=(_sides&i)?@"Offline":@"Off";
}
- (void)setPosition:(NSInteger)side both:(BOOL)both {
    _preferred=(int)side; _sides=both?TDBoth:_preferred;
    [NSUserDefaults.standardUserDefaults setInteger:both?2:side==TDRight?0:1 forKey:@"DisplayMode"];
    [NSUserDefaults.standardUserDefaults setBool:side==TDLeft forKey:@"FirstOnLeft"];
    [self resetStats];
}
- (void)showLocation:(id)sender {
    BOOL running=_displays!=nil;
    TDChooseLocation(_panel,_preferred,_sides==TDBoth,YES,running,running?@"Arrange Screens…":@"Done",^(NSInteger side,BOOL both){
        if (self->_displays) [self settings:nil]; else [self setPosition:side both:both];
    });
}
- (void)pairByCode:(id)sender {
    if (_displays) {
        if (_hostCode) {
            _initiating=NO;
            _code.stringValue=_hostCode; _copy.hidden=NO;
            [self update];
        }
        TDPresent(_panel,0); return;
    }
    TDChooseLocation(_panel,_preferred,_sides==TDBoth,YES,NO,@"Show Code",^(NSInteger side,BOOL both){
        if (self->_displays) return;
        [self setPosition:side both:both]; [self startDisplays];
    });
}
- (int)available {
    return _sides & ~((_peer[1]?TDLeft:0)|(_peer[2]?TDRight:0));
}
- (void)selectMachine:(NSMenuItem *)item {
    TDNearby *machine=item.representedObject;
    if (!machine || _invitation || _receiverAddress || (_displays && (!_listening || !self.available))) return;
    TDAuthenticate(_panel,machine,nil,^(NSString *address,NSString *secret){
        BOOL running=self->_displays!=nil;
        int available=self.available;
        if (running && !available) { TDPresent(self->_panel,0); return; }
        int position=(available&self->_preferred)?self->_preferred:available;
        TDChooseLocation(self->_panel,position,self->_sides==TDBoth,!running,running && available!=TDBoth,@"Connect",^(NSInteger side,BOOL both){
            if (running!=(self->_displays!=nil) || (running && !(self.available & side))) return;
            self->_initiating=YES;
            self->_code.stringValue=@"Pairing…"; self->_copy.hidden=YES;
            self->_receiverAddress=address; self->_receiverSecret=secret; self->_inviteSide=(int)side;
            if (!running) {
                [self setPosition:side both:both];
                [self startDisplays];
            } else {
                TDPresent(self->_panel,0);
                [self sendInvitation];
            }
        });
    });
}
- (void)sendInvitation {
    if (!_receiverAddress || !_sessionSecret || _invitation) return;
    int side=_inviteSide;
    _invitation=[TDInvitationClient new];
    _code.stringValue=@"Pairing…";
    _status.stringValue=@"Connecting to the iMac…";
    TDMenuState(_panel,YES,NO);
    NSUInteger epoch=_epoch;
    [_invitation sendToAddress:_receiverAddress pairingSecret:_receiverSecret sessionSecret:_sessionSecret side:side done:^(BOOL accepted){
        if (self->_epoch!=epoch) return;
        self->_invitation=nil;
        [self update];
        if (!accepted && !self->_peer[side]) {
            [self invitationFailed];
        } else if (accepted && !self->_peer[side]) {
            Later(14,^{
                if (epoch==self->_epoch && self->_initiating && !self->_peer[side] && side==self->_inviteSide) [self invitationFailed];
            });
        }
    }];
    _receiverAddress=nil; _receiverSecret=nil;
}
- (void)invitationFailed {
    NSString *error=@"Couldn’t connect. Choose the iMac in Connect and enter its current code.";
    if (!_peer[1] && !_peer[2]) [self stop:error];
    else { _initiating=NO; _code.stringValue=_hostCode; _copy.hidden=NO; _status.stringValue=error; }
}
- (void)presetChanged:(id)sender {
    if (sender) [NSUserDefaults.standardUserDefaults setInteger:_preset.indexOfSelectedItem forKey:@"QualityMode"];
    _profile=TDProfileAt((int)_preset.indexOfSelectedItem);
    _presetNote.stringValue=[NSString stringWithFormat:@"%d × %d   ·   up to %d fps",_profile.width,_profile.height,_profile.fps];
}
- (void)refreshAddress {
    _address.stringValue=Addresses();
    _address.toolTip=_address.stringValue;
}
- (void)settings:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Displays-Settings.extension"]];
}
- (void)copyCode:(id)sender {
    if (!_listening) return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:TDDigits(_code.stringValue) forType:NSPasteboardTypeString];
    _copy.title=@"Copied";
    Later(1.5, ^{ self->_copy.title=@"Copy Code"; });
}
- (void)startDisplays {
    TDPresent(_panel,0);
    _code.stringValue=@"Starting…";
    if (!CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess()) {
        [self stop:@"Allow TwinDesk Host in Screen & System Audio Recording. Quit and reopen Host, then try again."];
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
        return;
    }
    _epoch++;
    _displays = [VirtualDisplays new];
    _activity=[NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
        reason:@"Serving live TwinDesk displays"];
    _preset.enabled=NO; _toggle.enabled=YES;
    TDMenuState(_panel,YES,NO);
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
    NSString *secret = _sessionSecret = TDNewCode();
    NSString *code = TDSixDigits();
    _pairService=[[TDPairService alloc] initWithCode:code secret:secret];
    _listener = nw_listener_create_with_port(TD_PORT,TDParameters(secret));
    if (!_listener) { [self stop:@"Cannot start network listener."]; return; }
    nw_listener_set_queue(_listener,dispatch_get_main_queue());
    NSUInteger epoch = _epoch;
    nw_listener_set_state_changed_handler(_listener, ^(nw_listener_state_t state, nw_error_t error) {
        if (self->_epoch != epoch) return;
        if (state == nw_listener_state_ready) {
            [self->_pairService start:^(BOOL ready) {
                if (epoch!=self->_epoch) return;
                if (!ready) { [self stop:@"Pairing could not start. Check Local Network access and close any other Host."]; return; }
                self->_hostCode=[NSString stringWithFormat:@"%@ %@",[code substringToIndex:3],[code substringFromIndex:3]];
                if (!self->_initiating) { self->_code.stringValue=self->_hostCode; self->_copy.hidden=NO; }
                self->_listening=YES;
                [self update];
                [self sendInvitation];
            }];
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
    TDMenuState(_panel,YES,self.available && !_invitation && !_receiverAddress && (!_initiating || _peer[_inviteSide]));
    for (int i=1;i<=2;i++) {
        if (!(_sides & i)) continue;
        _state[i].stringValue = _peer[i] ? @"●  Connected" : @"Waiting for iMac";
        _state[i].textColor = _peer[i] ? Mint() : Subtle();
    }
    if (_initiating) {
        if (!_peer[_inviteSide]) { _status.stringValue=@"Connecting to the iMac…"; return; }
        _initiating=NO;
        if (!TDPage(_panel,0).hidden && !_panel.attachedSheet) [_panel orderOut:nil];
        _code.stringValue=_hostCode; _copy.hidden=NO;
    }
    if (_sides!=TDBoth) {
        _status.stringValue = _peer[_sides] ? @"Connected to the iMac." :
            @"Enter this code on either iMac.";
        return;
    }
    _status.stringValue = _peer[1] && _peer[2] ?
        @"Both iMacs are connected." :
        _peer[1] ? @"Left connected. Enter this code on the right iMac." :
        _peer[2] ? @"Right connected. Enter this code on the left iMac." : @"Enter this code on both iMacs.";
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
                if (i==TDUpdateOffer) {
                    // The authenticated update channel never claims a display.
                    TDProvideReceiverUpdate(^(NSDictionary *files) {
                        if ([self->_pending containsObject:link]) TDSendReceiverUpdate(link,files);
                    });
                    return;
                }
                if (i==(TDPointerOffer|TDLeft) || i==(TDPointerOffer|TDRight)) {
                    int side=i & ~TDPointerOffer;
                    if (!self->_peer[side]) { [self drop:link]; return; }
                    [self->_pending removeObject:link];
                    [self->_pointer[side] offer:link];
                    return;
                }
                if (i!=TDLeft && i!=TDRight) { [self drop:link]; return; }
                i=TDRouteSide(self->_sides,i);
                if (!i || self->_peer[i]) {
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
    [_invitation cancel]; _invitation=nil;
    _sessionSecret=nil; _receiverAddress=nil; _receiverSecret=nil; _hostCode=nil; _initiating=NO;
    [_pairService stop]; _pairService=nil;
    if (_listener) nw_listener_cancel(_listener);
    _listener = nil;
    for (nw_connection_t c in _pending) nw_connection_cancel(c);
    _pending = nil;
    for (int i=1;i<=2;i++) {
        if (_peer[i]) {
            // An explicit stop should free the Receiver immediately, without a reconnect loop.
            nw_connection_t closing=_peer[i];
            uint8_t end[TDHeaderSize]={TDEndDisplay,0,0,0,0};
            dispatch_data_t payload=dispatch_data_create(end,sizeof end,NULL,DISPATCH_DATA_DESTRUCTOR_DEFAULT);
            nw_connection_send(closing,payload,NW_CONNECTION_FINAL_MESSAGE_CONTEXT,true,^(nw_error_t error){
                if (error) nw_connection_cancel(closing);
            });
            Later(.7,^{ nw_connection_cancel(closing); });
        }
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
    _copy.hidden=YES;
    TDMenuState(_panel,NO,YES);
    _ready = 0;
    _preset.enabled=YES; _toggle.enabled=NO;
    _code.stringValue=@"Offline";
    _status.stringValue = reason ?: @"Stopped";
}

- (void)applicationWillTerminate:(NSNotification *)note { [self stop:@""]; }
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) Host *delegate = [Host new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
