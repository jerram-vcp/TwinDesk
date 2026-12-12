#import "Invitation.h"
#import "Link.h"
#include <netinet/in.h>
#include <net/if.h>

#ifndef TD_INVITATION_PORT
#define TD_INVITATION_PORT "49824"
#endif
#ifndef TD_INVITATION_TIMEOUT_SECONDS
#define TD_INVITATION_TIMEOUT_SECONDS 8
#endif

enum { InvitationBytes=73, InvitationPeerLimit=4 };
static const uint8_t InvitationMagic[8]={'T','W','I','N','V','1','\r','\n'};
static BOOL InvitationSecret(NSString *secret) {
    if (![secret isKindOfClass:NSString.class] || secret.length!=64) return NO;
    const char *text=secret.UTF8String;
    return text && strlen(text)==64 && strspn(text,"0123456789abcdef")==64;
}
static NSString *InvitationAddress(nw_connection_t link) {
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
            if (if_indextoname(v6->sin6_scope_id,interfaceName)) address=[address stringByAppendingFormat:@"%%%s",interfaceName];
            else address=[address stringByAppendingFormat:@"%%%u",v6->sin6_scope_id];
        }
    }
    return address.length ? address : nil;
}
@class TDInvitationPeer;
@interface TDInvitationService ()
@property(nonatomic,copy) NSString *secret;
@property(nonatomic,copy) void (^invitation)(NSString *,NSString *,NSInteger);
@property(nonatomic,copy) void (^status)(BOOL);
@property(nonatomic,strong) nw_listener_t listener;
@property(nonatomic,strong) NSMutableSet<TDInvitationPeer *> *peers;
@property(nonatomic) NSUInteger epoch;
@property(nonatomic) BOOL accepted;
@property(nonatomic,weak) TDInvitationPeer *reserved;
- (void)abandonedPeer:(TDInvitationPeer *)peer;
- (void)consume:(TDInvitationPeer *)peer address:(NSString *)address secret:(NSString *)secret side:(NSInteger)side;
@end
@interface TDInvitationPeer : NSObject
@property(nonatomic,weak) TDInvitationService *owner;
@property(nonatomic,strong) nw_connection_t link;
@property(nonatomic) BOOL ended, ready;
- (void)stop;
- (void)read;
@end
@implementation TDInvitationPeer
- (void)dealloc { if (_link) nw_connection_cancel(_link); }
- (void)stop {
    if (_ended) return;
    _ended=YES;
    if (_link) { nw_connection_set_state_changed_handler(_link,nil); nw_connection_cancel(_link); _link=nil; }
    TDInvitationService *owner=_owner;
    if (owner.reserved==self) [owner abandonedPeer:self];
    [owner.peers removeObject:self];
}
- (void)read {
    TDRead(_link,InvitationBytes,^(NSData *data) {
        if (self.ended) return;
        const uint8_t *bytes=data.bytes;
        if (data.length!=InvitationBytes || memcmp(bytes,InvitationMagic,sizeof InvitationMagic) ||
            (bytes[72]!=1 && bytes[72]!=2)) { [self stop]; return; }
        NSString *secret=[[NSString alloc] initWithBytes:bytes+8 length:64 encoding:NSASCIIStringEncoding];
        NSString *address=InvitationAddress(self.link);
        if (!InvitationSecret(secret) || !address.length) { [self stop]; return; }
        [self.owner consume:self address:address secret:secret side:bytes[72]];
    });
}
@end

