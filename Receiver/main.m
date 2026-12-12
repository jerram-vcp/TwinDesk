#import "UI.h"
#import "Updater.h"
#import "../Host/PairService.h"
#import "Invitation.h"
#import "Link.h"
#import "VideoView.h"
#import "Presentation.h"
#import "Pointer.h"
#import "PointerOverlay.h"
#import <sys/sysctl.h>

@interface Receiver : NSObject <TDMenuOwner>
@end
@implementation Receiver {
    NSWindow *_panel;
    TDPresentation *_presentation;
    VideoView *_video;
    NSTextField *_address, *_code, *_status;
    int _side;
    NSButton *_toggle;
    nw_connection_t _conn, _cursor;
    NSSwitch *_fast;
    TDPairService *_advertisement;
    TDInvitationService *_incoming;
    NSUInteger _offerGeneration;
    NSTextField *_device;
    NSString *_pairedAddress, *_secret;
    uint8_t _negotiatedSide;
    PointerOverlay *_overlay;
    double _lastPointer, _deferUpdatesUntil;
    NSUInteger _epoch, _frames;
    BOOL _playing, _active;
    int _retry;
    id _keyMonitor;
    id _activity;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _panel=Panel(@"Receiver",self);
    NSView *v=TDPage(_panel,0);
    NSView *box=Card(v,NSMakeRect(14,51,296,49));
    _code=Label(box,@"",NSMakeRect(10,6,276,38),27,nil);
    _code.font=[NSFont monospacedDigitSystemFontOfSize:27 weight:NSFontWeightSemibold];
    _code.alignment=NSTextAlignmentCenter;
    _code.accessibilityLabel=@"This iMac’s pairing code";
    _status=TDStatusLabel(v);
    _toggle=Action(v,@"New Code",NSMakeRect(169,151,143,33),self,@selector(renew:));
    NSView *settings=TDPage(_panel,1);
    NSView *options=Card(settings,NSMakeRect(14,49,296,88));
    _device=Label(options,@"",NSMakeRect(12,14,274,20),13,nil);
    _device.maximumNumberOfLines=1; _device.lineBreakMode=NSLineBreakByTruncatingMiddle;
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    char model[128]={0};
    size_t size=sizeof(model);
    sysctlbyname("hw.model",model,&size,NULL,0);
    _side=([prefs objectForKey:@"right"] ? [prefs boolForKey:@"right"] : strncmp(model,"iMac14,",7)!=0) ? TDRight:TDLeft;
    TDRule(options,44);
    Label(options,@"Fast pointer",NSMakeRect(12,58,129,21),13,nil);
    _fast=[[NSSwitch alloc] initWithFrame:NSMakeRect(241,53,44,28)];
    _fast.state=[prefs boolForKey:@"embeddedPointer"]?NSControlStateValueOff:NSControlStateValueOn;
    _fast.accessibilityLabel=@"Fast pointer";
    _fast.toolTip=@"Draw the pointer separately over Wi-Fi. Turn off for custom cursor shapes.";
    [options addSubview:_fast];
    Label(settings,@"MacBook address",NSMakeRect(16,154,136,21),13,nil);
    _address=Field(settings,@"Automatic",NSMakeRect(150,148,159,30));
    _address.accessibilityLabel=@"Optional MacBook address";
    Label(settings,@"Leave blank to find the MacBook by code.",NSMakeRect(16,182,295,21),12,Subtle());
    [self offer];
    TDPresent(_panel,0);
    TDScheduleUpdates(_panel, ^BOOL{ return self->_active || (self->_panel.visible && TDPage(self->_panel,0).hidden) || CACurrentMediaTime() < self->_deferUpdatesUntil; });
    _keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        if (e.keyCode == 53 && self->_active && !self->_panel.attachedSheet) {
            [self finish:@"Enter this code on the MacBook."];
            return nil;
        }
        return e;
    }];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (!_playing) TDPresent(_panel,0);
    return NO;
}
- (void)checkForUpdates:(id)sender {
    if (_playing) return;
    TDPresent(_panel,0); TDShowUpdates(_panel,_active);
}
- (void)withdraw {
    _offerGeneration++;
    [_advertisement stop]; _advertisement=nil;
    [_incoming stop]; _incoming=nil;
}
- (void)offer {
    [self withdraw];
    _code.stringValue=@"…";
    _status.stringValue=@"Enter this code on your MacBook.";
    _toggle.title=@"New Code";
    TDMenuState(_panel,NO,YES);
    NSString *digits=TDSixDigits(), *credential=TDNewCode();
    NSUInteger epoch=_offerGeneration;
    _advertisement=[[TDPairService alloc] initReceiverWithCode:digits secret:credential];
    __weak Receiver *weak=self;
    _incoming=[[TDInvitationService alloc] initWithSecret:credential invitation:^(NSString *address, NSString *secret, NSInteger side){
        Receiver *receiver=weak;
        if (!receiver || receiver->_offerGeneration!=epoch || receiver->_active) return;
        if (receiver->_panel.attachedSheet) { [receiver offer]; return; }
        [receiver beginWithAddress:address secret:secret side:side];
    }];
    [_incoming start:^(BOOL ready) {
        Receiver *receiver=weak;
        if (!receiver || receiver->_offerGeneration!=epoch) return;
        if (!ready) {
            BOOL wasOffering=receiver->_advertisement.name.length>0;
            [receiver unavailable];
            if (wasOffering) Later(.5,^{ if (receiver->_offerGeneration==epoch+1) [receiver offer]; });
            return;
        }
        [receiver->_advertisement start:^(BOOL ok){
            Receiver *owner=weak;
            if (!owner || owner->_offerGeneration!=epoch) return;
            if (!ok) { [owner unavailable]; return; }
            owner->_code.stringValue=[NSString stringWithFormat:@"%@ %@",[digits substringToIndex:3],[digits substringFromIndex:3]];
            owner->_device.stringValue=owner->_advertisement.name ?: @"This iMac";
            owner->_device.toolTip=owner->_device.stringValue;
        }];
    }];
}
- (void)unavailable {
    [self withdraw];
    _code.stringValue=@"Offline";
    _status.stringValue=@"Allow Local Network access, then click New Code. You can also connect from this iMac.";
}
- (void)renew:(id)sender {
    if (_active) [self disconnectMenu:nil]; else [self offer];
}
- (void)pairByCode:(id)sender { if (!_playing) TDPresent(_panel,0); }
- (void)disconnectMenu:(id)sender { if (_active) [self finish:@"Enter this code on your MacBook."]; }
- (void)showLocation:(id)sender {
    if (_active) return;
    TDChooseLocation(_panel,_side,NO,NO,NO,@"Done",^(NSInteger side,BOOL both){
        self->_side=(int)side;
        [NSUserDefaults.standardUserDefaults setBool:side==TDRight forKey:@"right"];
    });
}
- (void)selectMachine:(NSMenuItem *)item {
    if (_active) return;
    TDAuthenticate(_panel,item.representedObject,_address.stringValue,^(NSString *address,NSString *secret){
        if (self->_active) return;
        TDChooseLocation(self->_panel,self->_side,NO,NO,NO,@"Connect",^(NSInteger side,BOOL both){
            if (!self->_active) [self beginWithAddress:address secret:secret side:side];
        });
    });
}
- (void)beginWithAddress:(NSString *)address secret:(NSString *)secret side:(NSInteger)side {
    [self withdraw];
    _active=YES; _retry=0;
    _side=(int)side; _pairedAddress=address; _secret=secret;
    _code.stringValue=@"Connecting…";
    _toggle.title=@"Disconnect";
    _address.enabled=_fast.enabled=NO;
    TDMenuState(_panel,YES,NO);
    TDPresent(_panel,0);
    [self connect];
}
- (void)connect {
    NSString *host = _pairedAddress;
    _status.stringValue = _retry ? @"Reconnecting to the MacBook…" : @"Connecting to TwinDesk Host…";
    nw_endpoint_t endpoint = host.length ? nw_endpoint_create_host(host.UTF8String,TD_PORT) : nil;
    if (!endpoint) { [self finish:@"Check the MacBook address and try again."]; return; }
    _conn = nw_connection_create(endpoint,TDParameters(_secret));
    if (!_conn) { [self finish:@"Cannot start the connection. Check the address."]; return; }
    _frames = 0;
    NSUInteger epoch = ++_epoch;
    nw_connection_set_queue(_conn,dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(_conn, ^(nw_connection_state_t state, nw_error_t error) {
        if (epoch!=self->_epoch) return;
        if (state==nw_connection_state_ready) {
            [self join:epoch];
        } else if (state==nw_connection_state_failed || state==nw_connection_state_cancelled) {
            [self lost:(error && nw_error_get_error_domain(error)==nw_error_domain_tls) ?
                @"Check the pairing code on the MacBook and reconnect." :
                @"Cannot reach Host. Check Local Network access, or enter the manual address from the MacBook."];
        }
    });
    nw_connection_start(_conn);
    Later(12, ^{
        if (epoch==self->_epoch && !self->_frames)
            [self lost:@"No picture yet. Check the code and try the manual address shown on the MacBook."];
    });
}
- (void)join:(NSUInteger)epoch {
    uint8_t side = (uint8_t)_side;
    TDByte(_conn,side);
    TDRead(_conn,1,^(NSData *data) {
        if (epoch!=self->_epoch) return;
        if (!data) { [self lost:@"Host did not accept the connection. Check the code."]; return; }
        uint8_t assigned=*(const uint8_t *)data.bytes;
        if (assigned!=TDLeft && assigned!=TDRight) {
            [self lost:@"That screen is already in use. Choose the other side or enable both displays on the MacBook."];
            return;
        }
        self->_negotiatedSide=assigned;
        self->_status.stringValue = @"Connected. Waiting for the first frame…";
        [self readHeader:epoch];
    });
}
- (void)readHeader:(NSUInteger)epoch {
    TDRead(_conn,TDHeaderSize,^(NSData *data) {
        if (epoch!=self->_epoch) return;
        const uint8_t end[TDHeaderSize]={TDEndDisplay,0,0,0,0};
        if (data.length==sizeof end && !memcmp(data.bytes,end,sizeof end)) {
            [self finish:@"Disconnected. Enter this code on a MacBook."];
            return;
        }
        uint32_t n = data ? TDLength(data.bytes) : 0;
        if (!n) { [self lost:@"The stream ended. Check that Host is running."]; return; }
        BOOL key = *(const uint8_t *)data.bytes;
        TDRead(self->_conn,n,^(NSData *frame) {
            if (epoch!=self->_epoch) return;
            if (!frame) { [self lost:@"Connection lost. Check the MacBook."]; return; }
            if (!self->_frames && !key) { [self lost:@"Stream missing its first keyframe."]; return; }
            if (!self->_frames++) {
                if (![self showVideo]) {
                    [self finish:@"Couldn’t open the MacBook in full screen. Return to the iMac desktop and reconnect."];
                    return;
                }
                [self watchdog:epoch];
                if (self->_fast.state==NSControlStateValueOn) [self openPointer];
            }
            [self->_video pushFrame:frame keyframe:key];
            TDByte(self->_conn,TDAck);
            [self readHeader:epoch];
        });
    });
}
- (void)watchdog:(NSUInteger)epoch {
    NSUInteger before = _frames;
    Later(7,^{
        if (epoch != self->_epoch) return;
        if (before==self->_frames) [self lost:@"Video paused. Check that the MacBook is awake."];
        else [self watchdog:epoch];
    });
}
- (BOOL)showVideo {
    NSScreen *screen=_panel.screen ?: NSScreen.mainScreen;
    if (!screen) return NO;
    [_panel orderOut:nil];
    _video=[[VideoView alloc] initWithFrame:NSMakeRect(0,0,NSWidth(screen.frame),NSHeight(screen.frame))];
    _presentation=[TDPresentation new];
    if (![_presentation show:_video onScreen:screen]) {
        _presentation=nil; _video=nil;
        return NO;
    }
    _playing=YES;
    _retry=0;
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    [prefs setBool:_negotiatedSide==TDRight forKey:@"right"];
    _side=_negotiatedSide;
    [prefs setBool:_fast.state==NSControlStateValueOff forKey:@"embeddedPointer"];
    TDRememberPairedHost(_pairedAddress,_secret);
    _address.stringValue=@"";
    _code.stringValue=@"";
    _activity=[NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated |
        NSActivityIdleDisplaySleepDisabled reason:@"Viewing a TwinDesk display"];
    return YES;
}
- (void)closeVideo {
    if (!_playing) return;
    _playing=NO;
    if (_activity) [NSProcessInfo.processInfo endActivity:_activity];
    _activity=nil;
    [_video reset];
    [_presentation close];
    _presentation=nil;
    _video=nil;
}
// Cursor updates travel separately so queued pictures cannot block motion.
// Use only an authenticated, paired video session. Older Host versions
// reject the second connection, leaving the original embedded cursor intact.
- (void)openPointer {
    NSString *host=_pairedAddress;
    nw_endpoint_t endpoint=host.length ? nw_endpoint_create_host(host.UTF8String,TD_PORT) : nil;
    if (!endpoint) return;
    _cursor=nw_connection_create(endpoint,TDParameters(_secret));
    if (!_cursor) return;
    _overlay=[[PointerOverlay alloc] initWithView:_video];
    _lastPointer=0;
    nw_connection_set_queue(_cursor,dispatch_get_main_queue());
    __weak nw_connection_t weak=_cursor;
    nw_connection_set_state_changed_handler(_cursor,^(nw_connection_state_t state, nw_error_t error){
        nw_connection_t c=weak;
        if (!c || c!=self->_cursor) return;
        if (state==nw_connection_state_ready) {
            TDByte(c,TDPointerOffer|self->_negotiatedSide);
            TDRead(c,TDTicketSize,^(NSData *ticket){
                if (self->_cursor!=c) return;
                if (!ticket || !self->_conn) { [self closePointer]; return; }
                uint8_t proof[1+TDTicketSize]={TDPointerBind};
                memcpy(proof+1,ticket.bytes,TDTicketSize);
                TDSend(self->_conn,[NSData dataWithBytes:proof length:sizeof(proof)]);
                [self readPointer:c];
            });
        } else if (state==nw_connection_state_failed || state==nw_connection_state_cancelled) {
            [self closePointer];
        }
    });
    nw_connection_start(_cursor);
    [self pointerWatchdog:_cursor delay:5.0];
}
- (void)readPointer:(nw_connection_t)c {
    TDRead(c,TDCursorBytes,^(NSData *frame){
        if (self->_cursor!=c) return;
        if (!frame || !TDPointerPacket(frame.bytes)) { [self closePointer]; return; }
        self->_lastPointer=CACurrentMediaTime();
        const uint8_t *p=frame.bytes;
        if (p[0]==TDHidden) [self->_overlay hide];
        else [self->_overlay moveX:TDCoord(p+1) y:TDCoord(p+3) shape:p[0]];
        TDByte(c,TDPointerAck);
        [self readPointer:c];
    });
}
- (void)pointerWatchdog:(nw_connection_t)c delay:(double)delay {
    Later(delay,^{
        if (self->_cursor!=c) return;
        if (!self->_lastPointer || CACurrentMediaTime()-self->_lastPointer>2.6) [self closePointer];
        else [self pointerWatchdog:c delay:1.0];
    });
}
- (void)closePointer {
    if (_cursor) nw_connection_cancel(_cursor);
    _cursor=nil;
    [_overlay hide];
    _overlay=nil;
}
- (void)disconnect {
    ++_epoch;
    [self closePointer];
    if (_conn) nw_connection_cancel(_conn);
    _conn = nil;
    [self closeVideo];
}
- (void)lost:(NSString *)reason {
    if ((_playing || _retry) && _retry<4) {
        _retry++;
        [self disconnect];
        _code.stringValue=@"Reconnecting…";
        _status.stringValue = @"Connection interrupted. Retrying…";
        TDPresent(_panel,0);
        NSUInteger epoch = _epoch;
        Later(2, ^{ if (epoch==self->_epoch) [self connect]; });
    } else [self finish:reason];
}
- (void)finish:(NSString *)message {
    [self disconnect];
    _active=NO; _pairedAddress=nil; _secret=nil;
    _deferUpdatesUntil=CACurrentMediaTime()+120;
    _address.enabled=_fast.enabled=YES;
    [self offer]; _status.stringValue=message;
    TDPresent(_panel,0);
}
- (void)applicationWillTerminate:(NSNotification *)note {
    [self withdraw];
    [self disconnect];
    if (_keyMonitor) [NSEvent removeMonitor:_keyMonitor];
}
@end
int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) Receiver *delegate = [Receiver new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
