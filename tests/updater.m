// The production GitHub client is exercised directly. No app is launched.
#import "../Common/Updater.m"
#import "../Common/Link.h"
#import <assert.h>

static NSData *readFile(NSString *rootDir,NSString *name) {
    NSData *data=[NSData dataWithContentsOfFile:[rootDir stringByAppendingPathComponent:name]];
    assert(data.length>0);
    return data;
}

@interface Probe : TDUpdater
@property(nonatomic) BOOL installedUpdate;
@end
@implementation Probe
- (void)download:(NSDictionary *)release {
    self.installedUpdate=YES;
    [self end];
}
@end

static void embeddedFallback(NSString *directory) {
    NSString *cachePath=@TD_UPDATE_CACHE_PATH;
    NSFileManager *manager=NSFileManager.defaultManager;
    [manager removeItemAtPath:cachePath.stringByDeletingLastPathComponent error:NULL];
    assert(!TDCachedReceiverUpdate());
    NSString *state=[NSBundle.mainBundle objectForInfoDictionaryKey:@"TDUpdaterTestEmbeddedState"];
    NSDictionary *embedded=[NSBundle.mainBundle objectForInfoDictionaryKey:@"TDReceiverPackage"];
    NSDictionary *local=TDLocalReceiverUpdate();
    if ([state isEqual:@"valid"]) {
        assert([embedded isKindOfClass:NSDictionary.class]);
        assert([local isEqual:embedded]);
        assert(TDVerifyRelease(local[@"latest.json"],local[@"latest.sig"]));
        // An unavailable cache directory must not prevent bundled delivery.
        assert(![manager fileExistsAtPath:cachePath.stringByDeletingLastPathComponent]);
        assert(!TDCachedReceiverUpdate());
    } else {
        assert([state isEqual:@"invalid"] || [state isEqual:@"missing"]);
        assert(!local);
        assert(![manager fileExistsAtPath:cachePath.stringByDeletingLastPathComponent]);
    }
    NSDictionary *published=@{@"latest.json":readFile(directory,@"latest.json"),
        @"latest.sig":readFile(directory,@"latest.sig"),
        @"TwinDesk-Receiver.zip":readFile(directory,@"TwinDesk-Receiver.zip")};
    assert(TDCacheReceiverUpdate(published));
    assert([TDLocalReceiverUpdate() isEqual:published]);
    // This also proves cache precedence when the embedded package is invalid.
    assert([TDCachedReceiverUpdate() isEqual:published]);
    assert([[[@"not a cache" dataUsingEncoding:NSUTF8StringEncoding] copy]
             writeToFile:cachePath atomically:YES]);
    assert(!TDCachedReceiverUpdate());
    if ([state isEqual:@"valid"]) assert([TDLocalReceiverUpdate() isEqual:embedded]);
    else assert(!TDLocalReceiverUpdate());
    [manager removeItemAtPath:cachePath.stringByDeletingLastPathComponent error:NULL];
    assert([TDDigits(@"00-12 34") isEqual:@"001234"]);
    assert([TDDigits(@"001234") isEqual:@"001234"]);
    assert([TDDigits(@" 00\t12\n34 ") isEqual:@"001234"]);
    for (NSString *input in @[@"12345",@"1234567",@"１２３４５６",@"12a456",@"",@"12_3456"]) assert(!TDDigits(input));
    assert(!TDDigits(nil));
    puts("Verified embedded Receiver fallback, cache precedence, corrupted-cache handling and six-digit input passed.");
}

