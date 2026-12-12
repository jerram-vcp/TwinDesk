#pragma once
#import <Foundation/Foundation.h>

// Exactly latest.json, latest.sig and TwinDesk-Receiver.zip, authenticated by
// the publisher signature and the Receiver SHA-256 in that signed manifest.
BOOL TDCacheReceiverUpdate(NSDictionary<NSString *, NSData *> *files);
NSDictionary<NSString *, NSData *> *TDCachedReceiverUpdate(void);
// Use a verified disk cache first, otherwise the signed three-file package
// embedded in the running Host app. This fallback never requires a disk write.
NSDictionary<NSString *, NSData *> *TDLocalReceiverUpdate(void);
