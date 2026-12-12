#import <Cocoa/Cocoa.h>

// Main queue only. Owns one foreground presentation and restores menu-bar mode on exit.
@interface TDPresentation : NSObject
- (BOOL)show:(NSView *)view onScreen:(NSScreen *)screen;
- (void)close;
@end
