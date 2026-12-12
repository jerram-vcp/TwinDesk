#import "../Receiver/PairClient.h"
#import "../Host/PairService.h"
#import "../Common/Link.h"
#include <stdio.h>

#ifndef TD_TEST_PREFIX
#error This opt-in test requires a unique isolated Bonjour prefix from run-pair-bonjour.sh.
#endif
@interface TDPairClient (BonjourTesting)
- (void)addEndpoint:(nw_endpoint_t)endpoint;
@end
@interface TDPairService (BonjourTesting)
- (void)startOnPort:(const char *)port status:(void (^)(BOOL))status;
@end

// The real nw_browser still discovers and resolves services. This filter never
// lets an unrelated service reach a connection or PAKE attempt. Hold the matching
// test Host until the wrong-code test Host has also been discovered and tried.
@interface TDIsolatedPairClient : TDPairClient
@property(nonatomic) BOOL sawWrong, sawRight;
@property(nonatomic,strong) nw_endpoint_t heldRight;
@end
@implementation TDIsolatedPairClient
- (void)addEndpoint:(nw_endpoint_t)endpoint {
    if (nw_endpoint_get_type(endpoint)!=nw_endpoint_type_bonjour_service) return;
    const char *name=nw_endpoint_get_bonjour_service_name(endpoint);
    NSString *service=name ? [NSString stringWithUTF8String:name] : nil;
    if (![service hasPrefix:TD_TEST_PREFIX]) return;
    if ([service containsString:@"Wrong-"]) {
        self.sawWrong=YES; [super addEndpoint:endpoint];
        if (self.heldRight) { [super addEndpoint:self.heldRight]; self.heldRight=nil; }
    } else if ([service containsString:@"Right-"]) {
        self.sawRight=YES;
        if (self.sawWrong) [super addEndpoint:endpoint];
        else self.heldRight=endpoint;
    }
}
@end

