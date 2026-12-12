#define TD_UPDATE_TIMEOUT_SECONDS 3
#import "../Common/UpdateRelay.m"
static nw_listener_t listener;
static nw_connection_t client;
static NSMutableArray *servers;
static NSDictionary *expected;
static NSString *code;
static int scenario, callbacks;
static BOOL returned;
static void Require(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr,"%s\n",message); exit(1); }
}
static void Next(void);
static void Complete(NSDictionary *files) {
    Require(NSThread.isMainThread,"Completion must run on main.");
    Require(returned,"Completion ran before the connection returned.");
    callbacks++;
    if (scenario==0) Require([files isEqual:expected],"Relay bytes changed.");
    else Require(!files,"Failure returned update bytes.");
    scenario++;
    dispatch_async(dispatch_get_main_queue(),^{ Next(); });
}
static void Next(void) {
    returned=NO;
    if (scenario==9) {
        Require(callbacks==9,"Completion count mismatch.");
        nw_listener_cancel(listener);
        for (nw_connection_t connection in servers) nw_connection_cancel(connection);
        puts("TLS update relay, absent update, bounded length, wrong code, cancellation, invalid input and stalled transfer timeout passed");
        exit(0);
    }
    NSString *port=[NSString stringWithFormat:@"%u",nw_listener_get_port(listener)];
    NSString *secret=scenario==3?TDNewCode():code;
    if (scenario==5) client=TDReceiveUpdate(@"https://invalid/",code,^(NSDictionary *files){ Complete(files); });
    else if (scenario==8) client=TDReceiveUpdate(@"",code,^(NSDictionary *files){ Complete(files); });
    else if (scenario==6) client=TDReceiveUpdate(@"127.0.0.1",@"invalid",^(NSDictionary *files){ Complete(files); });
    else client=ReceiveEndpoint(nw_endpoint_create_host("127.0.0.1",port.UTF8String),secret,
        ^(NSDictionary *files){ Complete(files); });
    returned=YES;
    if (scenario==4) nw_connection_cancel(client);
}
int main(void) {
    @autoreleasepool {
        servers=[NSMutableArray new]; code=TDNewCode();
        // Cross several transport fragments while keeping the archive below 1 MiB.
        NSMutableData *archive=[NSMutableData dataWithLength:600*1024+3];
        arc4random_buf(archive.mutableBytes,archive.length);
        expected=@{@"latest.json":[@"{\"version\":\"1.0.0\"}" dataUsingEncoding:NSUTF8StringEncoding],
                   @"latest.sig":[@"detached-test-signature" dataUsingEncoding:NSUTF8StringEncoding],
                   @"TwinDesk-Receiver.zip":[archive copy]};
        listener=nw_listener_create(TDParameters(code));
        Require(listener!=nil,"Could not create test listener.");
        nw_listener_set_queue(listener,dispatch_get_main_queue());
        nw_listener_set_state_changed_handler(listener,^(nw_listener_state_t state,__unused nw_error_t error) {
            if (state==nw_listener_state_ready) Next();
            if (state==nw_listener_state_failed) Require(NO,"Loopback listener failed.");
        });
        nw_listener_set_new_connection_handler(listener,^(nw_connection_t connection) {
            [servers addObject:connection];
            nw_connection_set_queue(connection,dispatch_get_main_queue());
            nw_connection_set_state_changed_handler(connection,^(nw_connection_state_t state,__unused nw_error_t error) {
                if (state==nw_connection_state_ready) TDRead(connection,1,^(NSData *offer) {
                    if (offer.length!=1) return;
                    Require(*(const uint8_t *)offer.bytes==TDUpdateOffer,"Wrong update offer byte.");
                    if (scenario==0) TDSendReceiverUpdate(connection,expected);
                    else if (scenario==1) TDSendReceiverUpdate(connection,nil);
                    else if (scenario==2) {
                        uint8_t header[16]={'T','D','U','1'};
                        Put32(header+4,1); Put32(header+8,1); Put32(header+12,RelayZIPLimit+1);
                        TDSend(connection,[NSData dataWithBytes:header length:16]);
                    }
                });
            });
            nw_connection_start(connection);
        });
        nw_listener_start(listener);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC),dispatch_get_main_queue(),^{ Require(NO,"Relay test timed out."); });
        CFRunLoopRun();
    }
}
