#import "Capture.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <VideoToolbox/VideoToolbox.h>

enum { MaxCredits = 5 };

static uint32_t ReadLength(const uint8_t *src, int bytes) {
    uint32_t value = 0;
    for (int i = 0; i < bytes; ++i) value = (value << 8) | src[i];
    return value;
}

// VideoToolbox emits length-prefixed NALs. Inspect the NAL types, rather than
// assuming that a requested keyframe actually came out as an IDR picture.
static NSData *AnnexB(CMSampleBufferRef sample, BOOL *keyframe) {
    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
    if (!format || !block) return nil;
    size_t sets = 0;
    int lengthBytes = 0;
    if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, 0, NULL, NULL,
            &sets, &lengthBytes) || lengthBytes < 1 || lengthBytes > 4) return nil;
    size_t length = CMBlockBufferGetDataLength(block);
    if (!length) return nil;
    char *base = NULL;
    size_t contiguous = 0;
    // Read the encoder's memory directly while sample is alive. Only flatten
    // a fragmented block. Never rewrite the encoder's shared AVCC bytes.
    __attribute__((objc_precise_lifetime)) NSMutableData *scratch = nil;
    if (CMBlockBufferGetDataPointer(block, 0, &contiguous, NULL, &base) ||
        !base || contiguous < length) {
        scratch = [NSMutableData dataWithLength:length];
        base = scratch.mutableBytes;
        if (CMBlockBufferCopyDataBytes(block, 0, length, base)) return nil;
    }
    const uint8_t *src = (const uint8_t *)base;
    static const uint8_t prefix[] = {0, 0, 0, 1};
    // Walk headers first to detect IDR, then copy each payload only once,
    // after any required SPS/PPS. The second pass uses the validated lengths.
    *keyframe = NO;
    size_t outputBytes = length;
    for (size_t offset = 0; offset < length;) {
        if (length - offset < (size_t)lengthBytes) return nil;
        uint32_t size = ReadLength(src + offset, lengthBytes);
        offset += (size_t)lengthBytes;
        if (!size || size > length - offset) return nil;
        if ((src[offset] & 31) == 5) *keyframe = YES;
        outputBytes += sizeof(prefix) - (size_t)lengthBytes;
        offset += size;
    }
    NSMutableData *result = [NSMutableData dataWithCapacity:outputBytes + (*keyframe ? 128 : 0)];
    for (size_t i = 0; *keyframe && i < sets; i++) {
        const uint8_t *set = NULL;
        size_t size = 0;
        if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, i, &set, &size,
                NULL, NULL) || !set || !size) return nil;
        [result appendBytes:prefix length:sizeof(prefix)];
        [result appendBytes:set length:size];
    }
    for (size_t offset = 0; offset < length;) {
        uint32_t size = ReadLength(src + offset, lengthBytes);
        offset += (size_t)lengthBytes;
        [result appendBytes:prefix length:sizeof(prefix)];
        [result appendBytes:src + offset length:size];
        offset += size;
    }
    return result;
}

@interface Capture () <SCStreamOutput, SCStreamDelegate>
@end

@implementation Capture {
    dispatch_queue_t _queue;
    CGDirectDisplayID _display;
    int _fps, _width, _height, _bitrate;
    void (^_frame)(NSData *, BOOL);
    void (^_error)(NSString *);
    BOOL _started, _stopped, _running;
    SCStream *_stream;
    SCContentFilter *_filter;
    VTCompressionSessionRef _encoder;
    dispatch_source_t _heartbeat;
    CVPixelBufferRef _latest;
    BOOL _force, _dirty, _busy, _paused, _delivered, _lowLatency;
    BOOL _embeddedCursor, _changingCursor, _awaitingSurface, _discardPending;
    unsigned _credits;
    uint64_t _ticket, _cursorRevision;
    double _lastSubmit, _lastKeyRequest;
}

