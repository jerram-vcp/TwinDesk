#import "PairClient.h"
#import "Link.h"
#import "../Pairing/PairCrypto.h"
#include <netinet/in.h>
#include <net/if.h>

#ifndef TD_PAIR_CLIENT_TIMEOUT_SECONDS
#define TD_PAIR_CLIENT_TIMEOUT_SECONDS 15
#endif
#ifndef TD_PAIR_ATTEMPT_TIMEOUT_SECONDS
#define TD_PAIR_ATTEMPT_TIMEOUT_SECONDS 7
#endif
#ifndef TD_PAIR_PORT
#define TD_PAIR_PORT "49822"
#endif

enum { PairClientFrameLimit=512, PairClientParallelLimit=4, PairClientEndpointLimit=32 };
@class TDPairAttempt;
@interface TDPairClient ()
@property(nonatomic,strong) nw_browser_t browser;
@property(nonatomic,strong) NSMutableArray *seen, *pending;
@property(nonatomic,strong) NSMutableSet<TDPairAttempt *> *attempts;
@property(nonatomic,copy) NSString *code;
@property(nonatomic,copy) void (^completion)(NSString *, NSString *);
@property(nonatomic) NSUInteger epoch;
@property(nonatomic) BOOL manual;
- (void)finishAddress:(NSString *)address secret:(NSString *)secret;
- (void)addEndpoint:(nw_endpoint_t)endpoint;
- (void)pump;
- (void)removeAttempt:(TDPairAttempt *)attempt;
@end

static void PairClientRead(nw_connection_t link, void (^done)(NSData *)) {
    TDRead(link,2,^(NSData *header) {
        if (header.length!=2) { done(nil); return; }
        const uint8_t *p=header.bytes;
        uint32_t length=(uint32_t)p[0]<<8 | p[1];
        if (!length || length>PairClientFrameLimit) { done(nil); return; }
        TDRead(link,length,done);
    });
}
static NSData *PairClientFrame(const uint8_t *bytes, size_t length) {
    if (!length || length>PairClientFrameLimit) return nil;
    uint8_t header[2]={(uint8_t)(length>>8),(uint8_t)length};
    NSMutableData *data=[NSMutableData dataWithBytes:header length:2];
    [data appendBytes:bytes length:length];
    return [data copy];
}
static void PairClientWipe(void *bytes, size_t length) {
    volatile uint8_t *p=bytes; while (length--) *p++=0;
}
static NSArray *PairClientEndpointKey(nw_endpoint_t endpoint) {
    switch (nw_endpoint_get_type(endpoint)) {
        case nw_endpoint_type_host: {
            const char *name=nw_endpoint_get_hostname(endpoint);
            NSString *host=name ? [NSString stringWithUTF8String:name] : nil;
            return host ? @[@1,host,@(nw_endpoint_get_port(endpoint))] : nil;
        }
        case nw_endpoint_type_bonjour_service: {
            const char *n=nw_endpoint_get_bonjour_service_name(endpoint);
            const char *t=nw_endpoint_get_bonjour_service_type(endpoint);
            const char *d=nw_endpoint_get_bonjour_service_domain(endpoint);
            NSString *name=n ? [NSString stringWithUTF8String:n] : nil;
            NSString *type=t ? [NSString stringWithUTF8String:t] : nil;
            NSString *domain=d ? [NSString stringWithUTF8String:d] : nil;
            return name && type && domain ? @[@2,name,type,domain] : nil;
        }
        case nw_endpoint_type_address: {
            const struct sockaddr *address=nw_endpoint_get_address(endpoint);
            if (!address || !address->sa_len) return nil;
            return @[@3,[NSData dataWithBytes:address length:address->sa_len]];
        }
        default: return nil;
    }
}
static BOOL PairClientCode(NSString *code) {
    if (![code isKindOfClass:NSString.class] || code.length!=6) return NO;
    for (NSUInteger i=0;i<6;i++) { unichar c=[code characterAtIndex:i]; if (c<'0' || c>'9') return NO; }
    return YES;
}
static NSString *PairClientAddress(nw_connection_t link) {
    nw_path_t path=nw_connection_copy_current_path(link);
    nw_endpoint_t endpoint=path ? nw_path_copy_effective_remote_endpoint(path) : nil;
    if (!endpoint || nw_endpoint_get_type(endpoint)!=nw_endpoint_type_address) return nil;
    char *text=nw_endpoint_copy_address_string(endpoint);
    NSString *address=text ? [NSString stringWithUTF8String:text] : nil;
    free(text);
    const struct sockaddr *socketAddress=nw_endpoint_get_address(endpoint);
    if (address.length && socketAddress && socketAddress->sa_family==AF_INET6) {
        const struct sockaddr_in6 *v6=(const struct sockaddr_in6 *)socketAddress;
        if (v6->sin6_scope_id && [address rangeOfString:@"%"].location==NSNotFound) {
            char interfaceName[IF_NAMESIZE];
            if (if_indextoname(v6->sin6_scope_id,interfaceName))
                address=[address stringByAppendingFormat:@"%%%s",interfaceName];
            else address=[address stringByAppendingFormat:@"%%%u",v6->sin6_scope_id];
        }
    }
    return address.length ? address : nil;
}

