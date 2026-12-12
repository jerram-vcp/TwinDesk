#import <Foundation/Foundation.h>

// Local pairing service. Main queue only. Each start advertises the local Mac
// name with a fresh short suffix. Stop invalidates every pending pairing.
@interface TDPairService : NSObject
@property(nonatomic,readonly,copy) NSString *name;
- (instancetype)initReceiverWithCode:(NSString *)code secret:(NSString *)secret;
- (instancetype)initWithCode:(NSString *)code secret:(NSString *)secret;
- (void)start:(void (^)(BOOL ready))status;
- (void)stop;
@end
