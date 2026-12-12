#import <Cocoa/Cocoa.h>

/// Call on the main thread with one complete Annex B access unit per frame.
@interface VideoView : NSView
/// Passing NSMutableData gives this view exclusive use of its contents.
/// Do not read, modify or recycle the buffer after handing it off.
- (void)pushFrame:(NSData *)annexB keyframe:(BOOL)keyframe;
/// Forget the previous stream and clear the displayed desktop on disconnect.
- (void)reset;
@end
