#define TD_PAIR_TIMEOUT_SECONDS 3
#define TD_PAIR_FAILURE_LIMIT 2
#import "../Host/PairService.m"

static TDPairService *service;
static NSString *code, *secret;
static int scenario;
static NSUInteger attemptEpoch;
static BOOL ended;
static nw_connection_t client;
static TDPake *pake;
static void Next(void);
static void Require(BOOL good,const char *message);
static void BoundsTest(void) {
    [service stop];
    service=[[TDPairService alloc] initWithCode:code secret:secret];
    [service startOnPort:"0" status:^(BOOL ready) {
        Require(ready,"Bound-test listener failed.");
        NSMutableArray *connections=[NSMutableArray new];
        NSString *port=[NSString stringWithFormat:@"%u",nw_listener_get_port(service.listener)];
        for (int i=0;i<5;i++) {
            nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
            nw_parameters_set_local_only(parameters,true);
            nw_connection_t link=nw_connection_create(nw_endpoint_create_host("127.0.0.1",port.UTF8String),parameters);
            nw_connection_set_queue(link,dispatch_get_main_queue());
            [connections addObject:link];
            nw_connection_start(link);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/2),dispatch_get_main_queue(),^{
            Require(service.peers.count==PairPendingLimit,"Pending attempts were not bounded.");
            [service stop];
            Require(service.peers.count==0,"Stopping left pending attempts.");
            for (nw_connection_t link in connections) nw_connection_cancel(link);
            puts("Pair service success, wrong code, frame bounds, stop, timeout, failed-attempt limit and pending limit passed");
            exit(0);
        });
    }];
}
static void Require(BOOL good,const char *message) {
    if (!good) { fprintf(stderr,"%s\n",message); exit(1); }
}
static void Finish(BOOL success) {
    if (ended) return;
    ended=YES;
    Require(NSThread.isMainThread,"Pairing callback left main.");
    Require(success==(scenario==0),"Unexpected pairing result.");
    nw_connection_set_state_changed_handler(client,nil);
    nw_connection_cancel(client); client=nil;
    if (pake) { TDPakeFree(pake); pake=NULL; }
    if (scenario!=5 && scenario!=6) { [service stop]; service=nil; }
    scenario++;
    dispatch_async(dispatch_get_main_queue(),^{ Next(); });
}
static void SendRound(size_t length,uint8_t *out) {
    NSData *frame=PairFrame(out,length);
    if (!frame) Finish(NO);
    else TDSend(client,frame);
}
static void Proof(void) {
    NSUInteger epoch=attemptEpoch;
    uint8_t proof[32];
    if (!TDPakeProof(pake,proof)) { Finish(NO); return; }
    TDSend(client,PairFrame(proof,32));
    PairRead(client,^(NSData *frame) {
        if (ended || epoch!=attemptEpoch) return;
        uint8_t bytes[32];
        if (frame.length!=60 || !TDPakeOpen(pake,frame.bytes,bytes)) { Finish(NO); return; }
        NSMutableString *hex=[NSMutableString new];
        for (int i=0;i<32;i++) [hex appendFormat:@"%02x",bytes[i]];
        Require([hex isEqual:secret],"Pairing changed the secret.");
        memset(bytes,0,sizeof(bytes));
        Finish(YES);
    });
}
static void RoundTwo(void) {
    NSUInteger epoch=attemptEpoch;
    uint8_t out[512]; size_t length=TDPakeWrite2(pake,out);
    SendRound(length,out);
    if (ended) return;
    PairRead(client,^(NSData *frame) {
        if (ended || epoch!=attemptEpoch) return;
        if (!frame || !TDPakeRead2(pake,frame.bytes,frame.length)) { Finish(NO); return; }
        Proof();
    });
}
static void Begin(void) {
    NSUInteger epoch=++attemptEpoch;
    ended=NO;
    NSString *port=[NSString stringWithFormat:@"%u",nw_listener_get_port(service.listener)];
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_only(parameters,true);
    client=nw_connection_create(nw_endpoint_create_host("127.0.0.1",port.UTF8String),parameters);
    nw_connection_set_queue(client,dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(client,^(nw_connection_state_t state,__unused nw_error_t error) {
        if (ended || epoch!=attemptEpoch) return;
        if (state==nw_connection_state_failed || state==nw_connection_state_cancelled) { Finish(NO); return; }
        if (state!=nw_connection_state_ready) return;
        if (scenario==2 || scenario==5 || scenario==6) {
            uint8_t header[]={2,1};
            TDSend(client,[NSData dataWithBytes:header length:2]);
            TDRead(client,1,^(__unused NSData *data){ if (!ended && epoch==attemptEpoch) Finish(NO); });
            return;
        }
        if (scenario==3) {
            [service stop];
            Require(service.peers.count==0,"Stop left pairing attempts alive.");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/2),dispatch_get_main_queue(),^{ if (!ended && epoch==attemptEpoch) Finish(NO); });
            TDRead(client,1,^(__unused NSData *data){ if (!ended && epoch==attemptEpoch) Finish(NO); });
            return;
        }
        if (scenario==4) {
            TDRead(client,1,^(__unused NSData *data){ if (!ended && epoch==attemptEpoch) Finish(NO); });
            return;
        }
        NSString *wrong=[code isEqualToString:@"999999"]?@"999998":@"999999";
        NSString *attempt=scenario==1?wrong:code;
        pake=TDPakeCreate(false,attempt.UTF8String);
        Require(pake!=NULL,"Cannot create client PAKE.");
        uint8_t out[512]; size_t length=TDPakeWrite1(pake,out);
        SendRound(length,out);
        if (ended) return;
        PairRead(client,^(NSData *frame) {
            if (ended) return;
            if (!frame || !TDPakeRead1(pake,frame.bytes,frame.length)) { Finish(NO); return; }
            RoundTwo();
        });
    });
    nw_connection_start(client);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (!ended && epoch==attemptEpoch) Require(NO,"Pairing attempt exceeded its deadline.");
    });
}
static void Next(void) {
    if (scenario==8) {
        BoundsTest();
        return;
    }
    if (service && (scenario==6 || scenario==7)) { Begin(); return; }
    service=[[TDPairService alloc] initWithCode:code secret:secret];
    Require(service!=nil,"Valid service initialization failed.");
    [service startOnPort:"0" status:^(BOOL ready) {
        Require(ready,"Pair listener failed.");
        Begin();
    }];
}
int main(void) {
    @autoreleasepool {
        code=[NSString stringWithFormat:@"%06u",arc4random_uniform(1000000)];
        uint8_t random[32]; arc4random_buf(random,sizeof(random));
        NSMutableString *hex=[NSMutableString new];
        for (int i=0;i<32;i++) [hex appendFormat:@"%02x",random[i]];
        secret=hex;
        Require(![[TDPairService alloc] initWithCode:@"１２３４５６" secret:secret],"Accepted non-ASCII code.");
        Require(![[TDPairService alloc] initWithCode:@"12345" secret:secret],"Accepted short code.");
        Require(![[TDPairService alloc] initWithCode:code secret:@"bad"],"Accepted invalid secret.");
        dispatch_async(dispatch_get_main_queue(),^{ Next(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,25*NSEC_PER_SEC),dispatch_get_main_queue(),^{ Require(NO,"Pair-service test timed out."); });
        CFRunLoopRun();
    }
}