static void offline(NSString *directory) {
    embeddedFallback(directory);
    NSData *raw=readFile(directory,@"latest.json");
    NSData *sig=readFile(directory,@"latest.sig");
    NSDictionary *host=validatedManifest(raw,sig,@"0.0.0",YES);
    NSDictionary *receiver=validatedManifest(raw,sig,@"0.0.0",NO);
    assert(host && receiver && [host[@"newer"] boolValue] && [receiver[@"newer"] boolValue]);
    assert(![host[@"digest"] isEqual:receiver[@"digest"]]);
    assert(![validatedManifest(raw,sig,host[@"version"],YES)[@"newer"] boolValue]);
    assert(![validatedManifest(raw,sig,@"999999.0.0",NO)[@"newer"] boolValue]);
    assert(!validatedManifest(raw,sig,@"broken",YES));
    assert(!validatedManifest(raw,raw,@"0.0.0",NO));
    assert(!validatedManifest(sig,sig,@"0.0.0",YES));
    TDUpdateFetch *client=[TDUpdateFetch new];
    __block int rejected=0;
    [client readAsset:@"../Bad" atCommit:@"0123456789012345678901234567890123456789" done:^(NSData *d,NSString *e){
        assert(!d && e); rejected++;
    }];
    [client readAsset:@"latest.json" atCommit:@"main" done:^(NSData *d,NSString *e){
        assert(!d && e); rejected++;
    }];
    [client readAsset:@"latest.json" atCommit:@"012345678901234567890123456789012345678/" done:^(NSData *d,NSString *e){
        assert(!d && e); rejected++;
    }];
    [client readAsset:@"unlisted.zip" atCommit:@"0123456789012345678901234567890123456789" done:^(NSData *d,NSString *e){
        assert(!d && e); rejected++;
    }];
    assert(rejected==4);
    // Isolate preferences to this process. No access to either app's defaults.
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    NSDictionary *old=[prefs volatileDomainForName:NSArgumentDomain];
    [prefs setVolatileDomain:@{updateMode:@(TDInstall)} forName:NSArgumentDomain];
    assert(mode()==TDInstall);
    Probe *p=[Probe new];
    active=p; p.background=YES; p.busy=^BOOL{ return YES; };
    assert([p deferIfBusy] && !active && !p.installedUpdate && checkDue());
    active=p; [p networkError:@"Offline"];
    assert(!active && checkDue());
    // A verified local update is usable without an internet connection.
    NSDictionary *files=@{@"latest.json":raw,@"latest.sig":sig,
        @"TwinDesk-Receiver.zip":readFile(directory,@"TwinDesk-Receiver.zip")};
    assert(TDCacheReceiverUpdate(files));
    active=p=[Probe new]; p.background=YES; p.installed=@"0.0.0";
    [p checkFailed:@"Offline"];
    assert(!active && p.installedUpdate);
    active=p=[Probe new]; p.background=YES; p.installed=host[@"version"];
    [p checkFailed:@"Offline"];
    assert(!active && !p.installedUpdate);
    active=p=[Probe new]; p.background=YES; p.host=YES; p.installed=@"0.0.0";
    [p checkFailed:@"Offline"];
    assert(!active && !p.installedUpdate);
    active=p; [p evaluate:host];
    assert(p.installedUpdate && !active);
    active=p=[Probe new]; p.background=YES;
    [p evaluate:validatedManifest(raw,sig,host[@"version"],YES)];
    assert(!p.installedUpdate && !active && !checkDue());
    nextCheck=0;
    [prefs setVolatileDomain:@{updateMode:@(TDManual)} forName:NSArgumentDomain];
    assert(!checkDue());
    [prefs setVolatileDomain:old forName:NSArgumentDomain];
    puts("Signed checks, both roles, version ordering, invalid paths, idle update and busy deferral passed.");
}

static NSData *request(NSString *name,NSString *commit) {
    TDUpdateFetch *client=[TDUpdateFetch new];
    __block BOOL completed=NO;
    __block NSData *result=nil;
    TDFetchResult done=^(NSData *data,NSString *error) {
        assert([NSThread isMainThread]);
        if (error) fprintf(stderr,"%s: %s\n",name.UTF8String ?: "main",error.UTF8String);
        result=data; completed=YES;
    };
    if (name) [client readAsset:name atCommit:commit done:done];
    else [client resolveMain:done];
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:50];
    while (!completed && end.timeIntervalSinceNow>0) {
        @autoreleasepool { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]]; }
    }
    [client cancel];
    assert(result.length && completed);
    return result;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc==2 || argc==3);
        NSString *dir=@(argv[1]);
        offline(dir);
        if (argc==3) {
            NSString *expected=@(argv[2]);
            NSString *commit=[[[NSString alloc] initWithData:request(nil,nil) encoding:NSASCIIStringEncoding]
                            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            assert([commit isEqual:expected]);
            for (NSString *file in @[@"latest.json",@"latest.sig",@"TwinDesk-Host.zip",@"TwinDesk-Receiver.zip"]) {
                NSData *download=request(file,commit);
                assert([download isEqualToData:readFile(dir,file)]);
                printf("Public GitHub: %s matched the build (%lu bytes)\n",file.UTF8String,(unsigned long)download.length);
            }
        }
    }
    return 0;
}
