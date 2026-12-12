#import "UpdateRelay.h"
#import "Link.h"
#ifndef TD_UPDATE_TIMEOUT_SECONDS
#define TD_UPDATE_TIMEOUT_SECONDS 30
#endif

enum { RelayManifestLimit=8192, RelaySignatureLimit=128, RelayZIPLimit=1024*1024-1 };
static NSArray<NSString *> *RelayNames(void) {
    return @[@"latest.json",@"latest.sig",@"TwinDesk-Receiver.zip"];
}
static void Put32(uint8_t *p, uint32_t n) {
    p[0]=n>>24; p[1]=n>>16; p[2]=n>>8; p[3]=n;
}
static uint32_t Get32(const uint8_t *p) {
    return (uint32_t)p[0]<<24 | (uint32_t)p[1]<<16 | (uint32_t)p[2]<<8 | p[3];
}
void TDSendReceiverUpdate(nw_connection_t link, NSDictionary<NSString *,NSData *> *files) {
    if (!link) return;
    uint32_t limits[]={RelayManifestLimit,RelaySignatureLimit,RelayZIPLimit};
    BOOL valid=[files isKindOfClass:NSDictionary.class] && files.count==3;
    NSArray *names=RelayNames();
    for (NSUInteger i=0; i<3; i++) {
        id data=valid?files[names[i]]:nil;
        if (![data isKindOfClass:NSData.class] || ![data length] || [data length]>limits[i]) valid=NO;
    }
    uint8_t header[16]={'T','D','U','1'};
    for (NSUInteger i=0; i<3; i++) Put32(header+4+i*4,valid?(uint32_t)[files[names[i]] length]:0);
    NSMutableData *payload=[NSMutableData dataWithBytes:header length:sizeof(header)];
    if (valid) for (NSString *name in names) [payload appendData:files[name]];
    NSData *immutable=[payload copy];
    CFDataRef retained=(__bridge_retained CFDataRef)immutable;
    dispatch_data_t bytes=dispatch_data_create(immutable.bytes,immutable.length,
        dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{ CFRelease(retained); });
    nw_connection_send(link,bytes,NW_CONNECTION_FINAL_MESSAGE_CONTEXT,true,^(nw_error_t error) {
        if (error) nw_connection_cancel(link);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,TD_UPDATE_TIMEOUT_SECONDS*NSEC_PER_SEC),
        dispatch_get_main_queue(),^{ nw_connection_cancel(link); });
}

@interface TDUpdateReceiver : NSObject
@property(nonatomic,strong) nw_connection_t link;
@property(nonatomic,copy) void (^done)(NSDictionary<NSString *,NSData *> *);
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSData *> *files;
@property(nonatomic) NSUInteger index;
@property(nonatomic) BOOL ended, started;
@property(nonatomic) uint32_t jsonLength, signatureLength, zipLength;
@end
@implementation TDUpdateReceiver
- (void)finish:(NSDictionary *)files {
    if (_ended) return;
    _ended=YES;
    void (^done)(NSDictionary *)=_done;
    _done=nil;
    nw_connection_set_state_changed_handler(_link,nil);
    nw_connection_cancel(_link);
    _link=nil;
    _files=nil;
    if (done) done(files);
}
- (void)readBody {
    if (_ended) return;
    if (_index==3) { [self finish:[_files copy]]; return; }
    uint32_t lengths[]={_jsonLength,_signatureLength,_zipLength};
    uint32_t length=lengths[_index];
    // TDRead enforces its own 8 MiB cap, so transfer the larger archive using
    // individually bounded reads rather than increasing the video protocol cap.
    NSMutableData *data=[NSMutableData dataWithCapacity:length];
    [self readChunk:data remaining:length];
}
- (void)readChunk:(NSMutableData *)data remaining:(uint32_t)remaining {
    if (_ended) return;
    uint32_t count=MIN(remaining,65536u);
    TDRead(_link,count,^(NSData *chunk) {
        if (self.ended) return;
        if (chunk.length!=count) { [self finish:nil]; return; }
        [data appendData:chunk];
        if (remaining==count) {
            self.files[RelayNames()[self.index]]=[data copy];
            self.index++;
            [self readBody];
        } else [self readChunk:data remaining:remaining-count];
    });
}
- (void)readHeader {
    TDByte(_link,TDUpdateOffer);
    TDRead(_link,16,^(NSData *data) {
        if (self.ended) return;
        if (data.length!=16 || memcmp(data.bytes,"TDU1",4)) { [self finish:nil]; return; }
        const uint8_t *p=data.bytes;
        self.jsonLength=Get32(p+4); self.signatureLength=Get32(p+8); self.zipLength=Get32(p+12);
        if (!self.jsonLength || self.jsonLength>RelayManifestLimit ||
            !self.signatureLength || self.signatureLength>RelaySignatureLimit ||
            !self.zipLength || self.zipLength>RelayZIPLimit) { [self finish:nil]; return; }
        self.files=[NSMutableDictionary new];
        [self readBody];
    });
}
@end

static nw_connection_t ReceiveEndpoint(nw_endpoint_t endpoint, NSString *code,
    void (^done)(NSDictionary<NSString *,NSData *> *)) {
    nw_parameters_t parameters=TDParameters(code);
    if (!endpoint || !parameters) {
        dispatch_async(dispatch_get_main_queue(),^{ if (done) done(nil); });
        return nil;
    }
    nw_connection_t link=nw_connection_create(endpoint,parameters);
    if (!link) {
        dispatch_async(dispatch_get_main_queue(),^{ if (done) done(nil); });
        return nil;
    }
    TDUpdateReceiver *receiver=[TDUpdateReceiver new]; receiver.link=link; receiver.done=done;
    nw_connection_set_queue(link,dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(link,^(nw_connection_state_t state,__unused nw_error_t error) {
        if (state==nw_connection_state_ready && !receiver.started) {
            receiver.started=YES; [receiver readHeader];
        } else if (state==nw_connection_state_failed || state==nw_connection_state_cancelled)
            [receiver finish:nil];
    });
    nw_connection_start(link);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,TD_UPDATE_TIMEOUT_SECONDS*NSEC_PER_SEC),
        dispatch_get_main_queue(),^{ [receiver finish:nil]; });
    return link;
}
nw_connection_t TDReceiveUpdate(NSString *address, NSString *code,
    void (^done)(NSDictionary<NSString *,NSData *> *)) {
    NSString *host=[(address ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    BOOL invalid=!host.length || host.length>253 || [host containsString:@"/"] ||
        [host rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound ||
        host.length!=strlen(host.UTF8String);
    nw_endpoint_t endpoint=nil;
    if (!invalid) endpoint=nw_endpoint_create_host(host.UTF8String,TD_PORT);
    return ReceiveEndpoint(endpoint,code,done);
}
