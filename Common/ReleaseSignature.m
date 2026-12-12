#import "ReleaseSignature.h"
#import <Security/Security.h>

static const unsigned char TDPublisherPoint[] = { 0x04, 0x24, 0xff, 0x48, 0x9b, 0x83, 0x29, 0xd8, 0xbe, 0xd7, 0xb6, 0xa1, 0x69, 0x1a, 0x67, 0xcf, 0x7a, 0x96, 0x66, 0xfd, 0x17, 0x23, 0x5d, 0xd8, 0x1d, 0xb7, 0x31, 0x3e, 0xb8, 0x30, 0x59, 0x2f, 0xf1, 0xa2, 0x18, 0xec, 0x4d, 0x0f, 0xd2, 0x0c, 0x31, 0x76, 0x40, 0x06, 0x50, 0x22, 0x0c, 0x30, 0xda, 0x40, 0xe9, 0xad, 0xad, 0x6b, 0x4e, 0x3c, 0xa2, 0xaf, 0x31, 0x04, 0x25, 0x3f, 0x00, 0x65, 0x29 };

// ECDSA's two integers must be positive, minimally encoded, nonzero scalars.
// Security.framework performs the curve order and cryptographic checks.
static BOOL TDCanonicalSignature(NSData *signature) {
    if (![signature isKindOfClass:NSData.class] || signature.length < 8 || signature.length > 72) return NO;
    const unsigned char *p = signature.bytes;
    size_t length = signature.length, offset = 2;
    if (p[0] != 0x30 || p[1] != length - 2) return NO;
    for (unsigned i = 0; i < 2; i++) {
        if (offset + 2 > length || p[offset++] != 0x02) return NO;
        size_t count = p[offset++];
        if (!count || count > 33 || count > length - offset) return NO;
        const unsigned char *integer = p + offset;
        if ((integer[0] & 0x80) ||
            (count > 1 && integer[0] == 0 && !(integer[1] & 0x80)) ||
            (count == 33 && integer[0] != 0)) return NO;
        unsigned char nonzero = 0;
        for (size_t j = 0; j < count; j++) nonzero |= integer[j];
        if (!nonzero) return NO;
        offset += count;
    }
    return offset == length;
}

BOOL TDVerifyRelease(NSData *rawManifest, NSData *signature) {
    if (![rawManifest isKindOfClass:NSData.class] || !rawManifest.length ||
        rawManifest.length > 64 * 1024 || !TDCanonicalSignature(signature)) return NO;
    NSData *publicPoint = [NSData dataWithBytes:TDPublisherPoint length:sizeof TDPublisherPoint];
    NSDictionary *attributes = @{
        (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeECSECPrimeRandom,
        (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPublic,
        (__bridge id)kSecAttrKeySizeInBits: @256
    };
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)publicPoint,
                                       (__bridge CFDictionaryRef)attributes, NULL);
    if (!key) return NO;
    BOOL supported = SecKeyIsAlgorithmSupported(key, kSecKeyOperationTypeVerify,
                                                kSecKeyAlgorithmECDSASignatureMessageX962SHA256);
    BOOL valid = supported && SecKeyVerifySignature(key,
        kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
        (__bridge CFDataRef)rawManifest, (__bridge CFDataRef)signature, NULL);
    CFRelease(key);
    return valid;
}