- (instancetype)initWithDisplay:(CGDirectDisplayID)display
                            fps:(int)fps
                          width:(int)width
                         height:(int)height
                        bitrate:(int)bitsPerSecond
                          frame:(void (^)(NSData *, BOOL))frame
                          error:(void (^)(NSString *))error {
    if ((self = [super init])) {
        _display = display;
        _fps = MAX(1, MIN(60, fps));
        _width = width;
        _height = height;
        _bitrate = bitsPerSecond;
        _credits = 1;
        _embeddedCursor = YES;
        _frame = [frame copy];
        _error = [error copy];
        _force = YES;
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
        _queue = dispatch_queue_create("TwinDesk.capture", dispatch_queue_attr_make_with_autorelease_frequency(
            attr, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM));
    }
    return self;
}

- (void)start {
    dispatch_async(_queue, ^{
        if (self->_started || self->_stopped) return;
        self->_started = YES;
        [self findDisplay:12];
    });
}

// CoreGraphics registration may precede visibility in ScreenCaptureKit.
// Never fall back to the laptop panel or an arbitrary display.
- (void)findDisplay:(int)remaining {
    if (_stopped) return;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(self->_queue, ^{
            if (self->_stopped) return;
            if (error) {
                [self fail:[NSString stringWithFormat:@"Screen recording failed. %@",
                            error.localizedDescription]];
                return;
            }
            for (SCDisplay *display in content.displays) {
                if (display.displayID == self->_display) {
                    [self openDisplay:display];
                    return;
                }
            }
            if (!remaining) {
                [self fail:@"ScreenCaptureKit could not find the new display. Try starting again."];
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), self->_queue, ^{
                [self findDisplay:remaining - 1];
            });
        });
    }];
}

- (void)closeEncoder {
    if (!_encoder) return;
    VTCompressionSessionInvalidate(_encoder);
    CFRelease(_encoder);
    _encoder = NULL;
}

