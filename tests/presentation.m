// Real AppKit transitions with a transparent video view, no stream, settings or capture.
#import "Presentation.h"
#import "VideoView.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>

@interface TestVideo : VideoView @end
@implementation TestVideo
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    self.window.alphaValue=0.01;
    self.window.ignoresMouseEvents=YES;
}
@end

@interface CannotEnter : NSView @end
@implementation CannotEnter
- (BOOL)enterFullScreenMode:(NSScreen *)screen withOptions:(NSDictionary *)options { return NO; }
@end

static void after(double seconds,dispatch_block_t task) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(seconds*NSEC_PER_SEC)),dispatch_get_main_queue(),task);
}
@interface Probe : NSObject <NSApplicationDelegate>
@property(strong) TDPresentation *playback;
@property(strong) NSScreen *screen;
@property(strong) TestVideo *view;
@property NSApplicationPresentationOptions original;
@property int passes;
@end
@implementation Probe
- (void)require:(BOOL)condition reason:(const char *)message {
    if (!condition) { [self.playback close]; fprintf(stderr,"Failed: %s\n",message); exit(1); }
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    // The primary display carries the system menu. Prefer it over the key window's display.
    _screen=NSScreen.screens.firstObject;
    _original=NSApp.presentationOptions;
    _playback=[TDPresentation new];
    [self require:NSApp.activationPolicy==NSApplicationActivationPolicyAccessory reason:"menu bar launch"];
    [self require:![_playback show:[CannotEnter new] onScreen:_screen] reason:"failed entry"];
    [self restored];
    after(0.1,^{ [self start]; });
    after(6,^{ [self require:NO reason:"timeout"]; });
}
- (void)restored {
    [self require:NSApp.activationPolicy==NSApplicationActivationPolicyAccessory reason:"return to menu bar"];
    [self require:NSApp.presentationOptions==_original reason:"restore previous presentation"];
    [self require:!_view.inFullScreenMode reason:"leave full screen"];
}
- (void)start {
    _view=[[TestVideo alloc] initWithFrame:NSMakeRect(0,0,NSWidth(_screen.frame),NSHeight(_screen.frame))];
    [self require:[_playback show:_view onScreen:_screen] reason:"enter AppKit full screen"];
    [self require:![_playback show:_view onScreen:_screen] reason:"duplicate start"];
    after(.3,^{ [self check]; });
}
- (void)check {
    NSApplicationPresentationOptions masks=NSApplicationPresentationHideDock|NSApplicationPresentationHideMenuBar;
    NSApplicationPresentationOptions forbidden=NSApplicationPresentationDisableProcessSwitching|NSApplicationPresentationDisableForceQuit;
    NSWindow *win=_view.window;
    printf("active %d, key %d, native fullscreen %d, frame %.0fx%.0f of %.0fx%.0f, system options %lu, requested %lu\n",
           NSApp.active,win.keyWindow,_view.inFullScreenMode,NSWidth(win.frame),NSHeight(win.frame),
           NSWidth(_screen.frame),NSHeight(_screen.frame),(unsigned long)NSApp.currentSystemPresentationOptions,(unsigned long)NSApp.presentationOptions);
    [self require:NSApp.activationPolicy==NSApplicationActivationPolicyRegular && NSApp.active reason:"foreground during playback"];
    [self require:_view.inFullScreenMode && win.keyWindow && win.visible reason:"active video window"];
    [self require:(NSApp.currentSystemPresentationOptions&masks)==masks reason:"effective system menu and Dock hiding"];
    [self require:![NSMenu menuBarVisible] reason:"local menu bar is still visible"];
    [self require:!(NSApp.presentationOptions&forbidden) reason:"normal switching and Force Quit"];
    NSRect expected=_screen.frame;
    if (@available(macOS 12.0,*)) {
        // A notched MacBook can reserve its camera strip, unlike either iMac.
        if (NSHeight(win.frame)<NSHeight(expected)) expected.size.height-=_screen.safeAreaInsets.top;
    }
    [self require:NSEqualRects(win.frame,expected) reason:"full monitor bounds"];
    [_view layoutSubtreeIfNeeded];
    NSRect content=[win convertRectToScreen:[_view convertRect:_view.bounds toView:nil]];
    [self require:NSEqualRects(content,expected) reason:"no top inset in video content"];
    AVSampleBufferDisplayLayer *layer=(AVSampleBufferDisplayLayer *)_view.layer.sublayers.firstObject;
    [self require:[layer isKindOfClass:AVSampleBufferDisplayLayer.class] && CGRectEqualToRect(layer.frame,_view.bounds) reason:"decoder layer fills the view"];
    [_playback close]; [_playback close];
    [self restored];
    _view=nil;
    ++_passes;
    after(.2,^{
        [self restored];
        [self require:(NSApp.currentSystemPresentationOptions&masks)==(self.original&masks) reason:"restore system menu and Dock"];
        if (self.passes<2) { [self start]; return; }
        puts("Full screen, entry failure recovery, menu restoration, reconnect and video layer bounds passed.");
        [NSApp terminate:nil];
    });
}
@end
int main(void) {
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) Probe *delegate=[Probe new];
        app.delegate=delegate;
        [app run];
    }
    return 0;
}
