#pragma once
#import <Foundation/Foundation.h>
// Verifies an exact manifest byte sequence against the publisher key in this app.
// signature must contain one canonical binary DER ECDSA P-256 signature.
BOOL TDVerifyRelease(NSData *rawManifest, NSData *signature);