- (OSStatus)prepareEncoder:(BOOL)lowLatency {
    NSMutableDictionary *spec = [NSMutableDictionary dictionary];
    spec[(__bridge NSString *)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder] = @YES;
    if (lowLatency) {
        spec[(__bridge NSString *)kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = @YES;
    }
    OSStatus status = VTCompressionSessionCreate(NULL, _width, _height, kCMVideoCodecType_H264,
        (__bridge CFDictionaryRef)spec, NULL, NULL, NULL, NULL, &_encoder);
    if (status) return status;
    _lowLatency = lowLatency;
    if (!lowLatency) {
        status = VTSessionSetProperty(_encoder, kVTCompressionPropertyKey_AllowFrameReordering,
                                      kCFBooleanFalse);
        if (status) return status;
        VTSessionSetProperty(_encoder, kVTCompressionPropertyKey_ProfileLevel,
                             kVTProfileLevel_H264_High_AutoLevel);
    } else {
        // Apple's conferencing mode already forbids lookahead and B-frames.
        // Prefer asynchronous output without letting VT build a frame queue.
        VTSessionSetProperty(_encoder, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality,
                             kCFBooleanTrue);
        VTSessionSetProperty(_encoder, kVTCompressionPropertyKey_MaxFrameDelayCount,
                             (__bridge CFNumberRef)@1);
    }
    status = VTSessionSetProperty(_encoder, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
    if (status) return status;
    VTSessionSetProperty(_encoder, kVTCompressionPropertyKey_ExpectedFrameRate,
                         (__bridge CFNumberRef)@(_fps));
    status = VTSessionSetProperty(_encoder, kVTCompressionPropertyKey_AverageBitRate,
                                  (__bridge CFNumberRef)@(_bitrate));
    if (status) return status;
    return VTCompressionSessionPrepareToEncodeFrames(_encoder);
}

- (SCStreamConfiguration *)configurationWithCursor:(BOOL)enabled {
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    config.width = (size_t)_width;
    config.height = (size_t)_height;
    config.showsCursor = enabled;
    config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    config.colorSpaceName = kCGColorSpaceSRGB;
    config.minimumFrameInterval = CMTimeMake(1, _fps);
    config.queueDepth = 3;
    return config;
}

- (void)openDisplay:(SCDisplay *)display {
    OSStatus status = [self prepareEncoder:YES];
    if (status) {
        // Drivers can reject low-latency settings at preparation time.
        [self closeEncoder];
        status = [self prepareEncoder:NO];
    }
    if (status) {
        [self fail:[NSString stringWithFormat:@"Cannot prepare the H.264 encoder (%d).", (int)status]];
        return;
    }
    _filter = [[SCContentFilter alloc] initWithDisplay:display excludingApplications:@[] exceptingWindows:@[]];
    SCStreamConfiguration *config = [self configurationWithCursor:_embeddedCursor];
    SCStream *stream = [[SCStream alloc] initWithFilter:_filter configuration:config delegate:self];
    NSError *error = nil;
    if (![stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:_queue error:&error]) {
        [self fail:error.localizedDescription ?: @"Cannot add the display capture output."];
        return;
    }
    _stream = stream;
    [stream startCaptureWithCompletionHandler:^(NSError *startError) {
        dispatch_async(self->_queue, ^{
            // Stop can arrive while startCapture is still in flight.
            if (self->_stopped) {
                if (!startError) [stream stopCaptureWithCompletionHandler:nil];
            } else if (startError) {
                [self fail:startError.localizedDescription];
            } else {
                self->_running = YES;
                [self scheduleHeartbeat];
            }
        });
    }];
}

- (void)scheduleHeartbeat {
    // An unchanged screen may produce no new buffers. Keep one surface for
    // late joiners and periodically submit it, using a fresh host timestamp.
    _heartbeat = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_heartbeat, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                              NSEC_PER_SEC, 50 * NSEC_PER_MSEC);
    __weak Capture *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), _queue, ^{
        Capture *capture = weak;
        if (capture && !capture->_stopped && !capture->_paused && !capture->_delivered) {
            [capture fail:@"No frames from the virtual display. Check Screen Recording access and restart sharing."];
        }
    });
    dispatch_source_set_event_handler(_heartbeat, ^{
        Capture *capture = weak;
        if (!capture || capture->_stopped) return;
        if (capture->_busy && CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())) -
                capture->_lastSubmit >= 0.8) {
            // A driver that buffered our only input must not wait forever for
            // a second one. Normal asynchronous output never takes this path.
            VTCompressionSessionCompleteFrames(capture->_encoder, kCMTimeInvalid);
        }
        [capture encodeLatest];
    });
    dispatch_resume(_heartbeat);
}

- (void)setBitrate:(int)bitsPerSecond {
    dispatch_async(_queue, ^{
        if (self->_stopped || bitsPerSecond <= 0 || bitsPerSecond == self->_bitrate) return;
        // An encoder that rejects live rate updates can continue at the old rate.
        if (self->_encoder && VTSessionSetProperty(self->_encoder,
                kVTCompressionPropertyKey_AverageBitRate, (__bridge CFNumberRef)@(bitsPerSecond))) return;
        self->_bitrate = bitsPerSecond;
    });
}

- (void)setPaused:(BOOL)paused {
    dispatch_async(_queue, ^{
        if (self->_stopped || self->_paused == paused) return;
        self->_paused = paused;
        if (!paused) [self encodeLatest];
    });
}

- (void)setEmbeddedCursor:(BOOL)enabled completion:(void (^)(BOOL))completion {
    dispatch_async(_queue, ^{
        if (self->_stopped || !self->_running || self->_changingCursor) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
            return;
        }
        if (enabled == self->_embeddedCursor) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(YES); });
            return;
        }
        // Send a new configuration so a rejected update leaves the old one intact.
        self->_changingCursor = YES;
        [self->_stream updateConfiguration:[self configurationWithCursor:enabled]
                         completionHandler:^(NSError *error) {
            dispatch_async(self->_queue, ^{
                self->_changingCursor = NO;
                BOOL changed = !self->_stopped && !error;
                if (changed) {
                    self->_embeddedCursor = enabled;
                    self->_discardPending = self->_busy;
                    self->_force = YES;
                    [self waitForCursorSurface];
                }
                dispatch_async(dispatch_get_main_queue(), ^{ completion(changed); });
                if (!changed) [self encodeLatest];
            });
        }];
    });
}

