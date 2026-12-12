#import "PairService.h"
#import "Link.h"
#import "../Pairing/PairCrypto.h"

#ifndef TD_PAIR_TIMEOUT_SECONDS
#define TD_PAIR_TIMEOUT_SECONDS 8
#endif
#ifndef TD_PAIR_FAILURE_WINDOW_SECONDS
#define TD_PAIR_FAILURE_WINDOW_SECONDS 60
#endif
#ifndef TD_PAIR_FAILURE_LIMIT
#define TD_PAIR_FAILURE_LIMIT 6
#endif

enum { PairFrameLimit=512, PairPendingLimit=4 };
@class TDPairPeer;
@interface TDPairService ()
@property(nonatomic,copy) NSString *code;
@property(nonatomic,readwrite,copy) NSString *name;
@property(nonatomic) BOOL receiver;
@property(nonatomic,strong) NSData *secret;
@property(nonatomic,strong) nw_listener_t listener;
@property(nonatomic,strong) NSMutableSet<TDPairPeer *> *peers;
@property(nonatomic,strong) NSMutableArray<NSNumber *> *failures;
@property(nonatomic,copy) void (^status)(BOOL);
@property(nonatomic) NSUInteger epoch;
- (void)startOnPort:(const char *)port status:(void (^)(BOOL))status;
- (void)removePeer:(TDPairPeer *)peer failed:(BOOL)failed;
@end

static void PairRead(nw_connection_t link, void (^done)(NSData *)) {
    TDRead(link,2,^(NSData *header) {
        if (header.length!=2) { done(nil); return; }
        const uint8_t *p=header.bytes;
        uint32_t length=(uint32_t)p[0]<<8 | p[1];
        if (!length || length>PairFrameLimit) { done(nil); return; }
        TDRead(link,length,done);
    });
}
static NSData *PairFrame(const uint8_t *bytes, size_t length) {
    if (!length || length>PairFrameLimit) return nil;
    uint8_t header[2]={(uint8_t)(length>>8),(uint8_t)length};
    NSMutableData *data=[NSMutableData dataWithBytes:header length:2];
    [data appendBytes:bytes length:length];
    return [data copy];
}

@interface TDPairPeer : NSObject
@property(nonatomic,weak) TDPairService *owner;
@property(nonatomic,strong) nw_connection_t link;
@property(nonatomic) TDPake *pake;
@property(nonatomic) BOOL ended, ready, authenticated;
- (void)finish:(BOOL)failed;
- (void)roundOne;
@end
@implementation TDPairPeer
- (void)dealloc { if (_pake) TDPakeFree(_pake); }
- (void)finish:(BOOL)failed {
    if (_ended) return;
    _ended=YES;
    if (_pake) { TDPakeFree(_pake); _pake=NULL; }
    nw_connection_set_state_changed_handler(_link,nil);
    nw_connection_cancel(_link); _link=nil;
    [_owner removePeer:self failed:failed && !_authenticated];
}
- (void)roundOne {
    PairRead(_link,^(NSData *frame) {
        if (self.ended) return;
        if (!frame || !TDPakeRead1(self.pake,frame.bytes,frame.length)) { [self finish:YES]; return; }
        uint8_t out[PairFrameLimit];
        size_t length=TDPakeWrite1(self.pake,out);
        NSData *reply=PairFrame(out,length);
        if (!reply) { [self finish:YES]; return; }
        TDSend(self.link,reply);
        [self roundTwo];
    });
}
- (void)roundTwo {
    PairRead(_link,^(NSData *frame) {
        if (self.ended) return;
        if (!frame || !TDPakeRead2(self.pake,frame.bytes,frame.length)) { [self finish:YES]; return; }
        uint8_t out[PairFrameLimit];
        size_t length=TDPakeWrite2(self.pake,out);
        NSData *reply=PairFrame(out,length);
        if (!reply) { [self finish:YES]; return; }
        TDSend(self.link,reply);
        [self proof];
    });
}
- (void)proof {
    PairRead(_link,^(NSData *frame) {
        if (self.ended) return;
        uint8_t sealed[60];
        NSData *secret=self.owner.secret;
        if (frame.length!=32 || secret.length!=32 ||
            !TDPakeSeal(self.pake,frame.bytes,secret.bytes,sealed)) { [self finish:YES]; return; }
        self.authenticated=YES;
        NSData *reply=PairFrame(sealed,sizeof(sealed));
        CFDataRef retained=(__bridge_retained CFDataRef)reply;
        dispatch_data_t bytes=dispatch_data_create(reply.bytes,reply.length,
            dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{ CFRelease(retained); });
        nw_connection_send(self.link,bytes,NW_CONNECTION_FINAL_MESSAGE_CONTEXT,true,^(nw_error_t error) {
            if (self.ended) return;
            if (error) { [self finish:NO]; return; }
            // Keep the connection alive until the client consumes the sealed
            // response and closes, or the original bounded deadline expires.
            nw_connection_receive(self.link,1,1,^(__unused dispatch_data_t data,
                __unused nw_content_context_t context,__unused bool complete,__unused nw_error_t receiveError) {
                [self finish:NO];
            });
        });
    });
}
@end

