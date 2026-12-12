#import "../Common/ReleaseSignature.h"
#import <Foundation/Foundation.h>
#include <stdio.h>

static unsigned failures = 0;
static void Check(BOOL condition, const char *name) {
    if (!condition) { fprintf(stderr, "FAIL %s\n", name); failures++; }
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4) return 2;
        NSData *manifest = [NSData dataWithContentsOfFile:@(argv[1])];
        NSData *signature = [NSData dataWithContentsOfFile:@(argv[2])];
        NSData *otherSignature = [NSData dataWithContentsOfFile:@(argv[3])];
        Check(TDVerifyRelease(manifest, signature), "publisher signature accepted");
        NSMutableData *modified = [manifest mutableCopy];
        unsigned char *bytes = modified.mutableBytes;
        bytes[0] ^= 1;
        Check(!TDVerifyRelease(modified, signature), "manifest tampering rejected");
        modified = [signature mutableCopy];
        bytes = modified.mutableBytes;
        bytes[modified.length - 1] ^= 1;
        Check(!TDVerifyRelease(manifest, modified), "signature tampering rejected");
        Check(!TDVerifyRelease(manifest, otherSignature), "untrusted key rejected");
        modified = [signature mutableCopy];
        [modified appendBytes:"\0" length:1];
        Check(!TDVerifyRelease(manifest, modified), "trailing data rejected");
        for (NSUInteger length = 0; length < signature.length; length++) {
            Check(!TDVerifyRelease(manifest, [signature subdataWithRange:NSMakeRange(0, length)]), "truncation rejected");
        }
        const unsigned char invalid[][8] = {
            {0x30, 6, 2, 1, 0, 2, 1, 1},
            {0x30, 6, 2, 1, 0x80, 2, 1, 1},
            {0x30, 0x80, 2, 1, 1, 2, 1, 1}
        };
        for (unsigned i = 0; i < sizeof invalid / sizeof invalid[0]; i++) {
            Check(!TDVerifyRelease(manifest, [NSData dataWithBytes:invalid[i] length:8]), "invalid DER rejected");
        }
        const unsigned char padded[] = {0x30, 7, 2, 2, 0, 1, 2, 1, 1};
        Check(!TDVerifyRelease(manifest, [NSData dataWithBytes:padded length:sizeof padded]), "nonminimal DER rejected");
        Check(!TDVerifyRelease(nil, signature), "missing manifest rejected");
        Check(!TDVerifyRelease([NSData data], signature), "empty manifest rejected");
        Check(!TDVerifyRelease([NSMutableData dataWithLength:65537], signature), "oversize manifest rejected");
        Check(!TDVerifyRelease(manifest, nil), "missing signature rejected");
        if (!failures) puts("Release signature verification passed.");
        return failures ? 1 : 0;
    }
}
