#import "UI.h"
#import "Updater.h"
#import "Link.h"
#import "VideoView.h"
#import "Pointer.h"
#import "PointerOverlay.h"
#import <sys/sysctl.h>

@interface VideoWindow : NSWindow @end
@implementation VideoWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

@interface Receiver : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate>
@end
@implementation Receiver {
    NSWindow *_panel;
    VideoWindow *_full;
    VideoView *_video;
    NSTextField *_address, *_code, *_status;
    NSSegmentedControl *_side;
    NSButton *_toggle;
    nw_connection_t _conn, _cursor;
    NSButton *_fast;
    PointerOverlay *_overlay;
    double _lastPointer, _deferUpdatesUntil;
    NSUInteger _epoch, _frames;
    BOOL _playing, _active;
    int _retry;
    id _keyMonitor;
    id _activity;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    InstallMenu(@"TwinDesk Receiver");
    NSMenu *appMenu = [NSApp.mainMenu itemAtIndex:0].submenu;
    [appMenu insertItemWithTitle:@"Check for Updates…" action:@selector(checkForUpdates:) keyEquivalent:@"" atIndex:0].target = self;
    [appMenu insertItem:[NSMenuItem separatorItem] atIndex:1];
    _panel = Panel(@"Receiver",478,448);
    _panel.title = [@"TwinDesk Receiver " stringByAppendingString:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]];
    _panel.delegate = self;
    NSView *v = _panel.contentView;
    Action(v,@"Updates…",NSMakeRect(340,26,117,35),self,@selector(checkForUpdates:));
    NSView *card = Card(v,NSMakeRect(26,83,426,245));
    Label(card,@"This iMac",NSMakeRect(18,15,370,20),13,Subtle());
    _side = [NSSegmentedControl segmentedControlWithLabels:@[@"Left   ·   2013",@"Right   ·   2017"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:nil];
    _side.frame = NSMakeRect(15,37,396,33);
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    char model[128]={0};
    size_t size=sizeof(model);
    sysctlbyname("hw.model",model,&size,NULL,0);
    _side.selectedSegment = [prefs objectForKey:@"right"] ? [prefs boolForKey:@"right"] :
        !strcmp(model,"iMac18,3") || !strcmp(model,"iMacPro1,1");
    [card addSubview:_side];
    Label(card,@"Pairing code from TwinDesk Host",NSMakeRect(18,85,388,21),13,Subtle());
    _code = Field(card,@"XXXX-XXXX-XXXX-XXXX",NSMakeRect(16,108,394,31));
    _code.font = [NSFont monospacedSystemFontOfSize:18 weight:NSFontWeightMedium];
    Label(card,@"MacBook address   ·   optional",NSMakeRect(18,161,390,20),13,Subtle());
    _address = Field(card,@"Automatic on this network",NSMakeRect(16,184,394,30));
    _address.stringValue = [prefs stringForKey:@"host"] ?: @"";
    _code.delegate = _address.delegate = self;
    _status = Label(v,@"Press Esc on this iMac to exit full screen and return here for updates.",NSMakeRect(28,345,415,49),13,Subtle());
    _toggle = Action(v,@"Connect",NSMakeRect(312,392,145,35),self,@selector(toggle:));
    _toggle.keyEquivalent = @"\r";
    _fast=[NSButton checkboxWithTitle:@"Fast pointer" target:nil action:nil];
    _fast.frame=NSMakeRect(28,397,235,24);
    _fast.state=[prefs boolForKey:@"embeddedPointer"]?NSControlStateValueOff:NSControlStateValueOn;
    _fast.toolTip=@"Draw the pointer separately over Wi-Fi. Turn off for exact custom shapes or older Hosts.";
    [v addSubview:_fast];
    _panel.initialFirstResponder = _code;
    [_panel makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    TDScheduleUpdates(_panel, ^BOOL{ return self->_active || CACurrentMediaTime() < self->_deferUpdatesUntil; });
    _keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        if (e.keyCode == 53 && self->_active) {
            [self finish:@"Disconnected. Press Connect to resume."];
            return nil;
        }
        return e;
    }];
}
- (void)controlTextDidChange:(NSNotification *)note {
    _deferUpdatesUntil = CACurrentMediaTime() + 120;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    return item.action != @selector(checkForUpdates:) || !_playing;
}
- (void)checkForUpdates:(id)sender {
    if (_playing) return;
    [_panel makeKeyAndOrderFront:nil];
    TDShowUpdates(_panel, _active);
}
- (void)toggle:(id)sender {
    if (_panel.attachedSheet) return;
    if (_active) { [self finish:@"Connection cancelled."]; return; }
    if (!TDNormalize(_code.stringValue)) {
        _status.stringValue = @"Enter all 16 characters of the code on the MacBook. Dashes are optional.";
        [_code selectText:nil];
        return;
    }
    _address.stringValue = [_address.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    _active = YES;
    _retry = 0;
    _toggle.title = @"Cancel";
    _code.enabled = _address.enabled = _side.enabled = _fast.enabled = NO;
    [self connect];
}
- (void)connect {
    NSString *host = _address.stringValue;
    _status.stringValue = _retry ? @"Reconnecting to the MacBook…" : @"Connecting to TwinDesk Host…";
    nw_endpoint_t endpoint = host.length ? nw_endpoint_create_host(host.UTF8String,TD_PORT) :
        nw_endpoint_create_bonjour_service("TwinDesk","_twindesk._tcp","local.");
    if (!endpoint) { [self finish:@"Check the MacBook address and try again."]; return; }
    _conn = nw_connection_create(endpoint,TDParameters(_code.stringValue));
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
    uint8_t side = _side.selectedSegment==0 ? TDLeft : TDRight;
    TDByte(_conn,side);
    TDRead(_conn,1,^(NSData *data) {
        if (epoch!=self->_epoch) return;
        if (!data) { [self lost:@"Host did not accept the connection. Check the code."]; return; }
        if (*(const uint8_t *)data.bytes!=side) {
            [self lost:@"This side is off or in use. Check the selected iMac on Host."];
            return;
        }
        self->_status.stringValue = @"Connected. Waiting for the first frame…";
        [self readHeader:epoch];
    });
}
- (void)readHeader:(NSUInteger)epoch {
    TDRead(_conn,TDHeaderSize,^(NSData *data) {
        if (epoch!=self->_epoch) return;
        uint32_t n = data ? TDLength(data.bytes) : 0;
        if (!n) { [self lost:@"The stream ended. Check that Host is running."]; return; }
        BOOL key = *(const uint8_t *)data.bytes;
        TDRead(self->_conn,n,^(NSData *frame) {
            if (epoch!=self->_epoch) return;
            if (!frame) { [self lost:@"Connection lost. Check the MacBook."]; return; }
            if (!self->_frames && !key) { [self lost:@"Stream missing its first keyframe."]; return; }
            if (!self->_frames++) {
                [self showVideo];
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
- (void)showVideo {
    _playing = YES;
    _retry = 0;
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    [prefs setBool:_side.selectedSegment==1 forKey:@"right"];
    [prefs setBool:_fast.state==NSControlStateValueOff forKey:@"embeddedPointer"];
    [prefs setObject:_address.stringValue forKey:@"host"];
    NSScreen *screen = _panel.screen ?: NSScreen.mainScreen;
    _full = [[VideoWindow alloc] initWithContentRect:screen.frame styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    _full.releasedWhenClosed = NO;
    _full.backgroundColor = NSColor.blackColor;
    _video = [[VideoView alloc] initWithFrame:NSMakeRect(0,0,screen.frame.size.width,screen.frame.size.height)];
    _full.contentView = _video;
    [_panel orderOut:nil];
    NSApp.presentationOptions = NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar;
    [_full setFrame:screen.frame display:YES];
    [_full makeKeyAndOrderFront:nil];
    [NSCursor hide];
    _activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated |
        NSActivityIdleDisplaySleepDisabled reason:@"Viewing a TwinDesk display"];
}
- (void)closeVideo {
    if (!_playing) return;
    _playing = NO;
    [NSCursor unhide];
    NSApp.presentationOptions = NSApplicationPresentationDefault;
    if (_activity) [NSProcessInfo.processInfo endActivity:_activity];
    _activity = nil;
    [_video reset];
    [_full orderOut:nil];
    _full = nil;
    _video = nil;
    [_panel makeKeyAndOrderFront:nil];
}
// Cursor updates travel separately so queued pictures cannot block motion.
// Use only an authenticated, paired video session. Older Host versions
// reject the second connection, leaving the original embedded cursor intact.
- (void)openPointer {
    NSString *host=_address.stringValue;
    nw_endpoint_t endpoint=host.length ? nw_endpoint_create_host(host.UTF8String,TD_PORT) :
        nw_endpoint_create_bonjour_service("TwinDesk","_twindesk._tcp","local.");
    if (!endpoint) return;
    _cursor=nw_connection_create(endpoint,TDParameters(_code.stringValue));
    if (!_cursor) return;
    _overlay=[[PointerOverlay alloc] initWithView:_video];
    _lastPointer=0;
    nw_connection_set_queue(_cursor,dispatch_get_main_queue());
    __weak nw_connection_t weak=_cursor;
    nw_connection_set_state_changed_handler(_cursor,^(nw_connection_state_t state, nw_error_t error){
        nw_connection_t c=weak;
        if (!c || c!=self->_cursor) return;
        if (state==nw_connection_state_ready) {
            TDByte(c,TDPointerOffer|(self->_side.selectedSegment==0 ? TDLeft:TDRight));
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
        _status.stringValue = @"Connection interrupted. Retrying…";
        NSUInteger epoch = _epoch;
        Later(2, ^{ if (epoch==self->_epoch) [self connect]; });
    } else [self finish:reason];
}
- (void)finish:(NSString *)message {
    [self disconnect];
    _active = NO;
    _deferUpdatesUntil = CACurrentMediaTime() + 120;
    _toggle.title = @"Connect";
    _code.enabled = _address.enabled = _side.enabled = _fast.enabled = YES;
    _status.stringValue = message;
}
- (void)windowWillClose:(NSNotification *)note { if (note.object==_panel) [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)note {
    [self disconnect];
    if (_keyMonitor) [NSEvent removeMonitor:_keyMonitor];
}
@end
int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) Receiver *delegate = [Receiver new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