- (void)waitForCursorSurface {
    // The previous surface can contain a baked-in pointer. Wait for the
    // stream's next update. On an idle desktop request a fresh surface once.
    _awaitingSurface = YES;
    uint64_t revision = ++_cursorRevision;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), _queue, ^{
        if (self->_stopped || !self->_awaitingSurface || revision != self->_cursorRevision) return;
        [SCScreenshotManager captureSampleBufferWithFilter:self->_filter
            configuration:[self configurationWithCursor:self->_embeddedCursor]
            completionHandler:^(CMSampleBufferRef sample, NSError *error) {
                if (error || !sample || !CMSampleBufferDataIsReady(sample)) return;
                CVPixelBufferRef pixel = CVPixelBufferRetain(CMSampleBufferGetImageBuffer(sample));
                if (!pixel) return;
                dispatch_async(self->_queue, ^{
                    if (!self->_stopped && self->_awaitingSurface && revision == self->_cursorRevision &&
                        CVPixelBufferGetWidth(pixel) == (size_t)self->_width &&
                        CVPixelBufferGetHeight(pixel) == (size_t)self->_height &&
                        CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
                        [self updateSurface:pixel];
                    }
                    CVPixelBufferRelease(pixel);
                });
            }];
    });
    // Even if the one-shot capture fails, don't stall an idle connection.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), _queue, ^{
        if (self->_stopped || !self->_awaitingSurface || revision != self->_cursorRevision) return;
        self->_awaitingSurface = NO;
        [self encodeLatest];
    });
}

- (void)grantFrames:(unsigned)count {
    dispatch_async(_queue, ^{
        if (self->_stopped || count == 0) return;
        self->_credits += MIN(count, MaxCredits - self->_credits);
        [self encodeLatest];
    });
}

- (void)requestKeyframe {
    dispatch_async(_queue, ^{
        if (self->_stopped) return;
        self->_force = YES;
        [self encodeLatest];
    });
}

- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample
        ofType:(SCStreamOutputType)type {
    if (_stopped || stream != _stream || type != SCStreamOutputTypeScreen ||
        !CMSampleBufferIsValid(sample)) return;
    NSArray *entries = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, false);
    NSDictionary *info = entries.firstObject;
    SCFrameStatus status = [info[SCStreamFrameInfoStatus] integerValue];
    if (status == SCFrameStatusIdle) return;
    if (status != SCFrameStatusComplete && status != SCFrameStatusStarted) {
        // Do not replay an old desktop after the screen has been suspended.
        CVPixelBufferRelease(_latest);
        _latest = NULL;
        _force = YES;
        _dirty = NO;
        _awaitingSurface = NO;
        _discardPending = _busy;
        return;
    }
    CVPixelBufferRef pixel = CMSampleBufferGetImageBuffer(sample);
    if (!pixel || !CMSampleBufferDataIsReady(sample)) return;
    [self updateSurface:pixel];
}

- (void)updateSurface:(CVPixelBufferRef)pixel {
    _awaitingSurface = NO;
    // Keep only the newest screen surface. VT holds its own reference to the
    // one being encoded. That leaves one spare surface in a depth-three pool.
    CVPixelBufferRef previous = _latest;
    _latest = CVPixelBufferRetain(pixel);
    CVPixelBufferRelease(previous);
    _dirty = YES;
    [self encodeLatest];
}