@implementation TDPairService
- (instancetype)initWithCode:(NSString *)code secret:(NSString *)secret {
    self=[super init];
    if (!self) return nil;
    if (![code isKindOfClass:NSString.class] || code.length!=6 ||
        [code rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location!=NSNotFound ||
        ![secret isKindOfClass:NSString.class] || secret.length!=64 ||
        [secret rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location!=NSNotFound) return nil;
    uint8_t bytes[32];
    const char *text=secret.UTF8String;
    for (size_t i=0;i<32;i++) {
        unsigned a=text[2*i]>='a'?(unsigned)(text[2*i]-'a'+10):(unsigned)(text[2*i]-'0');
        unsigned b=text[2*i+1]>='a'?(unsigned)(text[2*i+1]-'a'+10):(unsigned)(text[2*i+1]-'0');
        bytes[i]=(uint8_t)(a*16+b);
    }
    _code=[code copy]; _secret=[NSData dataWithBytes:bytes length:sizeof(bytes)];
    memset(bytes,0,sizeof(bytes));
    _peers=[NSMutableSet new]; _failures=[NSMutableArray new];
    return self;
}
- (instancetype)initReceiverWithCode:(NSString *)code secret:(NSString *)secret {
    self=[self initWithCode:code secret:secret];
    if (self) _receiver=YES;
    return self;
}
- (void)start:(void (^)(BOOL))status { [self startOnPort:(_receiver ? "49823" : "49822") status:status]; }
- (void)startOnPort:(const char *)port status:(void (^)(BOOL))status {
    NSAssert(NSThread.isMainThread,@"Pair service must run on main.");
    [self stop];
    _status=[status copy];
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_only(parameters,true);
    _listener=nw_listener_create_with_port(port,parameters);
    if (!_listener) { if (_status) _status(NO); return; }
    NSUInteger epoch=_epoch;
    nw_listener_set_queue(_listener,dispatch_get_main_queue());
    NSString *local=NSHost.currentHost.localizedName;
    if (!local.length) local=@"Mac";
    // A Bonjour service label is bounded to 63 UTF-8 bytes. Keep the suffix
    // independent from the visible pairing code and the transport credential.
    NSMutableString *clean=[NSMutableString string];
    [local enumerateSubstringsInRange:NSMakeRange(0,local.length) options:NSStringEnumerationByComposedCharacterSequences
                         usingBlock:^(NSString *part,__unused NSRange range,__unused NSRange enclosing,BOOL *stop) {
        if ([part rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound) return;
        if ([[clean stringByAppendingString:part] lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>48) { *stop=YES; return; }
        [clean appendString:part];
    }];
    if (!clean.length) [clean appendString:@"Mac"];
    NSString *name=[NSString stringWithFormat:@"%@ · %@",clean,[NSUUID.UUID.UUIDString substringToIndex:6]];
    self.name=name;
    nw_listener_set_advertise_descriptor(_listener,
        nw_advertise_descriptor_create_bonjour_service(name.UTF8String,(_receiver ? "_twreceive._tcp" : "_twpair._tcp"),"local."));
    __weak TDPairService *weak=self;
    nw_listener_set_state_changed_handler(_listener,^(nw_listener_state_t state,__unused nw_error_t error) {
        TDPairService *service=weak;
        if (!service || service.epoch!=epoch) return;
        if (state==nw_listener_state_ready) { if (service.status) service.status(YES); }
        else if (state==nw_listener_state_failed) {
            void (^callback)(BOOL)=service.status;
            [service stop];
            if (callback) callback(NO);
        }
    });
    nw_listener_set_new_connection_handler(_listener,^(nw_connection_t link) {
        TDPairService *service=weak;
        if (!service || service.epoch!=epoch) { nw_connection_cancel(link); return; }
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
        while (service.failures.count && now-service.failures.firstObject.doubleValue>=TD_PAIR_FAILURE_WINDOW_SECONDS)
            [service.failures removeObjectAtIndex:0];
        if (service.peers.count>=PairPendingLimit || service.failures.count>=TD_PAIR_FAILURE_LIMIT) {
            nw_connection_cancel(link); return;
        }
        TDPairPeer *peer=[TDPairPeer new]; peer.owner=service; peer.link=link;
        peer.pake=TDPakeCreate(true,service.code.UTF8String);
        if (!peer.pake) { nw_connection_cancel(link); return; }
        [service.peers addObject:peer];
        nw_connection_set_queue(link,dispatch_get_main_queue());
        nw_connection_set_state_changed_handler(link,^(nw_connection_state_t state,__unused nw_error_t error) {
            if (state==nw_connection_state_ready && !peer.ready) { peer.ready=YES; [peer roundOne]; }
            else if (state==nw_connection_state_failed || state==nw_connection_state_cancelled) [peer finish:YES];
        });
        nw_connection_start(link);
        __weak TDPairPeer *weakPeer=peer;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,TD_PAIR_TIMEOUT_SECONDS*NSEC_PER_SEC),
            dispatch_get_main_queue(),^{ [weakPeer finish:YES]; });
    });
    nw_listener_start(_listener);
}
- (void)removePeer:(TDPairPeer *)peer failed:(BOOL)failed {
    if (failed) {
        while (_failures.count>=TD_PAIR_FAILURE_LIMIT) [_failures removeObjectAtIndex:0];
        [_failures addObject:@(NSProcessInfo.processInfo.systemUptime)];
    }
    [_peers removeObject:peer];
}
- (void)stop {
    NSAssert(NSThread.isMainThread,@"Pair service must run on main.");
    _epoch++;
    if (_listener) {
        nw_listener_set_new_connection_handler(_listener,nil);
        nw_listener_set_state_changed_handler(_listener,nil);
        nw_listener_cancel(_listener); _listener=nil;
    }
    for (TDPairPeer *peer in [_peers copy]) [peer finish:NO];
    _status=nil;
}
@end
