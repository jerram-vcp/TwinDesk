#import "Updater.h"
#import "Release.h"
#import "ReleaseSignature.h"
#import "UpdateFetch.h"
#import "InstallUpdate.h"
#import "UpdateRelay.h"
#import "UpdateCache.h"
#import <sys/sysctl.h>

static NSString *const updateMode = @"TwinDeskUpdateMode";
typedef NS_ENUM(NSInteger, TDMode) { TDManual, TDNotify, TDInstall };
static TDMode mode(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    if (![prefs objectForKey:updateMode]) return TDNotify;
    NSInteger value = [prefs integerForKey:updateMode];
    return value==TDInstall ? TDInstall : (value==TDManual ? TDManual : TDNotify);
}
static NSArray *targets(void) { return @[@"MacBook Pro  ·  Host",@"2017 iMac  ·  Receiver",@"2013 iMac  ·  Receiver"]; }
// Compare only the signed manifest. An asset can never change role or repository.
static NSDictionary *validatedManifest(NSData *raw, NSData *signature, NSString *installed, BOOL host) {
    if (!TDVerifyRelease(raw,signature)) return nil;
    id manifest=[NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL];
    if (![manifest isKindOfClass:NSDictionary.class]) return nil;
    NSString *version=manifest[@"version"];
    NSDictionary *hashes=manifest[@"sha256"];
    NSString *digest=[hashes isKindOfClass:NSDictionary.class] ? hashes[host?@"Host":@"Receiver"]:nil;
    uint64_t latest=0,current=0;
    if (![version isKindOfClass:NSString.class] || version.length!=strlen(version.UTF8String) ||
        !TDReleaseVersion(version.UTF8String,&latest) || !TDReleaseVersion(installed.UTF8String,&current) ||
        ![digest isKindOfClass:NSString.class] || digest.length!=64 || !TDReleaseHash(digest.UTF8String)) return nil;
    return @{@"version":version,@"digest":digest,@"newer":@(latest>current)};
}

@interface TDUpdater : NSObject
@property(nonatomic,strong) NSWindow *parent;
@property(nonatomic,strong) NSAlert *progress;
@property(nonatomic,strong) TDUpdateFetch *fetch;
@property(nonatomic,copy) NSString *installed, *commit;
@property(nonatomic,strong) nw_connection_t relay;
@property(nonatomic,strong) NSData *receiverZIP;
@property(nonatomic,copy) BOOL (^busy)(void);
@property(nonatomic) NSInteger target;
@property(nonatomic) BOOL host, background;
@end

static TDUpdater *active;
static NSTimeInterval nextCheck;
static void markChecked(void) {
    nextCheck=NSDate.timeIntervalSinceReferenceDate + 6*60*60;
}
static BOOL checkDue(void) {
    return mode()!=TDManual && NSDate.timeIntervalSinceReferenceDate>=nextCheck;
}
// A paired Host can also supply a signed Receiver update when the iMac is offline.
static NSString *pairedAddress, *pairedSecret;
static nw_connection_t prefetch;
static NSUInteger pairingGeneration;
static NSTimeInterval prefetchedUntil;
void TDRememberPairedHost(NSString *address, NSString *secret) {
    if (!address.length || !secret.length) return;
    BOOL same=[pairedAddress isEqual:address] && [pairedSecret isEqual:secret];
    pairedAddress=[address copy]; pairedSecret=[secret copy];
    if (same && (prefetch || NSDate.timeIntervalSinceReferenceDate<prefetchedUntil)) return;
    NSUInteger epoch=++pairingGeneration;
    if (prefetch) nw_connection_cancel(prefetch);
    prefetch=nil;
    prefetchedUntil=0;
    if (mode()==TDManual) return;
    prefetch=TDReceiveUpdate(address,secret,^(NSDictionary *files){
        if (epoch!=pairingGeneration) return;
        prefetch=nil;
        if (files && TDCacheReceiverUpdate(files)) {
            prefetchedUntil=NSDate.timeIntervalSinceReferenceDate+6*60*60;
            nextCheck=0;
        }
    });
}

