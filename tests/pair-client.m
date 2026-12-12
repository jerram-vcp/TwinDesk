#import "../Receiver/PairClient.h"
#import "../Host/PairService.h"
#import <Network/Network.h>
#include <stdio.h>

@interface TDPairClient (Testing)
- (void)startWithCode:(NSString *)code endpoints:(NSArray *)endpoints done:(void (^)(NSString *,NSString *))done;
@end
@interface TDPairService (Testing)
@property(nonatomic,readonly) nw_listener_t listener;
- (void)startOnPort:(const char *)port status:(void (^)(BOOL))status;
@end
@interface PairClientTests : NSObject
@property(nonatomic,strong) TDPairService *wrong, *right;
@property(nonatomic,strong) TDPairClient *client;
@property(nonatomic,strong) nw_listener_t stalled;
@property(nonatomic,strong) nw_connection_t stalledPeer;
@property(nonatomic) unsigned ready, failures, callbacks;
- (void)run;
@end
@implementation PairClientTests
- (void)check:(BOOL)ok label:(const char *)label {
    if (!ok) { self.failures++; fprintf(stderr,"FAIL %s\n",label); }
}
- (void)run {
    _wrong=[[TDPairService alloc] initWithCode:@"112233" secret:[@"11" stringByPaddingToLength:64 withString:@"11" startingAtIndex:0]];
    _right=[[TDPairService alloc] initWithCode:@"001234" secret:[@"22" stringByPaddingToLength:64 withString:@"22" startingAtIndex:0]];
    _client=[TDPairClient new];
    void (^ready)(BOOL)=^(BOOL ok) {
        [self check:ok label:"pairing listener ready"];
        if (!ok) { [self finish]; return; }
        if (++self.ready==2) [self selectCorrect];
    };
    [_wrong startOnPort:"0" status:ready];
    [_right startOnPort:TD_PAIR_PORT status:ready];
}
- (NSArray *)endpoints:(BOOL)withCorrect {
    NSString *wrongPort=[NSString stringWithFormat:@"%u",nw_listener_get_port(_wrong.listener)];
    nw_endpoint_t wrong=nw_endpoint_create_host("127.0.0.1",wrongPort.UTF8String);
    if (!withCorrect) return @[wrong];
    nw_endpoint_t right=nw_endpoint_create_host("::1",TD_PAIR_PORT);
    return @[wrong,wrong,right];
}
- (void)selectCorrect {
    [_client startWithCode:@"001234" endpoints:[self endpoints:YES] done:^(NSString *address,NSString *secret) {
        [self check:NSThread.isMainThread label:"completion on main queue"];
        [self check:[address isEqual:@"::1"] label:"selected address is authenticated IPv6 host"];
        [self check:[secret isEqual:[@"22" stringByPaddingToLength:64 withString:@"22" startingAtIndex:0]] label:"only correct host credential returned"];
        [self wrongOnly];
    }];
}
- (void)wrongOnly {
    [_client startWithCode:@"001234" endpoints:[self endpoints:NO] done:^(NSString *address,NSString *secret) {
        [self check:!address && !secret label:"wrong host never authenticates"];
        [self manual];
    }];
}
- (void)manual {
    [_client startWithCode:@"001234" address:@"  ::1  " done:^(NSString *address,NSString *secret) {
        [self check:[address isEqual:@"::1"] && secret.length==64 label:"manual host authenticates and resolves exact address"];
        [self invalid:0];
    }];
}
- (void)invalid:(NSUInteger)index {
    NSArray *bad=@[@"12345",@"1234567",@"123 56",@"１２３４５６",@"\n12345",@""];
    if (index==bad.count) { [self invalidAddress]; return; }
    __block BOOL returned=NO;
    [_client startWithCode:bad[index] address:@"127.0.0.1" done:^(NSString *address,NSString *secret) {
        [self check:returned && NSThread.isMainThread && !address && !secret label:"invalid code fails asynchronously"];
        [self invalid:index+1];
    }];
    returned=YES;
}
- (void)invalidAddress {
    [_client startWithCode:@"001234" address:@"bad address" done:^(NSString *address,NSString *secret) {
        [self check:!address && !secret label:"invalid manual address rejected"];
        [self cancel];
    }];
}
- (void)cancel {
    [_client startWithCode:@"001234" endpoints:[self endpoints:YES] done:^(NSString *address,NSString *secret) {
        self.callbacks++;
        [self check:!address && !secret label:"cancel returns no credential"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{
            [self check:self.callbacks==1 label:"cancel completes exactly once"];
            [self timeout];
        });
    }];
    [_client cancel];
}
- (void)timeout {
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_only(parameters,true);
    _stalled=nw_listener_create_with_port("0",parameters);
    [self check:_stalled!=nil label:"stalled listener created"];
    if (!_stalled) { [self finish]; return; }
    nw_listener_set_queue(_stalled,dispatch_get_main_queue());
    __weak PairClientTests *weakSelf=self;
    nw_listener_set_new_connection_handler(_stalled,^(nw_connection_t connection) {
        PairClientTests *test=weakSelf;
        if (!test) { nw_connection_cancel(connection); return; }
        test.stalledPeer=connection;
        nw_connection_set_queue(connection,dispatch_get_main_queue());
        nw_connection_start(connection);
    });
    nw_listener_set_state_changed_handler(_stalled,^(nw_listener_state_t state,__unused nw_error_t error) {
        PairClientTests *test=weakSelf;
        if (state!=nw_listener_state_ready || !test) return;
        NSString *port=[NSString stringWithFormat:@"%u",nw_listener_get_port(test.stalled)];
        nw_endpoint_t endpoint=nw_endpoint_create_host("127.0.0.1",port.UTF8String);
        NSTimeInterval started=NSDate.timeIntervalSinceReferenceDate;
        [test.client startWithCode:@"001234" endpoints:@[endpoint] done:^(NSString *address,NSString *secret) {
            [test check:!address && !secret label:"unresponsive host times out without a credential"];
            [test check: NSDate.timeIntervalSinceReferenceDate-started>=1.5 label:"attempt deadline reached"];
            [test finish];
        }];
    });
    nw_listener_start(_stalled);
}
- (void)finish {
    [_client cancel]; [_wrong stop]; [_right stop];
    if (_stalledPeer) nw_connection_cancel(_stalledPeer);
    if (_stalled) nw_listener_cancel(_stalled);
    if (!_failures) puts("Six-digit pairing selected the authenticated host; wrong codes, invalid input, cancellation and timeout passed.");
    exit(_failures ? 1 : 0);
}
@end
int main(void) {
    @autoreleasepool {
        static PairClientTests *tests;
        tests=[PairClientTests new];
        dispatch_async(dispatch_get_main_queue(),^{ [tests run]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,25*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            fputs("FAIL pairing test deadline\n",stderr); exit(1);
        });
        [[NSRunLoop mainRunLoop] run];
    }
}