@interface TDBonjourTests : NSObject
@property(nonatomic,strong) TDPairService *wrong, *right;
@property(nonatomic,strong) TDIsolatedPairClient *client;
@property(nonatomic,copy) NSString *rightSecret, *address, *pairedSecret;
@property(nonatomic,strong) nw_listener_t tlsListener;
@property(nonatomic,strong) nw_connection_t tlsServer, tlsClient;
@property(nonatomic) unsigned ready;
@property(nonatomic) BOOL ended, clientReady, serverReady, requestReceived;
@end
@implementation TDBonjourTests
- (void)run {
    _rightSecret=TDNewCode();
    _wrong=[[TDPairService alloc] initWithCode:@"112233" secret:TDNewCode()];
    _right=[[TDPairService alloc] initWithCode:@"001234" secret:_rightSecret];
    _client=[TDIsolatedPairClient new];
    void (^ready)(BOOL)=^(BOOL ok) {
        if (!ok) { [self finish:NO reason:"test pairing listener failed"]; return; }
        if (++self.ready==2) {
            [self.client startWithCode:@"001234" address:nil done:^(NSString *address,NSString *secret) {
                if (self.ended) return;
                if (!self.client.sawWrong || !self.client.sawRight || !address.length ||
                    ![secret isEqual:self.rightSecret]) {
                    [self finish:NO reason:"isolated Bonjour pairing did not select the matching Host"]; return;
                }
                self.address=address; self.pairedSecret=secret;
                [self startTLS];
            }];
        }
    };
    [_wrong startOnPort:"0" status:ready]; [_right startOnPort:"0" status:ready];
}
- (void)startTLS {
    nw_parameters_t parameters=TDParameters(_rightSecret);
    if (!parameters) { [self finish:NO reason:"Host TLS parameters rejected credential"]; return; }
    // Bind the exact address authenticated by the pairing session and an
    // ephemeral port. The test makes no display or update requests.
    nw_endpoint_t local=nw_endpoint_create_host(_address.UTF8String,"0");
    if (!local) { [self finish:NO reason:"authenticated address unavailable for TLS"]; return; }
    nw_parameters_set_local_endpoint(parameters,local);
    _tlsListener=nw_listener_create_with_port("0",parameters);
    if (!_tlsListener) { [self finish:NO reason:"test TLS listener failed"]; return; }
    nw_listener_set_queue(_tlsListener,dispatch_get_main_queue());
    __weak TDBonjourTests *weakSelf=self;
    nw_listener_set_state_changed_handler(_tlsListener,^(nw_listener_state_t state,__unused nw_error_t error) {
        TDBonjourTests *test=weakSelf;
        if (!test || test.ended) return;
        if (state==nw_listener_state_ready) [test connectTLS];
        else if (state==nw_listener_state_failed) [test finish:NO reason:"TLS listener could not become ready"];
    });
    nw_listener_set_new_connection_handler(_tlsListener,^(nw_connection_t connection) {
        TDBonjourTests *test=weakSelf;
        if (!test || test.ended || test.tlsServer) { nw_connection_cancel(connection); return; }
        test.tlsServer=connection;
        nw_connection_set_queue(connection,dispatch_get_main_queue());
        nw_connection_set_state_changed_handler(connection,^(nw_connection_state_t state,__unused nw_error_t error) {
            TDBonjourTests *current=weakSelf;
            if (!current || current.ended) return;
            if (state==nw_connection_state_ready && !current.serverReady) {
                current.serverReady=YES;
                TDRead(connection,1,^(NSData *request) {
                    TDBonjourTests *owner=weakSelf;
                    if (!owner || owner.ended) return;
                    if (request.length!=1 || ((const uint8_t *)request.bytes)[0]!=0x71) {
                        [owner finish:NO reason:"TLS request roundtrip failed"]; return;
                    }
                    owner.requestReceived=YES;
                    TDByte(connection,0x72);
                });
            } else if (state==nw_connection_state_failed) [current finish:NO reason:"Host TLS handshake failed"];
        });
        nw_connection_start(connection);
    });
    nw_listener_start(_tlsListener);
}
- (void)connectTLS {
    nw_parameters_t parameters=TDParameters(_pairedSecret);
    if (!parameters) { [self finish:NO reason:"Receiver TLS parameters rejected paired credential"]; return; }
    NSString *port=[NSString stringWithFormat:@"%u",nw_listener_get_port(_tlsListener)];
    nw_endpoint_t endpoint=nw_endpoint_create_host(_address.UTF8String,port.UTF8String);
    _tlsClient=nw_connection_create(endpoint,parameters);
    if (!_tlsClient) { [self finish:NO reason:"Receiver TLS connection failed"]; return; }
    nw_connection_set_queue(_tlsClient,dispatch_get_main_queue());
    __weak TDBonjourTests *weakSelf=self;
    nw_connection_set_state_changed_handler(_tlsClient,^(nw_connection_state_t state,__unused nw_error_t error) {
        TDBonjourTests *test=weakSelf;
        if (!test || test.ended) return;
        if (state==nw_connection_state_ready && !test.clientReady) {
            test.clientReady=YES;
            TDByte(test.tlsClient,0x71);
            TDRead(test.tlsClient,1,^(NSData *reply) {
                TDBonjourTests *owner=weakSelf;
                if (!owner || owner.ended) return;
                BOOL ok=owner.serverReady && owner.requestReceived && reply.length==1 &&
                    ((const uint8_t *)reply.bytes)[0]==0x72;
                [owner finish:ok reason:"TLS reply roundtrip failed"];
            });
        } else if (state==nw_connection_state_failed) [test finish:NO reason:"Receiver TLS handshake failed"];
    });
    nw_connection_start(_tlsClient);
}
- (void)finish:(BOOL)ok reason:(const char *)reason {
    if (_ended) return;
    _ended=YES;
    [_client cancel]; [_wrong stop]; [_right stop];
    if (_tlsClient) nw_connection_cancel(_tlsClient);
    if (_tlsServer) nw_connection_cancel(_tlsServer);
    if (_tlsListener) nw_listener_cancel(_tlsListener);
    _rightSecret=nil; _pairedSecret=nil;
    if (ok) puts("Real Bonjour selected the matching test Host and its paired credential completed a TLS byte roundtrip.");
    else fprintf(stderr,"FAIL %s. Test services stopped; no settings changed.\n",reason);
    exit(ok ? 0 : 1);
}
@end
int main(void) {
    @autoreleasepool {
        static TDBonjourTests *test; test=[TDBonjourTests new];
        dispatch_async(dispatch_get_main_queue(),^{ [test run]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            [test finish:NO reason:"local Bonjour or TLS test deadline reached"];
        });
        [[NSRunLoop mainRunLoop] run];
    }
}