static NSMutableArray *waiting;
static TDUpdateFetch *packageFetch;
static NSTimeInterval freshUntil;
static void deliver(NSDictionary *files) {
    if (files) TDCacheReceiverUpdate(files);
    NSDictionary *verified=TDLocalReceiverUpdate();
    if (verified) freshUntil=NSDate.timeIntervalSinceReferenceDate+300;
    NSArray *callbacks=[waiting copy]; waiting=nil; packageFetch=nil;
    for (void (^reply)(NSDictionary *) in callbacks) reply(verified);
}
void TDProvideReceiverUpdate(void (^done)(NSDictionary *files)) {
    if (NSDate.timeIntervalSinceReferenceDate<freshUntil) {
        NSDictionary *cache=TDLocalReceiverUpdate();
        if (cache) { done(cache); return; }
    }
    if (waiting) {
        if (waiting.count<8) [waiting addObject:[done copy]]; else done(nil);
        return;
    }
    if (mode()==TDManual) { done(TDLocalReceiverUpdate()); return; }
    waiting=[NSMutableArray arrayWithObject:[done copy]];
    packageFetch=[TDUpdateFetch new];
    TDUpdateFetch *request=packageFetch;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,9*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (request==packageFetch) { [request cancel]; deliver(nil); }
    });
    [request resolveMain:^(NSData *sha,NSString *failure) {
        if (failure) { deliver(nil); return; }
        NSString *commit=[[[NSString alloc] initWithData:sha encoding:NSASCIIStringEncoding]
                          stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        [request readAsset:@"latest.json" atCommit:commit done:^(NSData *raw,NSString *err){
            if (err) { deliver(nil); return; }
            [request readAsset:@"latest.sig" atCommit:commit done:^(NSData *sig,NSString *err2){
                if (err2 || !TDVerifyRelease(raw,sig)) { deliver(nil); return; }
                NSDictionary *prior=TDCachedReceiverUpdate();
                if ([prior[@"latest.json"] isEqual:raw]) { deliver(prior); return; }
                [request readAsset:@"TwinDesk-Receiver.zip" atCommit:commit done:^(NSData *zip,NSString *err3){
                    deliver(err3 || !zip ? nil : @{@"latest.json":raw,@"latest.sig":sig,@"TwinDesk-Receiver.zip":zip});
                }];
            }];
        }];
    }];
}

