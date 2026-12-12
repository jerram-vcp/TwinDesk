#pragma once
#import <Foundation/Foundation.h>
#import <Network/Network.h>

@interface TDPairClient : NSObject
// Completion always runs asynchronously on the main queue. Successful pairing
// returns the authenticated connection's IP address and 64 lowercase hex secret.
// Failure or cancellation returns nil/nil. Start and cancel may be called anywhere.
- (void)startWithCode:(NSString *)digits address:(NSString *)manual
                done:(void (^)(NSString *address, NSString *secret))done;
// Pair only with the machine selected from the app's Bonjour list.
- (void)startWithCode:(NSString *)digits endpoint:(nw_endpoint_t)selected
                done:(void (^)(NSString *address, NSString *secret))done;
- (void)cancel;
@end