@implementation TDInvitationService
- (instancetype)initWithSecret:(NSString *)pairingSecret invitation:(void (^)(NSString *,NSString *,NSInteger))received {
    self=[super init];
    if (!self || !InvitationSecret(pairingSecret) || !received) return nil;
    _secret=[pairingSecret copy]; _invitation=[received copy]; _peers=[NSMutableSet new];
    return self;
}
- (void)dealloc {
    if (_listener) nw_listener_cancel(_listener);
    for (TDInvitationPeer *peer in _peers.allObjects) { peer.owner=nil; [peer stop]; }
}
- (void)start:(void (^)(BOOL))status {
    NSAssert(NSThread.isMainThread,@"Invitation service must run on main.");
    [self stop]; _accepted=NO; _status=[status copy];
    nw_parameters_t parameters=TDParameters(_secret);
    if (!parameters) { if (_status) _status(NO); return; }
    _listener=nw_listener_create_with_port(TD_INVITATION_PORT,parameters);
    if (!_listener) { if (_status) _status(NO); return; }
    nw_listener_set_queue(_listener,dispatch_get_main_queue());
    NSUInteger epoch=_epoch;
    __weak TDInvitationService *weakSelf=self;
    nw_listener_set_state_changed_handler(_listener,^(nw_listener_state_t state,__unused nw_error_t error) {
        TDInvitationService *service=weakSelf;
        if (!service || service.epoch!=epoch) return;
        if (state==nw_listener_state_ready) { if (service.status) service.status(YES); }
        else if (state==nw_listener_state_failed) {
            void (^callback)(BOOL)=service.status;
            [service stop]; if (callback) callback(NO);
        }
    });
    nw_listener_set_new_connection_handler(_listener,^(nw_connection_t link) {
        TDInvitationService *service=weakSelf;
        if (!service || service.epoch!=epoch || service.accepted || service.peers.count>=InvitationPeerLimit) {
            nw_connection_cancel(link); return;
        }
        TDInvitationPeer *peer=[TDInvitationPeer new]; peer.owner=service; peer.link=link;
        [service.peers addObject:peer];
        nw_connection_set_queue(link,dispatch_get_main_queue());
        __weak TDInvitationPeer *weakPeer=peer;
        nw_connection_set_state_changed_handler(link,^(nw_connection_state_t state,__unused nw_error_t error) {
            TDInvitationPeer *current=weakPeer;
            if (!current || current.ended) return;
            if (state==nw_connection_state_ready && !current.ready) { current.ready=YES; [current read]; }
            else if (state==nw_connection_state_failed || state==nw_connection_state_cancelled) [current stop];
        });
        nw_connection_start(link);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,TD_INVITATION_TIMEOUT_SECONDS*NSEC_PER_SEC),
                       dispatch_get_main_queue(),^{ [weakPeer stop]; });
    });
    nw_listener_start(_listener);
}
- (void)consume:(TDInvitationPeer *)peer address:(NSString *)address secret:(NSString *)secret side:(NSInteger)side {
    if (_accepted || ![_peers containsObject:peer]) { [peer stop]; return; }
    _accepted=YES; _reserved=peer;
    // Reserve the invitation while acknowledging it. An interrupted send
    // notifies the Receiver to rotate its invitation and pairing credentials.
    for (TDInvitationPeer *other in _peers.allObjects) if (other!=peer) [other stop];
    const uint8_t acknowledgement=0xAC;
    dispatch_data_t reply=dispatch_data_create(&acknowledgement,1,NULL,DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    NSUInteger epoch=_epoch;
    __weak TDInvitationService *weakSelf=self;
    nw_connection_send(peer.link,reply,NW_CONNECTION_FINAL_MESSAGE_CONTEXT,true,^(nw_error_t error) {
        TDInvitationService *service=weakSelf;
        if (!service || service.epoch!=epoch || peer.ended) return;
        if (error) { [peer stop]; return; }
        service.reserved=nil;
        [peer stop];
        if (service.listener) {
            nw_listener_set_new_connection_handler(service.listener,nil);
            nw_listener_set_state_changed_handler(service.listener,nil);
            nw_listener_cancel(service.listener); service.listener=nil;
        }
        // Deliver only after the acknowledgement is handed to the transport.
        // The Receiver can now stop pairing and open its normal video session.
        if (service.invitation) service.invitation(address,secret,side);
    });
}
- (void)abandonedPeer:(TDInvitationPeer *)peer {
    if (_reserved!=peer) return;
    _reserved=nil;
    void (^callback)(BOOL)=_status;
    [self stop];
    if (callback) callback(NO);
}
- (void)stop {
    NSAssert(NSThread.isMainThread,@"Invitation service must run on main.");
    _epoch++; _reserved=nil;
    if (_listener) {
        nw_listener_set_new_connection_handler(_listener,nil);
        nw_listener_set_state_changed_handler(_listener,nil);
        nw_listener_cancel(_listener); _listener=nil;
    }
    for (TDInvitationPeer *peer in _peers.allObjects) [peer stop];
    _status=nil;
}
@end

@interface TDInvitationClient ()
@property(nonatomic,strong) nw_connection_t link;
@property(nonatomic,copy) void (^completion)(BOOL);
@property(nonatomic,strong) NSData *payload;
@property(nonatomic) NSUInteger epoch;
@property(nonatomic) BOOL ready;
@end
@implementation TDInvitationClient
- (void)dealloc { if (_link) nw_connection_cancel(_link); }
- (void)finish:(BOOL)accepted {
    void (^done)(BOOL)=_completion; _completion=nil; _epoch++; _payload=nil;
    if (_link) { nw_connection_set_state_changed_handler(_link,nil); nw_connection_cancel(_link); _link=nil; }
    if (done) done(accepted);
}
- (void)cancel { dispatch_async(dispatch_get_main_queue(),^{ [self finish:NO]; }); }
- (void)sendToAddress:(NSString *)receiverAddress pairingSecret:(NSString *)pairingSecret
       sessionSecret:(NSString *)sessionSecret side:(NSInteger)side done:(void (^)(BOOL))done {
    NSString *address=[receiverAddress copy], *pairing=[pairingSecret copy], *session=[sessionSecret copy];
    dispatch_async(dispatch_get_main_queue(),^{
        [self finish:NO]; self.completion=[done copy]; self.ready=NO;
        if (!done) return;
        if (![address isKindOfClass:NSString.class] || !address.length || address.length>1024 || !address.UTF8String ||
            address.length!=strlen(address.UTF8String) ||
            [address rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound ||
            !InvitationSecret(pairing) || !InvitationSecret(session) || (side!=1 && side!=2)) { [self finish:NO]; return; }
        nw_parameters_t parameters=TDParameters(pairing);
        nw_endpoint_t endpoint=nw_endpoint_create_host(address.UTF8String,TD_INVITATION_PORT);
        if (!parameters || !endpoint) { [self finish:NO]; return; }
        uint8_t bytes[InvitationBytes];
        memcpy(bytes,InvitationMagic,sizeof InvitationMagic); memcpy(bytes+8,session.UTF8String,64); bytes[72]=(uint8_t)side;
        self.payload=[NSData dataWithBytes:bytes length:sizeof bytes]; memset_s(bytes,sizeof bytes,0,sizeof bytes);
        self.link=nw_connection_create(endpoint,parameters);
        if (!self.link) { [self finish:NO]; return; }
        nw_connection_set_queue(self.link,dispatch_get_main_queue());
        NSUInteger epoch=self.epoch;
        __weak TDInvitationClient *weakSelf=self;
        nw_connection_set_state_changed_handler(self.link,^(nw_connection_state_t state,__unused nw_error_t error) {
            TDInvitationClient *client=weakSelf;
            if (!client || client.epoch!=epoch) return;
            if (state==nw_connection_state_ready && !client.ready) {
                client.ready=YES; TDSend(client.link,client.payload); client.payload=nil;
                TDRead(client.link,1,^(NSData *reply) {
                    TDInvitationClient *current=weakSelf;
                    if (!current || current.epoch!=epoch) return;
                    [current finish:reply.length==1 && ((const uint8_t *)reply.bytes)[0]==0xAC];
                });
            } else if (state==nw_connection_state_failed || state==nw_connection_state_cancelled) [client finish:NO];
        });
        nw_connection_start(self.link);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,TD_INVITATION_TIMEOUT_SECONDS*NSEC_PER_SEC),
                       dispatch_get_main_queue(),^{
            TDInvitationClient *client=weakSelf;
            if (client && client.epoch==epoch) [client finish:NO];
        });
    });
}
@end