- (void)encodeLatest {
    if (_stopped || _paused || _busy || !_credits || !_latest || !_encoder) return;
    if (_changingCursor || _awaitingSurface) return;
    CMTime pts = CMClockGetTime(CMClockGetHostTimeClock());
    double now = CMTimeGetSeconds(pts);
    if (!_dirty && !_force && now - _lastSubmit < 0.8) return;
    _lastSubmit = now;
    _dirty = NO;
    _busy = YES;
    uint64_t ticket = ++_ticket;
    NSDictionary *options = nil;
    if (_force || _lastSubmit - _lastKeyRequest >= 2.0) {
        options = @{(__bridge NSString *)kVTEncodeFrameOptionKey_ForceKeyFrame: @YES};
        _force = NO;
        _lastKeyRequest = _lastSubmit;
    }
    __weak Capture *weak = self;
    dispatch_queue_t queue = _queue;
    VTEncodeInfoFlags info = 0;
    OSStatus status = VTCompressionSessionEncodeFrameWithOutputHandler(_encoder, _latest, pts,
        kCMTimeInvalid, (__bridge CFDictionaryRef)options, &info,
        ^(OSStatus code, VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
            if (sample) CFRetain(sample);
            dispatch_async(queue, ^{
                [weak deliver:sample status:code flags:flags ticket:ticket];
                if (sample) CFRelease(sample);
            });
        });
    if (!status && (info & kVTEncodeInfo_FrameDropped)) {
        // A synchronous drop need not have a matching output callback.
        [self deliver:NULL status:noErr flags:info ticket:ticket];
        return;
    }
    if (!status && !_lowLatency) {
        // The regular encoder may look ahead. Drain it to avoid waiting for
        // a second input that our one-at-a-time submission policy forbids.
        status = VTCompressionSessionCompleteFrames(_encoder, pts);
    }
    if (status) [self fail:[NSString stringWithFormat:@"Cannot submit H.264 frame (%d).", (int)status]];
}

- (void)deliver:(CMSampleBufferRef)sample status:(OSStatus)status
          flags:(VTEncodeInfoFlags)flags ticket:(uint64_t)ticket {
    if (_stopped || !_busy || ticket != _ticket) return;
    _busy = NO;
    if (status) {
        [self fail:[NSString stringWithFormat:@"H.264 encoding failed (%d).", (int)status]];
        return;
    }
    if (_discardPending || !sample || (flags & kVTEncodeInfo_FrameDropped) || !_latest) {
        _discardPending = NO;
        _force = YES;
        if (_dirty) [self encodeLatest];
        return;
    }
    BOOL keyframe = NO;
    NSData *data = AnnexB(sample, &keyframe);
    if (!data) {
        [self fail:@"Unexpected H.264 format from VideoToolbox."];
        return;
    }
    // A submitted frame reserved a credit. Only actual delivery consumes it.
    // Never skip a compressed reference frame just because pause arrived later.
    --_credits;
    _delivered = YES;
    _frame(data, keyframe);
    [self encodeLatest];
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    dispatch_async(_queue, ^{
        if (stream != self->_stream) return;
        self->_running = NO;
        [self fail:error.localizedDescription ?: @"Screen capture stopped."];
    });
}

- (void)fail:(NSString *)message {
    if (_stopped) return;
    void (^handler)(NSString *) = _error;
    [self tearDown];
    handler(message);
}

- (void)stop {
    dispatch_async(_queue, ^{ [self tearDown]; });
}

- (void)tearDown {
    if (_stopped) return;
    _stopped = YES;
    if (_heartbeat) dispatch_source_cancel(_heartbeat);
    _heartbeat = nil;
    if (_stream) {
        [_stream removeStreamOutput:self type:SCStreamOutputTypeScreen error:NULL];
        if (_running) [_stream stopCaptureWithCompletionHandler:nil];
        _stream = nil;
    }
    [self closeEncoder];
    _filter = nil;
    CVPixelBufferRelease(_latest);
    _latest = NULL;
    _frame = nil;
    _error = nil;
}

- (void)dealloc {
    [self tearDown];
}
@end
