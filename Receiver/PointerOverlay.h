#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Main thread only. Coordinates are normalized to the top-left of the video.
@interface PointerOverlay : NSObject
- (instancetype)initWithView:(NSView *)view;
- (void)moveX:(uint16_t)x y:(uint16_t)y shape:(uint8_t)shape;
- (void)hide;
@end

NS_ASSUME_NONNULL_END
