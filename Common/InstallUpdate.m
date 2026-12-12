#import "InstallUpdate.h"
#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import <CoreServices/CoreServices.h>
#import <mach-o/loader.h>
#import <sys/stat.h>
#import <unistd.h>
#import <errno.h>

typedef void (^Failure)(NSString *);
enum { MaxArchive = 16 * 1024 * 1024, MaxExpanded = 32 * 1024 * 1024 };

static BOOL DigestMatches(NSData *data, NSString *expected) {
    if (!data.length || data.length > MaxArchive || expected.length != 64) return NO;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (size_t i = 0; i < sizeof(hash); i++) [hex appendFormat:@"%02x", hash[i]];
    return [hex isEqualToString:expected.lowercaseString];
}

// Release versions are dotted decimal, with no suffix or path components.
static BOOL Version(NSString *s, NSOperatingSystemVersion *out) {
    if (![s isKindOfClass:NSString.class] || !s.length || s.length > 20) return NO;
    NSArray<NSString *> *parts = [s componentsSeparatedByString:@"."];
    if (parts.count > 3) return NO;
    NSInteger n[3] = {0};
    for (NSUInteger i = 0; i < parts.count; ++i) {
        NSString *part = parts[i];
        if (!part.length || part.length > 6) return NO;
        for (NSUInteger j = 0; j < part.length; ++j) {
            unichar c = [part characterAtIndex:j];
            if (c < '0' || c > '9') return NO;
            n[i] = 10 * n[i] + c - '0';
        }
    }
    *out = (NSOperatingSystemVersion){n[0], n[1], n[2]};
    return YES;
}

static BOOL Newer(NSString *version, NSString *installed) {
    NSOperatingSystemVersion a, b;
    if (!Version(version, &a) || !Version(installed, &b)) return NO;
    if (a.majorVersion != b.majorVersion) return a.majorVersion > b.majorVersion;
    if (a.minorVersion != b.minorVersion) return a.minorVersion > b.minorVersion;
    return a.patchVersion > b.patchVersion;
}

static uint16_t LE16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}

static uint32_t LE32(const uint8_t *p) {
    return LE16(p) | ((uint32_t)LE16(p + 2) << 16);
}

// Our zip -r releases use only timestamps and Unix UID/GID metadata.
// Reject alternate Unicode filenames, ZIP64 and any unrecognized extras.
static BOOL SafeExtras(const uint8_t *p, size_t n) {
    while (n) {
        if (n < 4) return NO;
        unsigned tag = LE16(p);
        size_t size = 4u + LE16(p + 2);
        if (size > n || (tag != 0x5455 && tag != 0x7875)) return NO;
        p += size;
        n -= size;
    }
    return YES;
}

// Accept only our small, single-disk, Unix release format. Validate both sets
// of headers before extraction. Local records must cover the input exactly
// once, in directory order, with no overlaps, gaps or data descriptors.
static BOOL CheckZIP(NSData *zip, NSSet<NSString *> *files, NSSet<NSString *> *dirs) {
    size_t length = zip.length;
    if (length < 22 || length > MaxArchive) return NO;
    const uint8_t *p = zip.bytes, *end = p + length - 22;
    size_t count = LE16(end + 10), start = LE32(end + 16);
    if (LE32(end) != 0x06054b50 || LE32(end + 4) || LE16(end + 8) != count ||
        count < files.count || count > files.count + dirs.count || LE16(end + 20) ||
        start + LE32(end + 12) != length - 22) return NO;
    size_t local = 0, central = start, expanded = 0;
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (size_t i = 0; i < count; ++i) {
        if (central + 46 > length - 22 || local + 30 > start) return NO;
        const uint8_t *c = p + central, *h = p + local;
        size_t names = LE16(c + 28), extra = LE16(c + 30), localExtra = LE16(h + 28);
        size_t packed = LE32(c + 20), unpacked = LE32(c + 24);
        mode_t mode = LE16(c + 40);
        expanded += unpacked;
        if (LE32(c) != 0x02014b50 || LE32(h) != 0x04034b50 || c[5] != 3 ||
            LE32(c + 42) != local || LE16(c + 32) || LE16(c + 34) ||
            (LE16(c + 8) & ~0x0806) || (LE16(c + 10) != 0 && LE16(c + 10) != 8) ||
            (LE16(c + 10) == 0 && packed != unpacked) || (mode & 07000) ||
            expanded > MaxExpanded || names == 0 || names > 128 ||
            central + 46 + names + extra > length - 22 ||
            local + 30 + names + localExtra + packed > start ||
            memcmp(h + 4, c + 6, 24) || memcmp(h + 30, c + 46, names) ||
            !SafeExtras(c + 46 + names, extra) || !SafeExtras(h + 30 + names, localExtra)) return NO;
        NSString *name = [[NSString alloc] initWithBytes:c + 46 length:names encoding:NSASCIIStringEncoding];
        if (!name || [seen containsObject:name]) return NO;
        if ([files containsObject:name]) {
            if (!S_ISREG(mode) || !unpacked) return NO;
        } else if (![dirs containsObject:name] || !S_ISDIR(mode) || packed || unpacked) {
            return NO;
        }
        [seen addObject:name];
        local += 30 + names + localExtra + packed;
        central += 46 + names + extra;
    }
    return local == start && central == length - 22 && [files isSubsetOfSet:seen];
}