@interface TDPairAttempt : NSObject
@property(nonatomic,weak) TDPairClient *owner;
@property(nonatomic,strong) nw_connection_t link;
@property(nonatomic) TDPake *pake;
@property(nonatomic) BOOL ended, ready;
- (void)start:(nw_endpoint_t)endpoint code:(NSString *)code;
- (void)stop;
@end
@implementation TDPairAttempt
- (void)dealloc { if (_pake) TDPakeFree(_pake); if (_link) nw_connection_cancel(_link); }
- (void)stop {
    if (_ended) return;
    _ended=YES;
    if (_pake) { TDPakeFree(_pake); _pake=NULL; }
    if (_link) { nw_connection_set_state_changed_handler(_link,nil); nw_connection_cancel(_link); _link=nil; }
    [_owner removeAttempt:self];
}
- (void)roundOne {
    uint8_t out[PairClientFrameLimit];
    size_t length=TDPakeWrite1(_pake,out);
    NSData *frame=PairClientFrame(out,length);
    if (!frame) { [self stop]; return; }
    TDSend(_link,frame);
    PairClientRead(_link,^(NSData *reply) {
        if (self.ended) return;
        if (!reply || !TDPakeRead1(self.pake,reply.bytes,reply.length)) { [self stop]; return; }
        [self roundTwo];
    });
}
- (void)roundTwo {
    uint8_t out[PairClientFrameLimit];
    size_t length=TDPakeWrite2(_pake,out);
    NSData *frame=PairClientFrame(out,length);
    if (!frame) { [self stop]; return; }
    TDSend(_link,frame);
    PairClientRead(_link,^(NSData *reply) {
        if (self.ended) return;
        if (!reply || !TDPakeRead2(self.pake,reply.bytes,reply.length)) { [self stop]; return; }
        [self authenticate];
    });
}
- (void)authenticate {
    uint8_t proof[32];
    if (!TDPakeProof(_pake,proof)) { [self stop]; return; }
    TDSend(_link,PairClientFrame(proof,sizeof(proof)));
    PairClientWipe(proof,sizeof(proof));
    PairClientRead(_link,^(NSData *reply) {
        if (self.ended) return;
        uint8_t secret[32]={0};
        if (reply.length!=60 || !TDPakeOpen(self.pake,reply.bytes,secret)) {
            PairClientWipe(secret,sizeof(secret)); [self stop]; return;
        }
        NSString *address=PairClientAddress(self.link);
        if (!address) { PairClientWipe(secret,sizeof(secret)); [self stop]; return; }
        char hex[65]; const char alphabet[]="0123456789abcdef";
        for (unsigned i=0;i<32;i++) { hex[i*2]=alphabet[secret[i]>>4]; hex[i*2+1]=alphabet[secret[i]&15]; }
        hex[64]=0;
        NSString *encoded=[NSString stringWithUTF8String:hex];
        PairClientWipe(secret,sizeof(secret)); PairClientWipe(hex,sizeof(hex));
        [self.owner finishAddress:address secret:encoded];
    });
}
- (void)start:(nw_endpoint_t)endpoint code:(NSString *)code {
    _pake=TDPakeCreate(false,code.UTF8String);
    if (!_pake) { [self stop]; return; }
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,^(nw_protocol_options_t tcp) {
        nw_tcp_options_set_no_delay(tcp,true);
        nw_tcp_options_set_connection_timeout(tcp,5);
    });
    nw_parameters_set_local_only(parameters,true);
    _link=nw_connection_create(endpoint,parameters);
    if (!_link) { [self stop]; return; }
    nw_connection_set_queue(_link,dispatch_get_main_queue());
    __weak TDPairAttempt *weakSelf=self;
    nw_connection_set_state_changed_handler(_link,^(nw_connection_state_t state, __unused nw_error_t error) {
        TDPairAttempt *peer=weakSelf;
        if (!peer || peer.ended) return;
        if (state==nw_connection_state_ready && !peer.ready) { peer.ready=YES; [peer roundOne]; }
        else if (state==nw_connection_state_failed || state==nw_connection_state_cancelled) [peer stop];
    });
    nw_connection_start(_link);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(TD_PAIR_ATTEMPT_TIMEOUT_SECONDS*NSEC_PER_SEC)),
                   dispatch_get_main_queue(),^{ [weakSelf stop]; });
}
@end