@implementation TDUpdater
- (void)end {
    [self.fetch cancel];
    self.fetch=nil;
    if (self.relay) nw_connection_cancel(self.relay);
    self.relay=nil; self.receiverZIP=nil;
    if (active==self) active=nil;
}
- (BOOL)deferIfBusy {
    if (active!=self) return YES;
    if (self.background && (self.busy() || self.parent.attachedSheet || self.parent.miniaturized)) {
        [self end];
        return YES;
    }
    return NO;
}
- (void)notice:(NSString *)title body:(NSString *)body {
    NSAlert *a=[NSAlert new];
    a.messageText=title;
    a.informativeText=body;
    [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse result){ [self end]; }];
}
- (void)choose {
    NSAlert *a=[NSAlert new];
    a.messageText=@"Update this Mac";
    a.informativeText=[NSString stringWithFormat:@"Version %@. Choose how to update this Mac. Checking saves your choices.",self.installed];
    NSPopUpButton *picker=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,317,30) pullsDown:NO];
    [picker addItemsWithTitles:targets()];
    picker.autoenablesItems=NO;
    for (NSInteger i=0;i<3;i++) [picker itemAtIndex:i].enabled=((i==0)==self.host);
    [picker selectItemAtIndex:self.target];
    NSView *form = [[NSView alloc] initWithFrame:NSMakeRect(0,0,328,102)];
    picker.frame = NSMakeRect(0,70,328,30);
    [form addSubview:picker];
    NSTextField *caption = [NSTextField labelWithString:@"When TwinDesk is idle"];
    caption.frame = NSMakeRect(3,37,320,20);
    [form addSubview:caption];
    NSPopUpButton *policy = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,3,328,30) pullsDown:NO];
    [policy addItemsWithTitles:@[@"Only check when I ask", @"Check automatically and ask to install",
        @"Install and relaunch automatically"]];
    [policy selectItemAtIndex:mode()];
    [form addSubview:policy];
    a.accessoryView=form;
    [a addButtonWithTitle:@"Check for Updates"];
    [a addButtonWithTitle:@"Cancel"];
    [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse choice){
        self.target=picker.indexOfSelectedItem;
        if (choice==NSAlertFirstButtonReturn) {
            [NSUserDefaults.standardUserDefaults setInteger:policy.indexOfSelectedItem forKey:updateMode];
            if (!self.host) [NSUserDefaults.standardUserDefaults setInteger:self.target forKey:@"TwinDeskUpdateTarget"];
        }
        if (choice==NSAlertFirstButtonReturn) [self check];
        else [self end];
    }];
}
- (void)showProgress:(NSString *)text cancellable:(BOOL)cancel {
    NSAlert *a=[NSAlert new]; a.messageText=text;
    NSProgressIndicator *bar=[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0,0,280,18)];
    bar.indeterminate=YES; [bar startAnimation:nil]; a.accessoryView=bar;
    NSButton *button=[a addButtonWithTitle:@"Cancel"]; button.enabled=cancel;
    self.progress=a;
    [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse response){
        if (response==NSAlertFirstButtonReturn && cancel) [self end];
    }];
}
- (void)finishProgress {
    if (self.progress) [self.parent endSheet:self.progress.window returnCode:NSModalResponseStop];
    self.progress=nil;
}
- (void)networkError:(NSString *)reason {
    if (self.background) { [self end]; return; }
    [self finishProgress];
    [self notice:@"Update unavailable" body:reason];
}
- (BOOL)offerCachedReceiver {
    NSDictionary *stored=TDCachedReceiverUpdate();
    if (!stored) return NO;
    NSDictionary *release=validatedManifest(stored[@"latest.json"],stored[@"latest.sig"],self.installed,NO);
    if (![release[@"newer"] boolValue]) return NO;
    self.receiverZIP=stored[@"TwinDesk-Receiver.zip"];
    [self evaluate:release];
    return YES;
}
- (void)checkFailed:(NSString *)reason {
    if (self.host) { [self networkError:reason]; return; }
    if ([self offerCachedReceiver]) return;
    if (!pairedAddress.length || !pairedSecret.length) { [self networkError:reason]; return; }
    self.relay=TDReceiveUpdate(pairedAddress,pairedSecret,^(NSDictionary *files){
        if ([self deferIfBusy]) return;
        self.relay=nil;
        if (files) TDCacheReceiverUpdate(files);
        // An offline MacBook can offer a newer package, but cannot establish
        // that the iMac already has the newest public release.
        if (![self offerCachedReceiver]) [self networkError:reason];
    });
}
- (void)asset:(NSString *)name then:(void (^)(NSData *))next {
    self.fetch=[TDUpdateFetch new];
    [self.fetch readAsset:name atCommit:self.commit done:^(NSData *data, NSString *error){
        if ([self deferIfBusy]) return;
        if (!error) next(data);
        else if ([name hasSuffix:@".zip"]) [self networkError:error];
        else [self checkFailed:error];
    }];
}
- (void)check {
    if (!self.background) [self showProgress:@"Checking for updates…" cancellable:YES];
    self.fetch=[TDUpdateFetch new];
    [self.fetch resolveMain:^(NSData *sha, NSString *error) {
        if ([self deferIfBusy]) return;
        if (error) { [self checkFailed:error]; return; }
        self.commit=[[[NSString alloc] initWithData:sha encoding:NSASCIIStringEncoding]
                     stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        [self asset:@"latest.json" then:^(NSData *raw){
            [self asset:@"latest.sig" then:^(NSData *signature){
                NSDictionary *release=validatedManifest(raw,signature,self.installed,self.host);
                if (!self.host && [release[@"newer"] boolValue]) {
                    NSDictionary *cache=TDCachedReceiverUpdate();
                    if ([raw isEqual:cache[@"latest.json"]]) self.receiverZIP=cache[@"TwinDesk-Receiver.zip"];
                }
                [self evaluate:release];
            }];
        }];
    }];
}
- (void)evaluate:(NSDictionary *)release {
    [self finishProgress];
    if (!release) {
        if (self.background) { [self end]; return; }
        [self notice:@"Couldn’t verify the release" body:@"The publisher signature or version is invalid. This app is unchanged."];
        return;
    }
    NSString *version=release[@"version"];
    if (![release[@"newer"] boolValue]) {
        markChecked();
        if (self.background) { [self end]; return; }
        [self notice:@"You’re up to date" body:[NSString stringWithFormat:@"%@ is installed. The published version is %@.",self.installed,version]];
        return;
    }
    // The menu panel is normally hidden. Only open it for a verified update.
    if (self.background && !self.parent.visible) [self.parent makeKeyAndOrderFront:nil];
    if (self.background && mode()==TDInstall) {
        [self download:release];
        return;
    }
    markChecked();
    self.background=NO;
    NSAlert *a=[NSAlert new];
    a.messageText=[NSString stringWithFormat:@"Install TwinDesk %@?",version];
    a.informativeText=[NSString stringWithFormat:@"%@\nThe update will open on this Mac. Your current copy stays available.",targets()[self.target]];
    [a addButtonWithTitle:@"Install & Relaunch"]; [a addButtonWithTitle:@"Later"];
    [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse result){
        if (result==NSAlertFirstButtonReturn) [self download:release];
        else [self end];
    }];
}
- (void)download:(NSDictionary *)release {
    if (!self.background) [self showProgress:@"Downloading TwinDesk…" cancellable:YES];
    void (^install)(NSData *)=^(NSData *zip){
        // This callback runs on the main thread after a final busy check.
        // Keep the panel locked through verification and launch.
        markChecked();
        self.background=NO;
        [self finishProgress];
        [self showProgress:@"Verifying and installing…" cancellable:NO];
        TDInstallUpdate(zip,release[@"digest"],release[@"version"],^(NSString *failure){
            [self finishProgress]; [self notice:@"Update stopped" body:failure];
        });
    };
    if (self.receiverZIP && !self.host) install(self.receiverZIP);
    else [self asset:self.host ? @"TwinDesk-Host.zip" : @"TwinDesk-Receiver.zip" then:install];
}
@end