static BOOL Run(NSString *program, NSArray<NSString *> *args) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:program];
    task.arguments = args;
    // In particular, never inherit UNZIP or UNZIPOPT command line options.
    task.environment = @{@"PATH": @"/usr/bin:/bin", @"LC_ALL": @"C", @"HOME": NSHomeDirectory()};
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:NULL]) return NO;
    [task waitUntilExit];
    return task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0;
}

static BOOL CheckTree(NSString *root, NSSet *files, NSSet *dirs) {
    NSDirectoryEnumerator *items = [NSFileManager.defaultManager enumeratorAtPath:root];
    NSUInteger count = 0;
    for (NSString *relative in items) {
        struct stat st;
        if (lstat([root stringByAppendingPathComponent:relative].fileSystemRepresentation, &st)) return NO;
        if (S_ISDIR(st.st_mode)) {
            if (![dirs containsObject:[relative stringByAppendingString:@"/"]]) return NO;
        } else if (!S_ISREG(st.st_mode) || st.st_nlink != 1 || ![files containsObject:relative]) {
            return NO;
        }
        ++count;
    }
    return count == files.count + dirs.count;
}

static BOOL CheckBundle(NSString *app, NSString *exe, NSString *version) {
    NSString *contents = [app stringByAppendingPathComponent:@"Contents"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:
        [NSURL fileURLWithPath:[contents stringByAppendingPathComponent:@"Info.plist"]] error:NULL];
    NSOperatingSystemVersion minimum;
    if (![info[@"CFBundleIdentifier"] isEqual:NSBundle.mainBundle.bundleIdentifier] ||
        ![info[@"CFBundlePackageType"] isEqual:@"APPL"] ||
        ![info[@"CFBundleShortVersionString"] isEqual:version] ||
        ![info[@"CFBundleExecutable"] isEqual:exe] ||
        !Version(info[@"LSMinimumSystemVersion"], &minimum) ||
        ![NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:minimum]) return NO;
    NSString *path = [[contents stringByAppendingPathComponent:@"MacOS"] stringByAppendingPathComponent:exe];
    if (![NSFileManager.defaultManager isExecutableFileAtPath:path]) return NO;
    NSData *binary = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
    struct mach_header_64 head;
    if (binary.length < sizeof(head)) return NO;
    memcpy(&head, binary.bytes, sizeof(head));
    cpu_type_t arch = [exe isEqualToString:@"TwinDeskHost"] ? CPU_TYPE_ARM64 : CPU_TYPE_X86_64;
    return head.magic == MH_MAGIC_64 && head.filetype == MH_EXECUTE && head.cputype == arch;
}

