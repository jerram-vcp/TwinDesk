#import "Capture.h"
#import "Link.h"
#import "VirtualDisplays.h"
#import "Pointer.h"

@interface PointerSender : NSObject
- (instancetype)initWithCapture:(Capture *)capture displays:(VirtualDisplays *)displays display:(CGDirectDisplayID)display;
- (void)offer:(nw_connection_t)connection;
- (void)bind:(NSData *)ticket;
- (void)ended:(nw_connection_t)connection;
- (void)close;
@end