static TDUpdater *makeUpdater(NSWindow *window) {
    TDUpdater *u=[TDUpdater new]; active=u;
    u.parent=window;
    u.installed=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    u.host=[NSBundle.mainBundle.bundleIdentifier isEqualToString:@"local.twindesk.host"];
    char model[128]={0}; size_t n=sizeof(model);
    sysctlbyname("hw.model",model,&n,NULL,0);
    NSInteger preferred=[NSUserDefaults.standardUserDefaults integerForKey:@"TwinDeskUpdateTarget"];
    u.target=u.host?0:((preferred==1 || preferred==2) ? preferred : (!strncmp(model,"iMac14,",7)?2:1));
    return u;
}
void TDShowUpdates(NSWindow *window, BOOL busy) {
    if (active.background) [active end];
    if (active || window.attachedSheet) return;
    TDUpdater *u=makeUpdater(window);
    if (busy) [u notice:@"Finish streaming first" body:u.host?@"Choose Disconnect in the menu bar, then check again.":@"Disconnect this iMac before opening Updates."];
    else [u choose];
}

static void schedule(NSWindow *window, BOOL (^busy)(void), int seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)seconds*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        // A busy Mac or a failed connection stays eligible for the next tick.
        // Only a verified response starts the six-hour interval.
        BOOL ready=!active && !window.attachedSheet && !window.miniaturized && !busy();
        if (ready && checkDue()) {
            TDUpdater *u=makeUpdater(window);
            u.busy=busy;
            u.background=YES;
            [u check];
        }
        schedule(window,busy,5*60);
    });
}
void TDScheduleUpdates(NSWindow *window, BOOL (^busy)(void)) {
    schedule(window,busy,8);
}
