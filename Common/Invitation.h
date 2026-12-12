#pragma once
#import <Foundation/Foundation.h>

// Receiver-side listener. Main queue only. One authenticated invitation is
// consumed per start. Callers rotate the pairing credential for a new session.
@interface TDInvitationService : NSObject
- (instancetype)initWithSecret:(NSString *)pairingSecret
                    invitation:(void (^)(NSString *hostAddress, NSString *sessionSecret, NSInteger side))received;
// status(NO) also reports an interrupted accepted invitation before delivery,
// so the Receiver can rotate its pairing credential. Intentional stop is silent.
- (void)start:(void (^)(BOOL ready))status;
- (void)stop;
@end

// Host-side sender. The address and pairing secret come from TDPairClient.
// Completion is asynchronous on the main queue. Retain until completion.
@interface TDInvitationClient : NSObject
- (void)sendToAddress:(NSString *)receiverAddress
       pairingSecret:(NSString *)pairingSecret
       sessionSecret:(NSString *)sessionSecret
                side:(NSInteger)side
                done:(void (^)(BOOL accepted))done;
- (void)cancel;
@end
