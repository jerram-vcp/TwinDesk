#import "UpdateCache.h"
#import "ReleaseSignature.h"
#import "Release.h"
#import <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

static const NSUInteger TDCacheMaximum = 1048576 + 8192 + 128 + 4096;
static NSString *TDCachePath(void) {
#ifdef TD_UPDATE_CACHE_PATH
    return @TD_UPDATE_CACHE_PATH;
#else
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                        inDomains:NSUserDomainMask].firstObject;
    return [[support.path stringByAppendingPathComponent:@"TwinDesk"]
                         stringByAppendingPathComponent:@"ReceiverUpdate.bundledata"];
#endif
}
static NSDictionary *TDCacheValidate(NSDictionary *files) {
    if (![files isKindOfClass:NSDictionary.class] || files.count != 3) return nil;
    NSDictionary *limits = @{@"latest.json":@8192, @"latest.sig":@128,
                             @"TwinDesk-Receiver.zip":@1048576};
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionaryWithCapacity:3];
    for (NSString *name in limits) {
        id data = files[name];
        if (![data isKindOfClass:NSData.class] || ![data length] ||
            [data length] > [limits[name] unsignedIntegerValue]) return nil;
        snapshot[name] = [data copy];
    }
    NSData *raw = snapshot[@"latest.json"], *signature = snapshot[@"latest.sig"];
    if (!TDVerifyRelease(raw, signature)) return nil;
    id manifest = [NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL];
    if (![manifest isKindOfClass:NSDictionary.class]) return nil;
    id version = manifest[@"version"], hashes = manifest[@"sha256"];
    id expected = [hashes isKindOfClass:NSDictionary.class] ? hashes[@"Receiver"] : nil;
    uint64_t number = 0, installed = 0;
    if (![version isKindOfClass:NSString.class] || ![expected isKindOfClass:NSString.class]) return nil;
    const char *versionText = [version UTF8String], *expectedText = [expected UTF8String];
    if (!versionText || [version length] != strlen(versionText) ||
        !TDReleaseVersion(versionText, &number) || !expectedText || [expected length] != 64 ||
        !TDReleaseHash(expectedText)) return nil;
    NSString *appVersion = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if ([appVersion isKindOfClass:NSString.class] && appVersion.UTF8String &&
        TDReleaseVersion(appVersion.UTF8String, &installed) && number < installed) return nil;
    NSData *zip = snapshot[@"TwinDesk-Receiver.zip"];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(zip.bytes, (CC_LONG)zip.length, digest);
    char hex[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    const char alphabet[] = "0123456789abcdef";
    for (unsigned i = 0; i < sizeof digest; i++) {
        hex[2*i] = alphabet[digest[i] >> 4]; hex[2*i+1] = alphabet[digest[i] & 15];
    }
    hex[sizeof hex - 1] = 0;
    if (strcmp(hex, expectedText)) return nil;
    return @{@"files":[snapshot copy], @"version":@(number), @"digest":expected};
}
static int TDCacheDirectory(NSString *path, BOOL create) {
    NSString *directory = path.stringByDeletingLastPathComponent;
    if (!directory.length || !path.isAbsolutePath) return -1;
    if (create && ![NSFileManager.defaultManager createDirectoryAtPath:directory
         withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:NULL]) return -1;
    int fd = open(directory.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    struct stat info;
    if (fd < 0) return -1;
    if (fstat(fd, &info) || !S_ISDIR(info.st_mode) || info.st_uid != getuid()) { close(fd); return -1; }
    return fd;
}
static NSDictionary *TDCacheRead(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return nil;
    struct stat info;
    if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_uid != getuid() ||
        info.st_size <= 0 || (uint64_t)info.st_size > TDCacheMaximum) { close(fd); return nil; }
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)info.st_size];
    NSUInteger offset = 0;
    while (offset < data.length) {
        ssize_t count = read(fd, (char *)data.mutableBytes + offset, data.length - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { close(fd); return nil; }
        offset += (NSUInteger)count;
    }
    char extra;
    ssize_t trailing;
    do { trailing = read(fd, &extra, 1); } while (trailing < 0 && errno == EINTR);
    close(fd);
    if (trailing != 0) return nil;
    id files = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                        format:NULL error:NULL];
    return TDCacheValidate(files);
}
BOOL TDCacheReceiverUpdate(NSDictionary<NSString *, NSData *> *files) {
    NSDictionary *candidate = TDCacheValidate(files);
    if (!candidate) return NO;
    NSString *path = TDCachePath();
    int directory = TDCacheDirectory(path, YES);
    if (directory < 0) return NO;
    if (flock(directory, LOCK_EX)) { close(directory); return NO; }
    BOOL success = NO;
    NSDictionary *previous = TDCacheRead(path);
    if (previous && ([candidate[@"version"] unsignedLongLongValue] < [previous[@"version"] unsignedLongLongValue] ||
        ([candidate[@"version"] isEqual:previous[@"version"]] && ![candidate[@"digest"] isEqual:previous[@"digest"]]))) goto done;
    if (previous && [candidate[@"files"] isEqual:previous[@"files"]]) { success = YES; goto done; }
    {
        NSData *encoded = [NSPropertyListSerialization dataWithPropertyList:candidate[@"files"]
              format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        if (!encoded.length || encoded.length > TDCacheMaximum) goto done;
        NSString *template = [path.stringByDeletingLastPathComponent stringByAppendingPathComponent:@".receiver-update.XXXXXXXX"];
        char *temporary = strdup(template.fileSystemRepresentation);
        if (!temporary) goto done;
        int fd = mkstemp(temporary);
        if (fd >= 0) {
            BOOL wrote = fchmod(fd, 0600) == 0;
            NSUInteger offset = 0;
            while (wrote && offset < encoded.length) {
                ssize_t count = write(fd, (const char *)encoded.bytes + offset, encoded.length - offset);
                if (count < 0 && errno == EINTR) continue;
                if (count <= 0) wrote = NO;
                else offset += (NSUInteger)count;
            }
            if (wrote && fsync(fd)) wrote = NO;
            if (close(fd)) wrote = NO;
            if (wrote && !rename(temporary, path.fileSystemRepresentation)) { success = YES; (void)fsync(directory); }
            else unlink(temporary);
        }
        free(temporary);
    }
done:
    (void)flock(directory, LOCK_UN);
    close(directory);
    return success;
}
NSDictionary<NSString *, NSData *> *TDCachedReceiverUpdate(void) {
    NSString *path = TDCachePath();
    int directory = TDCacheDirectory(path, NO);
    if (directory < 0) return nil;
    if (flock(directory, LOCK_SH)) { close(directory); return nil; }
    NSDictionary *verified = TDCacheRead(path);
    (void)flock(directory, LOCK_UN);
    close(directory);
    return verified[@"files"];
}

NSDictionary<NSString *, NSData *> *TDLocalReceiverUpdate(void) {
    NSDictionary *cached = TDCachedReceiverUpdate();
    if (cached) return cached;
    id embedded = [NSBundle.mainBundle objectForInfoDictionaryKey:@"TDReceiverPackage"];
    NSDictionary *verified = TDCacheValidate(embedded);
    return verified[@"files"];
}
