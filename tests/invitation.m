#import "../Common/Invitation.h"
#import "../Common/Link.h"
#import "../Host/PairService.h"
#import "../Receiver/PairClient.h"
#include <stdio.h>
@interface TDPairService (InvitationTesting)
- (void)startOnPort:(const char *)port status:(void (^)(BOOL))status;
@end
@class TDInvitationPeer;
@interface TDInvitationService (AcknowledgementTesting)
- (void)consume:(TDInvitationPeer *)peer address:(NSString *)address secret:(NSString *)secret side:(NSInteger)side;
@end
@interface TDInterruptedInvitationService : TDInvitationService
@end
@implementation TDInterruptedInvitationService
- (void)consume:(TDInvitationPeer *)peer address:(NSString *)address secret:(NSString *)secret side:(NSInteger)side {
    [super consume:peer address:address secret:secret side:side];
    // Deterministically disconnect the reserved peer before ACK completion.
    [(id)peer stop];
}
@end
@interface TDInvitationTests : NSObject
@property(nonatomic,strong) TDPairService *receiver;
@property(nonatomic,strong) TDPairClient *pair;
@property(nonatomic,strong) TDInvitationService *service;
@property(nonatomic,strong) TDInvitationClient *client;
@property(nonatomic,strong) nw_browser_t browser;
@property(nonatomic,strong) nw_endpoint_t selected;
@property(nonatomic,strong) nw_connection_t probe;
@property(nonatomic,copy) NSString *receiverSecret, *sessionSecret, *address, *pairedSecret, *hostAddress;
@property(nonatomic) NSInteger side;
@property(nonatomic) unsigned listeners, received, cancelled, acknowledgementFailures;
@property(nonatomic) BOOL ended, selecting;
@end
@implementation TDInvitationTests
- (void)run {
    _receiverSecret=TDNewCode(); _sessionSecret=TDNewCode();
    _receiver=[[TDPairService alloc] initReceiverWithCode:@"001234" secret:_receiverSecret];
    _pair=[TDPairClient new]; _client=[TDInvitationClient new];
    __weak TDInvitationTests *weakSelf=self;
    _service=[[TDInvitationService alloc] initWithSecret:_receiverSecret invitation:^(NSString *host,NSString *secret,NSInteger side) {
        TDInvitationTests *test=weakSelf;
        if (!test || test.ended) return;
        test.received++; test.hostAddress=host; test.side=side;
        if (![secret isEqual:test.sessionSecret] || side!=2 || !host.length || test.received!=1)
            [test finish:NO reason:"Receiver consumed an invalid invitation"];
    }];
    void (^ready)(BOOL)=^(BOOL ok) {
        TDInvitationTests *test=weakSelf;
        if (!test || test.ended) return;
        if (!ok) { [test finish:NO reason:"isolated listeners failed"]; return; }
        if (++test.listeners==2) [test discover];
    };
    [_receiver startOnPort:"0" status:ready]; [_service start:ready];
}
- (void)discover {
    NSString *name=_receiver.name;
    if (!name.length || [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>63 ||
        [name containsString:_receiverSecret] || [name containsString:_sessionSecret]) {
        [self finish:NO reason:"advertised name is invalid or contains a secret"]; return;
    }
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_only(parameters,true);
    _browser=nw_browser_create(nw_browse_descriptor_create_bonjour_service("_twreceive._tcp","local."),parameters);
    nw_browser_set_queue(_browser,dispatch_get_main_queue());
    __weak TDInvitationTests *weakSelf=self;
    nw_browser_set_browse_results_changed_handler(_browser,^(__unused nw_browse_result_t oldResult,nw_browse_result_t result,__unused bool complete) {
        TDInvitationTests *test=weakSelf;
        if (!test || test.ended || test.selecting || !result) return;
        nw_endpoint_t endpoint=nw_browse_result_copy_endpoint(result);
        const char *raw=nw_endpoint_get_bonjour_service_name(endpoint);
        if (!raw || ![[NSString stringWithUTF8String:raw] isEqual:test.receiver.name]) return;
        nw_txt_record_t txt=nw_browse_result_copy_txt_record_object(result);
        if (txt && nw_txt_record_get_key_count(txt)!=0) { [test finish:NO reason:"pairing advertisement unexpectedly contains TXT values"]; return; }
        test.selecting=YES; test.selected=endpoint;
        nw_browser_cancel(test.browser); test.browser=nil;
        [test wrongCode];
    });
    nw_browser_set_state_changed_handler(_browser,^(nw_browser_state_t state,__unused nw_error_t error) {
        if (state==nw_browser_state_failed) [weakSelf finish:NO reason:"Receiver Bonjour discovery failed"];
    });
    nw_browser_start(_browser);
}
- (void)wrongCode {
    [_pair startWithCode:@"112233" endpoint:_selected done:^(NSString *address,NSString *secret) {
        if (self.ended) return;
        if (address || secret) { [self finish:NO reason:"selected Receiver accepted wrong code"]; return; }
        [self correctCode];
    }];
}
- (void)correctCode {
    [_pair startWithCode:@"001234" endpoint:_selected done:^(NSString *address,NSString *secret) {
        if (self.ended) return;
        if (!address.length || ![secret isEqual:self.receiverSecret]) { [self finish:NO reason:"selected Receiver pairing failed"]; return; }
        self.address=address; self.pairedSecret=secret;
        [self wrongTLSSecret];
    }];
}
- (void)wrongTLSSecret {
    [_client sendToAddress:_address pairingSecret:TDNewCode() sessionSecret:_sessionSecret side:2 done:^(BOOL ok) {
        if (self.ended) return;
        if (ok || self.received) { [self finish:NO reason:"wrong TLS secret delivered invitation"]; return; }
        [self invalidSide];
    }];
}
- (void)invalidSide {
    [_client sendToAddress:_address pairingSecret:_pairedSecret sessionSecret:_sessionSecret side:3 done:^(BOOL ok) {
        if (ok || self.received) { [self finish:NO reason:"invalid screen side delivered invitation"]; return; }
        [self plaintextProbe];
    }];
}
- (void)plaintextProbe {
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_only(parameters,true);
    _probe=nw_connection_create(nw_endpoint_create_host(_address.UTF8String,TD_INVITATION_PORT),parameters);
    nw_connection_set_queue(_probe,dispatch_get_main_queue());
    __weak TDInvitationTests *weakSelf=self;
    nw_connection_set_state_changed_handler(_probe,^(nw_connection_state_t state,__unused nw_error_t error) {
        TDInvitationTests *test=weakSelf;
        if (!test || test.ended) return;
        if (state==nw_connection_state_ready) {
            // Fixed public probe bytes, never either real credential.
            TDSend(test.probe,[@"Plaintext invitation probe" dataUsingEncoding:NSASCIIStringEncoding]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{
                if (test.ended) return;
                nw_connection_set_state_changed_handler(test.probe,nil); nw_connection_cancel(test.probe); test.probe=nil;
                if (test.received) { [test finish:NO reason:"plaintext probe was consumed"]; return; }
                [test cancelInvitation];
            });
        }
    });
    nw_connection_start(_probe);
}
- (void)cancelInvitation {
    [_client sendToAddress:_address pairingSecret:_pairedSecret sessionSecret:_sessionSecret side:2 done:^(BOOL ok) {
        if (ok || self.received || ++self.cancelled!=1) { [self finish:NO reason:"cancelled invitation was delivered"]; return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{ [self trustedInvitation]; });
    }];
    [_client cancel];
}
- (void)trustedInvitation {
    [_client sendToAddress:_address pairingSecret:_pairedSecret sessionSecret:_sessionSecret side:2 done:^(BOOL ok) {
        if (self.ended) return;
        if (!ok || self.received!=1 || self.side!=2 || !self.hostAddress.length) {
            [self finish:NO reason:"trusted invitation or acknowledgement failed"]; return;
        }
        [self replay];
    }];
}
- (void)replay {
    [_client sendToAddress:_address pairingSecret:_pairedSecret sessionSecret:_sessionSecret side:2 done:^(BOOL ok) {
        if (self.ended) return;
        if (ok || self.received!=1) { [self finish:NO reason:"one-time invitation replay succeeded"]; return; }
        [self acknowledgementFailure];
    }];
}
- (void)acknowledgementFailure {
    [self.service stop];
    __weak TDInvitationTests *weakSelf=self;
    self.service=[[TDInterruptedInvitationService alloc] initWithSecret:self.pairedSecret
       invitation:^(__unused NSString *host,__unused NSString *secret,__unused NSInteger side) {
        [weakSelf finish:NO reason:"interrupted acknowledgement delivered invitation"];
    }];
    [self.service start:^(BOOL ready) {
        TDInvitationTests *test=weakSelf;
        if (!test || test.ended) return;
        if (ready) {
            [test.client sendToAddress:test.address pairingSecret:test.pairedSecret sessionSecret:test.sessionSecret side:2
                                 done:^(__unused BOOL accepted) {}];
        } else {
            test.acknowledgementFailures++;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{
                if (test.ended) return;
                [test.service stop];
                if (test.acknowledgementFailures!=1 || test.received!=1)
                    [test finish:NO reason:"interrupted acknowledgement did not report exactly one failure"];
                else [test finish:YES reason:NULL];
            });
        }
    }];
}
- (void)finish:(BOOL)ok reason:(const char *)reason {
    if (_ended) return; _ended=YES;
    [_pair cancel]; [_client cancel]; [_receiver stop]; [_service stop];
    if (_browser) nw_browser_cancel(_browser);
    if (_probe) nw_connection_cancel(_probe);
    _receiverSecret=nil; _sessionSecret=nil; _pairedSecret=nil;
    if (ok) puts("Selected Receiver pairing, private TLS invitation, one-time acknowledgement, wrong-code/secret/plaintext rejection, cancellation and interrupted-ACK recovery passed.");
    else fprintf(stderr,"FAIL %s\n",reason ?: "invitation test");
    exit(ok ? 0 : 1);
}
@end
int main(void) {
    @autoreleasepool {
        static TDInvitationTests *test;test=[TDInvitationTests new];
        dispatch_async(dispatch_get_main_queue(),^{ [test run]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,25*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            [test finish:NO reason:"isolated invitation test deadline"];
        });
        [[NSRunLoop mainRunLoop] run];
    }
}