static NSString *MakeStage(NSString *folder) {
    struct stat st;
    if (lstat(folder.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) return nil;
    NSString *pattern = [folder stringByAppendingPathComponent:@".TwinDesk-XXXXXX"];
    char *path = strdup(pattern.fileSystemRepresentation);
    if (!path) return nil;
    NSString *dir = mkdtemp(path) ? [NSFileManager.defaultManager
        stringWithFileSystemRepresentation:path length:strlen(path)] : nil;
    free(path);
    return dir;
}

// Reuse an already installed copy only when its complete regular-file tree
// matches the verified staging bundle. Never follow links in either tree.
static BOOL SameBundle(NSString *staged, NSString *existing) {
    NSFileManager *fm = NSFileManager.defaultManager;
    struct stat left, right;
    if (lstat(staged.fileSystemRepresentation, &left) ||
        lstat(existing.fileSystemRepresentation, &right) ||
        !S_ISDIR(left.st_mode) || !S_ISDIR(right.st_mode)) return NO;
    NSMutableSet *expected = [NSMutableSet set];
    for (NSString *relative in [fm enumeratorAtPath:staged]) {
        NSString *a = [staged stringByAppendingPathComponent:relative];
        NSString *b = [existing stringByAppendingPathComponent:relative];
        if (lstat(a.fileSystemRepresentation, &left) || lstat(b.fileSystemRepresentation, &right)) return NO;
        if (S_ISDIR(left.st_mode)) {
            if (!S_ISDIR(right.st_mode)) return NO;
        } else if (!S_ISREG(left.st_mode) || !S_ISREG(right.st_mode) ||
                   left.st_nlink != 1 || right.st_nlink != 1 ||
                   (left.st_mode & 0111) != (right.st_mode & 0111) ||
                   ![fm contentsEqualAtPath:a andPath:b]) return NO;
        [expected addObject:relative];
    }
    NSMutableSet *actual = [NSMutableSet set];
    for (NSString *relative in [fm enumeratorAtPath:existing]) [actual addObject:relative];
    return [actual isEqualToSet:expected];
}

// Publish beside the running app. An exact copy from an earlier interrupted
// launch is reused. RENAME_EXCL never replaces any existing application.
static NSString *Publish(NSString *app, NSString *folder, NSString *name, NSString *version) {
    for (int i = 1; i <= 99; ++i) {
        NSString *suffix = i == 1 ? @"" : [NSString stringWithFormat:@" (%d)", i];
        NSString *filename = [NSString stringWithFormat:@"%@ %@%@.app", name, version, suffix];
        NSString *dest = [folder stringByAppendingPathComponent:filename];
        if (renamex_np(app.fileSystemRepresentation, dest.fileSystemRepresentation, RENAME_EXCL) == 0)
            return dest;
        if (errno != EEXIST) break;
        if (SameBundle(app, dest)) return dest;
    }
    return nil;
}

static NSString *Install(NSData *zip, NSString *sha, NSString *version, NSString **message) {
    NSBundle *running = NSBundle.mainBundle;
    *message = @"The update did not match the release checksum.";
    if (!DigestMatches(zip, sha)) return nil;
    *message = @"The update must be a newer TwinDesk release.";
    if (!Newer(version, running.infoDictionary[@"CFBundleShortVersionString"])) return nil;
    NSString *role = [@{@"local.twindesk.host": @"Host", @"local.twindesk.receiver": @"Receiver"}
                      objectForKey:running.bundleIdentifier ?: @""];
    *message = @"Cannot identify which TwinDesk app to update.";
    if (!role) return nil;
    NSString *name = [@"TwinDesk " stringByAppendingString:role];
    NSString *exe = [@"TwinDesk" stringByAppendingString:role];
    NSString *bundle = [name stringByAppendingString:@".app"];
    NSString *base = [bundle stringByAppendingString:@"/Contents/"];
    NSSet *dirs = [NSSet setWithObjects:[bundle stringByAppendingString:@"/"], base,
        [base stringByAppendingString:@"MacOS/"], [base stringByAppendingString:@"Resources/"],
        [base stringByAppendingString:@"_CodeSignature/"], nil];
    NSSet *files = [NSSet setWithObjects:[base stringByAppendingString:@"Info.plist"],
        [[base stringByAppendingString:@"MacOS/"] stringByAppendingString:exe],
        [base stringByAppendingString:@"Resources/App.icns"],
        [base stringByAppendingString:@"_CodeSignature/CodeResources"], nil];
    *message = @"The release archive contains an unexpected file, link or ZIP format.";
    if (!CheckZIP(zip, files, dirs)) return nil;

    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *folder = running.bundlePath.stringByDeletingLastPathComponent;
    NSString *stage = MakeStage(folder);
    if (!stage) {
        folder = [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"];
        [fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        stage = MakeStage(folder);
    }
    *message = @"Cannot create a private update folder beside TwinDesk or in ~/Applications.";
    if (!stage) return nil;
    @try {
        NSString *archive = [stage stringByAppendingPathComponent:@"download.zip"];
        NSString *root = [stage stringByAppendingPathComponent:@"unpacked"];
        NSString *app = [root stringByAppendingPathComponent:bundle];
        *message = @"Cannot unpack and validate the TwinDesk update.";
        if (![zip writeToFile:archive options:NSDataWritingWithoutOverwriting error:NULL] ||
            ![fm createDirectoryAtPath:root withIntermediateDirectories:NO attributes:nil error:NULL] ||
            !Run(@"/usr/bin/unzip", @[@"-qq", @"-n", archive, @"-d", root]) ||
            !CheckTree(root, files, dirs)) return nil;
        *message = @"The new app has an incompatible identity, version, macOS requirement or processor.";
        if (!CheckBundle(app, exe, version)) return nil;
        *message = @"macOS could not verify the new app’s code signature.";
        if (!Run(@"/usr/bin/codesign", @[@"--verify", @"--deep", @"--strict", app])) return nil;
        // NSURLSession bytes are not necessarily quarantined by the system.
        // Mark the downloaded bundle for the normal macOS opening checks.
        NSDictionary *properties = @{(__bridge NSString *)kLSQuarantineTypeKey:
                                      (__bridge NSString *)kLSQuarantineTypeWebDownload};
        *message = @"Could not apply macOS download protection to the new app.";
        if (![[NSURL fileURLWithPath:app isDirectory:YES] setResourceValue:properties
            forKey:NSURLQuarantinePropertiesKey error:NULL]) return nil;
        *message = @"Cannot install the new version. The original app is unchanged.";
        return Publish(app, folder, name, version);
    } @finally {
        // Only our private working directory. Never remove either installed app.
        [fm removeItemAtPath:stage error:NULL];
    }
}

static void ConfirmLaunch(NSRunningApplication *app, NSString *path, int checks, Failure failed) {
    BOOL alive = app && !app.terminated && app.processIdentifier != getpid();
    if (alive && app.finishedLaunching &&
        [app.bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier]) {
        [NSApp terminate:nil];
    } else if (alive && checks > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            ConfirmLaunch(app, path, checks - 1, failed);
        });
    } else {
        failed([NSString stringWithFormat:
            @"The new app did not finish opening. This version is still running. Check the copy at %@.", path]);
    }
}

static void Relaunch(NSString *path, Failure failed) {
    NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
    config.createsNewApplicationInstance = YES;
    config.allowsRunningApplicationSubstitution = NO;
    config.promptsUserIfNeeded = YES;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:path isDirectory:YES]
        configuration:config completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error || !app) {
                    failed([NSString stringWithFormat:
                        @"The original is still running. macOS could not open %@. %@", path,
                        error.localizedDescription ?: @"Check Privacy & Security."]);
                    return;
                }
                ConfirmLaunch(app, path, 80, failed);
            });
        }];
}

void TDInstallUpdate(NSData *zip, NSString *sha256, NSString *version, Failure failed) {
    static BOOL installing = NO;  // Main thread only.
    if (installing) {
        failed(@"Another TwinDesk update is already in progress.");
        return;
    }
    installing = YES;
    Failure report = ^(NSString *message) {
        installing = NO;
        failed(message);
    };
    NSData *data = [zip copy];
    NSString *expected = [sha256 copy], *release = [version copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSString *message = nil;
            NSString *path = Install(data, expected, release, &message);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (path) Relaunch(path, report);
                else report(message);
            });
        }
    });
}
