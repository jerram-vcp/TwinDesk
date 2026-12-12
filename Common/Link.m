#import "Link.h"
#import <CommonCrypto/CommonHMAC.h>
#import <Security/Security.h>
#import <Security/CipherSuite.h>

NSString *TDNewCode(void) {
    // Only this random session credential is used for the TLS connections.
    uint8_t bytes[32];
    arc4random_buf(bytes,sizeof(bytes));
    NSMutableString *secret=[NSMutableString stringWithCapacity:64];
    for (size_t i=0;i<sizeof(bytes);i++) [secret appendFormat:@"%02x",bytes[i]];
    memset_s(bytes,sizeof(bytes),0,sizeof(bytes));
    return secret;
}
NSString *TDNormalize(NSString *secret) {
    if (secret.length!=64 || strspn(secret.UTF8String,"0123456789abcdef")!=64) return nil;
    return secret;
}
NSString *TDSixDigits(void) {
    return [NSString stringWithFormat:@"%06u",arc4random_uniform(1000000)];
}
NSString *TDDigits(NSString *input) {
    NSCharacterSet *sep=[NSCharacterSet characterSetWithCharactersInString:@" -\t\n\r"];
    NSString *s=[[input componentsSeparatedByCharactersInSet:sep] componentsJoinedByString:@""];
    return s.length==6 && strspn(s.UTF8String,"0123456789")==6 ? s : nil;
}
nw_parameters_t TDParameters(NSString *code) {
    NSString *secret = TDNormalize(code);
    if (!secret) return nil;
    // Apple Network.framework's peer-to-peer sample uses the same PSK pattern.
    nw_parameters_t params = nw_parameters_create_secure_tcp(^(nw_protocol_options_t tls) {
        const char identity[] = "TwinDesk-v2";
        uint8_t hash[32];
        CCHmac(kCCHmacAlgSHA256, secret.UTF8String, 64, identity, sizeof(identity)-1, hash);
        sec_protocol_options_t opts = nw_tls_copy_sec_protocol_options(tls);
        sec_protocol_options_add_pre_shared_key(opts,
            dispatch_data_create(hash, sizeof(hash), NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT),
            dispatch_data_create(identity, sizeof(identity)-1, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT));
        sec_protocol_options_append_tls_ciphersuite(opts, (tls_ciphersuite_t)TLS_PSK_WITH_AES_128_GCM_SHA256);
        sec_protocol_options_set_max_tls_protocol_version(opts, tls_protocol_version_TLSv12);
    }, ^(nw_protocol_options_t tcp) {
        nw_tcp_options_set_no_delay(tcp, true);
        nw_tcp_options_set_enable_keepalive(tcp, true);
        nw_tcp_options_set_keepalive_idle_time(tcp, 5);
        nw_tcp_options_set_keepalive_interval(tcp, 2);
        nw_tcp_options_set_keepalive_count(tcp, 3);
        nw_tcp_options_set_retransmit_connection_drop_time(tcp, 10);
        nw_tcp_options_set_connection_timeout(tcp, 8);
    });
    nw_parameters_set_service_class(params, nw_service_class_interactive_video);
    nw_parameters_set_local_only(params, true);
    return params;
}

void TDSend(nw_connection_t c, NSData *data) {
    dispatch_data_t d = dispatch_data_create(data.bytes, data.length, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    nw_connection_send(c, d, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {
        if (error) nw_connection_cancel(c);
    });
}
// Chain the header and the immutable encoder output without constructing
// a second packet buffer. Dispatch owns the payload through the send.
void TDSendFrame(nw_connection_t c, NSData *data, BOOL key) {
    uint8_t header[TDHeaderSize];
    TDHeader(header,(uint32_t)data.length,key);
    dispatch_data_t prefix=dispatch_data_create(header,sizeof(header),NULL,DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    CFDataRef retained=(__bridge_retained CFDataRef)data;
    dispatch_data_t body=dispatch_data_create(data.bytes,data.length,
        dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{ CFRelease(retained); });
    nw_connection_send(c,dispatch_data_create_concat(prefix,body),NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT,
        true,^(nw_error_t error){ if (error) nw_connection_cancel(c); });
}
void TDByte(nw_connection_t c, uint8_t value) {
    TDSend(c, [NSData dataWithBytes:&value length:1]);
}
static void ReadMore(nw_connection_t c, NSMutableData *data, uint32_t remain, void (^done)(NSData *)) {
    // Ask for full small messages, or up to one 64 KiB batch. Preserve
    // fragmented-read handling on transports that return a shorter chunk.
    uint32_t batch = MIN(remain,65536u);
    nw_connection_receive(c, batch, remain, ^(dispatch_data_t part, nw_content_context_t ctx, bool final, nw_error_t error) {
        size_t bytes = part ? dispatch_data_get_size(part) : 0;
        if (error || !bytes || bytes > remain) { done(nil); return; }
        dispatch_data_apply(part, ^bool(dispatch_data_t region, size_t offset, const void *buf, size_t length) {
            [data appendBytes:buf length:length];
            return true;
        });
        if (bytes == remain) done(data);
        else if (final) done(nil);
        else ReadMore(c, data, remain - (uint32_t)bytes, done);
    });
}
void TDRead(nw_connection_t c, uint32_t length, void (^done)(NSData *)) {
    if (!length || length > TDMaxBytes) { done(nil); return; }
    ReadMore(c, [NSMutableData dataWithCapacity:length], length, done);
}
