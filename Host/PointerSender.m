#import "PointerSender.h"
#import "UI.h"

// The system cursor is best effort. macOS can return nil for another
// app's cursor. Never transmit cursor images or the global coordinates.
static uint8_t Shape(void) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSCursor *c = NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
    if (!c || c==NSCursor.arrowCursor) return 0;
    if ([c isEqual:NSCursor.IBeamCursor]) return 1;
    if ([c isEqual:NSCursor.pointingHandCursor]) return 2;
    if ([c isEqual:NSCursor.crosshairCursor]) return 3;
    if ([c isEqual:NSCursor.openHandCursor]) return 4;
    if ([c isEqual:NSCursor.closedHandCursor]) return 5;
    if ([c isEqual:NSCursor.resizeLeftRightCursor]) return 6;
    if ([c isEqual:NSCursor.resizeUpDownCursor]) return 7;
    return 0;
}

@implementation PointerSender {
    __weak Capture *_capture;
    __weak VirtualDisplays *_displays;
    CGDirectDisplayID _display;
    nw_connection_t _conn;
    NSData *_ticket;
    BOOL _bound, _embedded, _updating;
    dispatch_source_t _timer;
    unsigned _flight;
    double _lastAck, _lastWrite, _nextShape;
    uint8_t _previous[TDCursorBytes], _shape;
}
- (instancetype)initWithCapture:(Capture *)capture displays:(VirtualDisplays *)displays display:(CGDirectDisplayID)display {
    if ((self=[super init])) {
        _capture=capture;
        _displays=displays;
        _display=display;
        _embedded=YES;
    }
    return self;
}
- (void)offer:(nw_connection_t)c {
    if (_conn) { nw_connection_cancel(c); return; }
    _conn=c;
    uint8_t ticket[TDTicketSize];
    arc4random_buf(ticket,sizeof(ticket));
    _ticket=[NSData dataWithBytes:ticket length:sizeof(ticket)];
    TDSend(c,_ticket);
    Later(4,^{
        if (self->_conn==c && (!self->_bound || self->_updating)) [self close];
    });
}
- (void)bind:(NSData *)ticket {
    if (_conn && !_bound && ticket.length==TDTicketSize && [ticket isEqualToData:_ticket]) {
        _ticket=nil;
        _bound=YES;
        [self sync];
    }
}
- (void)sync {
    if (_updating || !_capture) return;
    BOOL wanted=!_bound;
    if (_embedded!=wanted) {
        _updating=YES;
        [_capture setEmbeddedCursor:wanted completion:^(BOOL success) {
            self->_updating=NO;
            if (!success) {
                if (!wanted) [self close];
                else if (!self->_bound) Later(0.5,^{ [self sync]; });
                return;
            }
            self->_embedded=wanted;
            [self sync];
        }];
        return;
    }
    if (!_bound || _timer) return;
    _lastAck=CACurrentMediaTime();
    _lastWrite=_nextShape=0;
    _flight=0;
    [self readAck:_conn];
    _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
    dispatch_source_set_timer(_timer,DISPATCH_TIME_NOW,NSEC_PER_SEC/120,NSEC_PER_MSEC);
    __weak PointerSender *weak=self;
    dispatch_source_set_event_handler(_timer,^{ [weak poll]; });
    dispatch_resume(_timer);
}
- (void)readAck:(nw_connection_t)c {
    TDRead(c,1,^(NSData *data) {
        if (self->_conn!=c) return;
        if (!data || *(const uint8_t *)data.bytes!=TDPointerAck || !self->_flight) {
            [self close]; return;
        }
        self->_flight--;
        self->_lastAck=CACurrentMediaTime();
        [self readAck:c];
    });
}
- (void)poll {
    if (!_conn || !_bound || _embedded) return;
    double now=CACurrentMediaTime();
    if (now-_lastAck>2.2) { [self close]; return; }
    if (_flight>=TDMaxPointerFlight) return;
    uint8_t bytes[TDCursorBytes]={TDHidden,0,0,0,0};
    NSPoint p=NSEvent.mouseLocation;
    CGPoint q=CGPointMake(p.x,CGRectGetHeight(CGDisplayBounds(CGMainDisplayID()))-p.y);
    CGRect r=CGDisplayBounds(_display);
    if (CGRectContainsPoint(r,q) && [_displays isIndependent:_display]) {
        if (now>=_nextShape) { _shape=Shape(); _nextShape=now+0.05; }
        double x=(q.x-CGRectGetMinX(r))/CGRectGetWidth(r);
        double y=(q.y-CGRectGetMinY(r))/CGRectGetHeight(r);
        TDCursorPack(bytes,(uint16_t)lrint(x*65535.0),(uint16_t)lrint(y*65535.0),_shape);
    }
    if (!TDPointerDue(_flight,memcmp(bytes,_previous,sizeof(bytes))!=0,now-_lastWrite)) return;
    memcpy(_previous,bytes,sizeof(bytes));
    _lastWrite=now; _flight++;
    TDSend(_conn,[NSData dataWithBytes:bytes length:sizeof(bytes)]);
}
- (void)ended:(nw_connection_t)c { if (_conn==c) [self close]; }
- (void)close {
    if (_timer) dispatch_source_cancel(_timer);
    _timer=nil;
    if (_conn) nw_connection_cancel(_conn);
    _conn=nil;
    _bound=NO; _ticket=nil;
    [self sync];
}
@end
