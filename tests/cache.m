#import "../Common/UpdateCache.h"
#import <Foundation/Foundation.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdio.h>

static unsigned failures;
static void Check(BOOL ok, const char *label) { if (!ok) { failures++; fprintf(stderr,"FAIL %s\n",label); } }
static NSDictionary *Fixture(NSString *directory) {
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"latest.json",@"latest.sig",@"TwinDesk-Receiver.zip"]) {
        NSData *data = [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:name]];
        if (!data) return nil;
        files[name] = data;
    }
    return files;
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *root = @(argv[1]), *path = @(argv[2]);
        NSDictionary *first = Fixture([root stringByAppendingPathComponent:@"one"]);
        NSDictionary *second = Fixture([root stringByAppendingPathComponent:@"two"]);
        NSDictionary *conflict = Fixture([root stringByAppendingPathComponent:@"conflict"]);
        Check(first && second && conflict, "fixtures present");
        Check(!TDCachedReceiverUpdate(), "empty cache returns nil");
        Check(TDCacheReceiverUpdate(first), "valid update persisted");
        Check([TDCachedReceiverUpdate() isEqual:first], "three files round trip");
        struct stat info;
        Check(!stat(path.fileSystemRepresentation, &info) && (info.st_mode & 0777) == 0600, "private cache file");
        id plist = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:path]
               options:0 format:NULL error:NULL];
        Check([plist isEqual:first] && [plist count] == 3, "only three assets persisted");
        Check(TDCacheReceiverUpdate(first), "same update reused");
        NSMutableDictionary *bad = [first mutableCopy];
        bad[@"secret"] = [@"test" dataUsingEncoding:NSUTF8StringEncoding];
        Check(!TDCacheReceiverUpdate(bad), "extra values rejected");
        [bad removeAllObjects]; [bad addEntriesFromDictionary:first];
        [bad removeObjectForKey:@"latest.sig"];
        Check(!TDCacheReceiverUpdate(bad), "missing signature rejected");
        for (NSString *key in first) {
            bad = [first mutableCopy]; bad[key] = @"not data";
            Check(!TDCacheReceiverUpdate(bad), "wrong asset type rejected");
            bad = [first mutableCopy]; bad[key] = [NSData data];
            Check(!TDCacheReceiverUpdate(bad), "empty asset rejected");
            NSMutableData *changed = [first[key] mutableCopy];
            ((unsigned char *)changed.mutableBytes)[changed.length-1] ^= 1;
            bad = [first mutableCopy]; bad[key] = changed;
            Check(!TDCacheReceiverUpdate(bad), "tampered asset rejected");
            NSUInteger limit = [key isEqual:@"latest.json"] ? 8192 : [key isEqual:@"latest.sig"] ? 128 : 1048576;
            bad = [first mutableCopy]; bad[key] = [NSMutableData dataWithLength:limit+1];
            Check(!TDCacheReceiverUpdate(bad), "asset limit enforced");
        }
        Check([TDCachedReceiverUpdate() isEqual:first], "rejected changes preserve cache");
        Check(TDCacheReceiverUpdate(second), "newer update accepted");
        Check(!TDCacheReceiverUpdate(first), "downgrade rejected");
        Check(!TDCacheReceiverUpdate(conflict), "same-version different digest rejected");
        Check([TDCachedReceiverUpdate() isEqual:second], "latest update retained");
        for (NSString *directory in @[@"bad-version",@"bad-hash",@"bad-utf8",@"bad-json",@"wrong-key"]) {
            Check(!TDCacheReceiverUpdate(Fixture([root stringByAppendingPathComponent:directory])), "signed invalid manifest rejected");
        }
        // Every disk read authenticates the contents again.
        NSMutableDictionary *corrupted = [second mutableCopy];
        corrupted[@"TwinDesk-Receiver.zip"] = [@"changed" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *encoded = [NSPropertyListSerialization dataWithPropertyList:corrupted
             format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        Check([encoded writeToFile:path atomically:YES], "corrupted disk fixture written");
        Check(!TDCachedReceiverUpdate(), "disk corruption rejected");
        Check(TDCacheReceiverUpdate(second), "valid update repairs invalid cache");
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        NSString *elsewhere = [root stringByAppendingPathComponent:@"unrelated"];
        NSData *sentinel = [@"leave this alone" dataUsingEncoding:NSUTF8StringEncoding];
        [sentinel writeToFile:elsewhere atomically:YES];
        Check(!symlink(elsewhere.fileSystemRepresentation, path.fileSystemRepresentation), "symlink fixture created");
        Check(!TDCachedReceiverUpdate(), "symlink read refused");
        Check(TDCacheReceiverUpdate(second), "symlink atomically replaced");
        Check([[NSData dataWithContentsOfFile:elsewhere] isEqual:sentinel], "symlink target untouched");
        Check([TDCachedReceiverUpdate() isEqual:second], "replacement still verifies");
        Check(!TDCacheReceiverUpdate(nil), "nil dictionary rejected");
        if (!failures) puts("Receiver cache validation, persistence and downgrade tests passed.");
        return failures ? 1 : 0;
    }
}
