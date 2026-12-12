#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// One-shot capture for one display. Keep it alive until stop. Callbacks arrive
/// on its own serial background queue. The frame is one complete Annex B access
/// unit, with a four-byte prefix per NAL and parameter sets on every keyframe.
@interface Capture : NSObject
- (instancetype)initWithDisplay:(CGDirectDisplayID)display
                            fps:(int)fps
                          width:(int)width
                         height:(int)height
                        bitrate:(int)bitsPerSecond
                          frame:(void (^)(NSData *data, BOOL keyframe))frame
                          error:(void (^)(NSString *message))error;
- (instancetype)init NS_UNAVAILABLE;
- (void)start;
/// All controls are asynchronous and serialized with capture callbacks.
- (void)setBitrate:(int)bitsPerSecond;
/// Pause prevents new submissions. A frame already encoding can still arrive.
- (void)setPaused:(BOOL)paused;
/// Starts embedded. Call completion on main after ScreenCaptureKit applies
/// the change. Wait for it before requesting another change.
- (void)setEmbeddedCursor:(BOOL)enabled completion:(void (^)(BOOL success))completion;
/// Start with one credit. Delivering an access unit consumes one credit.
/// Return credits after acknowledgement or discard. Unused credits cap at five.
- (void)grantFrames:(unsigned)count;
/// Deferred while paused or out of credits. Request after discarding a frame.
- (void)requestKeyframe;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
