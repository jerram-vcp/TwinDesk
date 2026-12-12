#import "Presentation.h"

static const NSApplicationPresentationOptions TDVideoOptions =
    NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar;

@implementation TDPresentation {
    NSView *_view;
    NSApplicationActivationPolicy _policy;
    NSApplicationPresentationOptions _options;
    BOOL _cursorHidden;
}
- (void)setCursorHidden:(BOOL)hidden {
    if (_cursorHidden==hidden) return;
    _cursorHidden=hidden;
    if (hidden) [NSCursor hide]; else [NSCursor unhide];
}
- (void)foreground:(NSNotification *)note {
    if (!_view.inFullScreenMode || !NSApp.active) return;
    // The app can receive its activation notification after entering full screen.
    // Let AppKit own the screen frame, including the strip normally reserved for menus.
    NSApp.presentationOptions=TDVideoOptions;
    [_view.window makeKeyAndOrderFront:nil];
    [self setCursorHidden:YES];
}
- (void)background:(NSNotification *)note {
    [self setCursorHidden:NO];
}
- (BOOL)show:(NSView *)view onScreen:(NSScreen *)screen {
    if (_view || !view || !screen) return NO;
    _policy=NSApp.activationPolicy;
    _options=NSApp.presentationOptions;
    // An LSUIElement accessory can leave the previous app's menu bar in front.
    // Become a regular foreground app only for the lifetime of the stream.
    if (_policy!=NSApplicationActivationPolicyRegular &&
        ![NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]) return NO;
    _view=view;
    [NSApp activateIgnoringOtherApps:YES];
    NSDictionary *options=@{NSFullScreenModeAllScreens:@NO,
                            NSFullScreenModeWindowLevel:@(NSNormalWindowLevel),
                            NSFullScreenModeApplicationPresentationOptions:@(TDVideoOptions)};
    if (![view enterFullScreenMode:screen withOptions:options] || !view.window) {
        [self close];
        return NO;
    }
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(foreground:) name:NSApplicationDidBecomeActiveNotification object:NSApp];
    [center addObserver:self selector:@selector(background:) name:NSApplicationWillResignActiveNotification object:NSApp];
    [view.window makeKeyAndOrderFront:nil];
    [self foreground:nil];
    return YES;
}
- (void)close {
    if (!_view) return;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self setCursorHidden:NO];
    if (_view.inFullScreenMode) [_view exitFullScreenModeWithOptions:nil];
    _view=nil;
    NSApp.presentationOptions=_options;
    if (NSApp.activationPolicy!=_policy) [NSApp setActivationPolicy:_policy];
}
@end
