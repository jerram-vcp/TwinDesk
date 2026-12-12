// Exercise the real installer inside a disposable older app. Never launch the
// installed app, so the test needs no Screen Recording or network permission.
#import "../Common/InstallUpdate.m"
#include <assert.h>

static NSString *Hash(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *hex = [NSMutableString new];
    for (size_t i=0; i<sizeof(hash); i++) [hex appendFormat:@"%02x",hash[i]];
    return hex;
}
static void Require(BOOL yes, NSString *message) {
    if (!yes) { fprintf(stderr,"%s\n",message.UTF8String); exit(1); }
}
int main(int argc, char **argv) {
    @autoreleasepool {
        Require(argc==5,@"Expected valid, wrong-role and unexpected ZIP paths and version.");
        NSData *zip=[NSData dataWithContentsOfFile:@(argv[1])];
        NSData *wrong=[NSData dataWithContentsOfFile:@(argv[2])];
        NSData *unexpected=[NSData dataWithContentsOfFile:@(argv[3])];
        NSString *version=@(argv[4]);
        Require(zip.length && wrong.length && unexpected.length,@"Missing test archives.");
        NSString *reason=nil;
        NSString *before=NSBundle.mainBundle.bundlePath;
        Require([NSFileManager.defaultManager fileExistsAtPath:before],@"Missing original app.");
        Require(!Install(zip,@"0000000000000000000000000000000000000000000000000000000000000000",version,&reason),@"Accepted wrong checksum.");
        Require(!Install(zip,Hash(zip),NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"],&reason),@"Accepted same version.");
        Require(!Install(wrong,Hash(wrong),version,&reason),@"Accepted wrong role.");
        Require(!Install(unexpected,Hash(unexpected),version,&reason),@"Accepted an unexpected archive entry.");
        NSString *installed=Install(zip,Hash(zip),version,&reason);
        Require(installed!=nil,reason);
        Require([NSFileManager.defaultManager fileExistsAtPath:before],@"Original app disappeared.");
        Require([installed.stringByDeletingLastPathComponent isEqual:before.stringByDeletingLastPathComponent],@"Test escaped its disposable folder.");
        Require(SameBundle(installed,installed),@"Installed app tree did not validate.");
        NSDictionary *quarantine=nil;
        [[NSURL fileURLWithPath:installed] getResourceValue:&quarantine forKey:NSURLQuarantinePropertiesKey error:NULL];
        Require(quarantine!=nil,@"Update did not retain macOS download protection.");
        NSString *retry=Install(zip,Hash(zip),version,&reason);
        Require([retry isEqual:installed],@"Retry created a duplicate app.");
        // A corrupted copy remains untouched and is never selected for relaunch.
        NSString *icon=[installed stringByAppendingPathComponent:@"Contents/Resources/App.icns"];
        Require([@"corrupt" writeToFile:icon atomically:YES encoding:NSUTF8StringEncoding error:NULL],@"Could not create corruption fixture.");
        NSString *fresh=Install(zip,Hash(zip),version,&reason);
        Require(fresh && ![fresh isEqual:installed],@"Reused a corrupted existing app.");
        Require([Install(zip,Hash(zip),version,&reason) isEqual:fresh],@"Retry did not reuse the validated second copy.");
        // Replacing an existing resource with a symlink must never be trusted.
        NSString *freshIcon=[fresh stringByAppendingPathComponent:@"Contents/Resources/App.icns"];
        Require([NSFileManager.defaultManager removeItemAtPath:freshIcon error:NULL],@"Could not prepare link fixture.");
        Require([NSFileManager.defaultManager createSymbolicLinkAtPath:freshIcon withDestinationPath:icon error:NULL],@"Could not create link fixture.");
        NSString *afterLink=Install(zip,Hash(zip),version,&reason);
        Require(afterLink && ![afterLink isEqual:fresh] && ![afterLink isEqual:installed],@"Reused a linked or corrupted app.");
        for (NSString *item in [NSFileManager.defaultManager contentsOfDirectoryAtPath:before.stringByDeletingLastPathComponent error:NULL])
            Require(![item hasPrefix:@".TwinDesk-"],@"Installer left a working directory behind.");
        printf("%s installer validation and retry checks passed\n",NSBundle.mainBundle.bundleIdentifier.UTF8String);
    }
    return 0;
}
