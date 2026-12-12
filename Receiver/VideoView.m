#import "VideoView.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

#include "AnnexB.h"

// Core Media can keep a block alive after the sample itself has been released.
// Its last reader releases the retained network buffer, on any thread.
static void releaseInput(void *owner, void *memory, size_t length) {
    (void)memory;
    (void)length;
    CFRelease(owner);
}

static BOOL sameParameters(CMVideoFormatDescriptionRef format, const ParsedFrame *frame) {
    for (size_t i = 0; i < 2; ++i) {
        const uint8_t *parameter = NULL;
        size_t length = 0;
        if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
               format, i, &parameter, &length, NULL, NULL) != noErr ||
            length != frame->parameterLengths[i] ||
            memcmp(parameter, frame->parameters[i], length)) return NO;
    }
    return YES;
}

@implementation VideoView {
    AVSampleBufferDisplayLayer *_video;
    CMVideoFormatDescriptionRef _format;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.backgroundColor = NSColor.blackColor.CGColor;
        _video = [AVSampleBufferDisplayLayer layer];
        _video.videoGravity = AVLayerVideoGravityResizeAspect;
        _video.preventsDisplaySleepDuringVideoPlayback = YES;
        _video.frame = self.bounds;
        [self.layer addSublayer:_video];
    }
    return self;
}

- (void)layout {
    [super layout];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_video.superlayer != self.layer) {
        // AppKit may recreate the backing layer when the view changes windows.
        self.layer.backgroundColor = NSColor.blackColor.CGColor;
        [self.layer insertSublayer:_video atIndex:0];
    }
    _video.contentsScale = self.window ? self.window.backingScaleFactor : 1;
    _video.frame = self.bounds;
    [CATransaction commit];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    self.needsLayout = YES;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsLayout = YES;
}

- (void)dealloc {
    if (_format) CFRelease(_format);
}

- (void)discardFormat {
    if (_format) CFRelease(_format);
    _format = NULL;
}

- (void)reset {
    [_video flushAndRemoveImage];
    [self discardFormat];
}

- (BOOL)updateFormat:(ParsedFrame *)frame {
    if (_format && sameParameters(_format, frame)) return YES;
    CMVideoFormatDescriptionRef next = NULL;
    if (CMVideoFormatDescriptionCreateFromH264ParameterSets(
        NULL, 2, frame->parameters, frame->parameterLengths, 4, &next) != noErr) return NO;

    if (_format && CFEqual(_format, next)) {
        CFRelease(next);
    } else {
        if (_format) [_video flush];
        [self discardFormat];
        _format = next;
    }
    return YES;
}

- (BOOL)enqueueFrame:(NSData *)data keyframe:(BOOL)keyframe {
    const size_t length = data.length;
    if (!length || length > 16 * 1024 * 1024) return NO;
    // On the usual path, only the four-byte NAL prefixes need to change.
    // Preserve the input on IDRs so SPS/PPS remain valid through updateFormat.
    BOOL reuse = !keyframe && [data isKindOfClass:NSMutableData.class];
    uint8_t *bytes = reuse ? ((NSMutableData *)data).mutableBytes : malloc(length);
    if (!bytes) return NO;
    ParsedFrame frame;
    if (!convertFrame(reuse ? bytes : data.bytes, length, keyframe, bytes, &frame) ||
        (keyframe && ![self updateFormat:&frame])) {
        if (!reuse) free(bytes);
        return NO;
    }

    CMBlockBufferCustomBlockSource source = {0};
    if (reuse) {
        source.version = kCMBlockBufferCustomBlockSourceVersion;
        source.FreeBlock = releaseInput;
        source.refCon = (__bridge_retained void *)data;
    }
    CMBlockBufferRef block = NULL;
    if (CMBlockBufferCreateWithMemoryBlock(NULL, bytes, length, reuse ? NULL : kCFAllocatorMalloc,
                              reuse ? &source : NULL, 0, frame.bytesWritten, 0, &block) != noErr) {
        if (reuse) CFRelease(source.refCon);
        else free(bytes);
        return NO;
    }
    CMSampleTimingInfo timing = {kCMTimeInvalid, CMClockGetTime(CMClockGetHostTimeClock()),
                                 kCMTimeInvalid};
    CMSampleBufferRef sample = NULL;
    OSStatus status = CMSampleBufferCreateReady(NULL, block, _format, 1, 1, &timing,
                                                1, &frame.bytesWritten, &sample);
    CFRelease(block);
    if (status != noErr) return NO;

    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, true);
    if (!attachments || !CFArrayGetCount(attachments)) {
        CFRelease(sample);
        return NO;
    }
    CFMutableDictionaryRef flags = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
    CFDictionarySetValue(flags, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    if (!keyframe) CFDictionarySetValue(flags, kCMSampleAttachmentKey_NotSync, kCFBooleanTrue);
    [_video enqueueSampleBuffer:sample];
    CFRelease(sample);
    return YES;
}

- (void)pushFrame:(NSData *)annexB keyframe:(BOOL)keyframe {
    // Dropping a reference frame invalidates every dependent frame until
    // the host's next IDR. Keep the last good picture during recovery.
    if (_video.status == AVQueuedSampleBufferRenderingStatusFailed || !_video.readyForMoreMediaData) {
        [_video flush];
        [self discardFormat];
    }
    if (!_format && !keyframe) return;
    if (![self enqueueFrame:annexB keyframe:keyframe]) {
        [_video flush];
        [self discardFormat];
    }
}
@end
