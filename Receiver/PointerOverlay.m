#import "PointerOverlay.h"
#import <QuartzCore/QuartzCore.h>

static NSCursor *PointerCursor(uint8_t shape) {
    switch (shape) {
        case 1: return NSCursor.IBeamCursor;
        case 2: return NSCursor.pointingHandCursor;
        case 3: return NSCursor.crosshairCursor;
        case 4: return NSCursor.openHandCursor;
        case 5: return NSCursor.closedHandCursor;
        case 6: return NSCursor.resizeLeftRightCursor;
        case 7: return NSCursor.resizeUpDownCursor;
        default: return NSCursor.arrowCursor;
    }
}

@implementation PointerOverlay {
    __weak NSView *_view;
    CALayer *_viewport, *_pointer;
    CGFloat _scale;
    uint8_t _shape;
    NSPoint _hotSpot;
}

- (instancetype)initWithView:(NSView *)view {
    if ((self = [super init])) {
        _view = view;
        _viewport = [CALayer layer];
        _viewport.masksToBounds = YES;
        _viewport.zPosition = 1;
        _pointer = [CALayer layer];
        _pointer.anchorPoint = CGPointZero;
        [_viewport addSublayer:_pointer];
    }
    return self;
}

- (void)moveX:(uint16_t)x y:(uint16_t)y shape:(uint8_t)shape {
    NSView *view = _view;
    CALayer *parent = view.layer;
    CGRect bounds = parent.bounds;
    if (!parent || CGRectIsEmpty(bounds)) { [self hide]; return; }
    CGFloat scale = view.window.backingScaleFactor ?: 1;
    // Match AVLayerVideoGravityResizeAspect and clip at the image edges.
    CGFloat unit = MIN(bounds.size.width / 16.0, bounds.size.height / 9.0);
    CGFloat width = unit * 16, height = unit * 9;
    CGRect frame = CGRectMake(CGRectGetMidX(bounds) - width * 0.5,
                              CGRectGetMidY(bounds) - height * 0.5, width, height);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_viewport.superlayer != parent) [parent addSublayer:_viewport];
    if (!CGRectEqualToRect(_viewport.frame, frame)) _viewport.frame = frame;
    if (_shape != shape || _scale != scale) {
        NSCursor *cursor = PointerCursor(shape);
        NSImage *image = cursor.image;
        _scale = scale;
        _shape = shape;
        _hotSpot = cursor.hotSpot;
        _viewport.contentsScale = scale;
        _pointer.contentsScale = [image recommendedLayerContentsScale:scale];
        _pointer.contents = [image layerContentsForContentsScale:_pointer.contentsScale];
        _pointer.bounds = CGRectMake(0, 0, image.size.width, image.size.height);
    }
    // NSCursor hotspots are measured from the top left. VideoView is unflipped.
    // Snap to physical pixels after offsetting by the hotspot in AppKit points.
    CGFloat px = MIN(x * width / UINT16_MAX, width - 1.0 / scale);
    CGFloat py = MIN(y * height / UINT16_MAX, height - 1.0 / scale);
    CGFloat left = frame.origin.x + px - _hotSpot.x;
    CGFloat bottom = CGRectGetMaxY(frame) - py + _hotSpot.y - _pointer.bounds.size.height;
    _pointer.position = CGPointMake(round(left * scale) / scale - frame.origin.x,
                                    round(bottom * scale) / scale - frame.origin.y);
    [CATransaction commit];
}

- (void)hide {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_viewport removeFromSuperlayer];
    [CATransaction commit];
}

- (void)dealloc {
    [_viewport removeFromSuperlayer];
}

@end