@implementation TDPairClient
- (void)dealloc {
    if (_browser) nw_browser_cancel(_browser);
    for (TDPairAttempt *attempt in _attempts.allObjects) { attempt.owner=nil; [attempt stop]; }
}
- (void)finishAddress:(NSString *)address secret:(NSString *)secret {
    void (^done)(NSString *,NSString *)=_completion;
    _completion=nil; _epoch++; _code=nil;
    if (_browser) { nw_browser_cancel(_browser); _browser=nil; }
    NSArray *active=_attempts.allObjects;
    [_attempts removeAllObjects]; [_pending removeAllObjects]; [_seen removeAllObjects];
    for (TDPairAttempt *attempt in active) { attempt.owner=nil; [attempt stop]; }
    if (done) done(address,secret);
}
- (void)cancel { dispatch_async(dispatch_get_main_queue(),^{ [self finishAddress:nil secret:nil]; }); }
- (void)removeAttempt:(TDPairAttempt *)attempt {
    [_attempts removeObject:attempt];
    [self pump];
}
- (void)pump {
    if (!_completion) return;
    while (_pending.count && _attempts.count<PairClientParallelLimit) {
        nw_endpoint_t endpoint=_pending.firstObject; [_pending removeObjectAtIndex:0];
        TDPairAttempt *attempt=[TDPairAttempt new]; attempt.owner=self;
        [_attempts addObject:attempt]; [attempt start:endpoint code:_code];
    }
    if (_manual && !_pending.count && !_attempts.count) [self finishAddress:nil secret:nil];
}
- (void)addEndpoint:(nw_endpoint_t)endpoint {
    if (!_completion || !endpoint || _seen.count>=PairClientEndpointLimit) return;
    NSArray *key=PairClientEndpointKey(endpoint);
    if (!key || [_seen containsObject:key]) return;
    [_seen addObject:key]; [_pending addObject:endpoint]; [self pump];
}
- (BOOL)begin:(NSString *)digits done:(void (^)(NSString *,NSString *))done {
    [self finishAddress:nil secret:nil];
    if (!done) return NO;
    _completion=[done copy];
    if (!PairClientCode(digits)) { [self finishAddress:nil secret:nil]; return NO; }
    _code=[digits copy]; _seen=[NSMutableArray array]; _pending=[NSMutableArray array]; _attempts=[NSMutableSet set];
    NSUInteger epoch=_epoch;
    __weak TDPairClient *weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(TD_PAIR_CLIENT_TIMEOUT_SECONDS*NSEC_PER_SEC)),
                   dispatch_get_main_queue(),^{
        TDPairClient *client=weakSelf;
        if (client && client.epoch==epoch) [client finishAddress:nil secret:nil];
    });
    return YES;
}
- (void)startWithCode:(NSString *)digits endpoint:(nw_endpoint_t)selected done:(void (^)(NSString *,NSString *))done {
    NSString *code=[digits copy];
    nw_endpoint_t endpoint=selected;
    dispatch_async(dispatch_get_main_queue(),^{
        if (![self begin:code done:done]) return;
        self.manual=YES;
        if (!endpoint || !PairClientEndpointKey(endpoint)) { [self finishAddress:nil secret:nil]; return; }
        [self addEndpoint:endpoint];
    });
}
- (void)startWithCode:(NSString *)digits address:(NSString *)manual done:(void (^)(NSString *,NSString *))done {
    NSString *copiedDigits=[digits copy], *copiedManual=[manual copy];
    dispatch_async(dispatch_get_main_queue(),^{
        if (![self begin:copiedDigits done:done]) return;
        if (copiedManual && ![copiedManual isKindOfClass:NSString.class]) { [self finishAddress:nil secret:nil]; return; }
        NSString *address=[copiedManual stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        self.manual=address.length>0;
        if (self.manual) {
            if (address.length>1024 || [address rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound ||
                !address.UTF8String || address.length!=strlen(address.UTF8String)) { [self finishAddress:nil secret:nil]; return; }
            nw_endpoint_t endpoint=nw_endpoint_create_host(address.UTF8String,TD_PAIR_PORT);
            if (!endpoint) { [self finishAddress:nil secret:nil]; return; }
            [self addEndpoint:endpoint]; return;
        }
        nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
        nw_parameters_set_local_only(parameters,true);
        self.browser=nw_browser_create(nw_browse_descriptor_create_bonjour_service("_twpair._tcp","local."),parameters);
        if (!self.browser) { [self finishAddress:nil secret:nil]; return; }
        nw_browser_set_queue(self.browser,dispatch_get_main_queue());
        __weak TDPairClient *weakSelf=self;
        NSUInteger epoch=self.epoch;
        nw_browser_set_browse_results_changed_handler(self.browser,^(__unused nw_browse_result_t oldResult,
                  nw_browse_result_t result,__unused bool complete) {
            TDPairClient *client=weakSelf;
            if (!client || client.epoch!=epoch || !result) return;
            [client addEndpoint:nw_browse_result_copy_endpoint(result)];
        });
        nw_browser_set_state_changed_handler(self.browser,^(nw_browser_state_t state,__unused nw_error_t error) {
            TDPairClient *client=weakSelf;
            if (client && client.epoch==epoch && state==nw_browser_state_failed) [client finishAddress:nil secret:nil];
        });
        nw_browser_start(self.browser);
    });
}
#ifdef TD_PAIR_CLIENT_TESTING
- (void)startWithCode:(NSString *)digits endpoints:(NSArray *)endpoints done:(void (^)(NSString *,NSString *))done {
    dispatch_async(dispatch_get_main_queue(),^{
        if (![self begin:digits done:done]) return;
        self.manual=YES;
        // Enqueue every candidate before pumping so a failed first endpoint does
        // not complete the operation before the rest have been considered.
        for (nw_endpoint_t endpoint in endpoints) {
            NSArray *key=PairClientEndpointKey(endpoint);
            if (key && ![self.seen containsObject:key] && self.seen.count<PairClientEndpointLimit) {
                [self.seen addObject:key]; [self.pending addObject:endpoint];
            }
        }
        [self pump];
    });
}
#endif
@end
