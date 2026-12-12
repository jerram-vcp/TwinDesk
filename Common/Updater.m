#import "Updater.h"
#import "Release.h"
#import "ReleaseSignature.h"
#import "UpdateFetch.h"
#import "InstallUpdate.h"
#import <Security/Security.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <sys/sysctl.h>

// All endpoints are fixed to one private repository. The manifest never
// controls a URL, a command, or an extraction path.
static NSString *const repo=@"jerram-vcp/TwinDesk";
static NSString *const keyService=@"local.twindesk.github.read";
static NSString *const updateMode = @"TwinDeskUpdateMode";
typedef NS_ENUM(NSInteger, TDMode) { TDManual, TDNotify, TDInstall };
static TDMode mode(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    if (![prefs objectForKey:updateMode]) return TDNotify;
    NSInteger value = [prefs integerForKey:updateMode];
    return value==TDInstall ? TDInstall : (value==TDManual ? TDManual : TDNotify);
}
static NSArray *targets(void) { return @[@"MacBook Pro  ·  Host",@"2017 iMac  ·  Receiver",@"2013 iMac  ·  Receiver"]; }
static NSMutableDictionary *query(void) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService:keyService,(__bridge id)kSecAttrAccount:repo} mutableCopy];
}
static NSString *savedToken(BOOL silent) {
    NSMutableDictionary *q=query();
    q[(__bridge id)kSecReturnData]=@YES;
    if (silent) {
        LAContext *context = [LAContext new];
        context.interactionNotAllowed = YES;
        q[(__bridge id)kSecUseAuthenticationContext] = context;
    }
    CFTypeRef result=NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q,&result)!=errSecSuccess) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(result) encoding:NSUTF8StringEncoding];
}
static BOOL remember(NSString *token) {
    NSMutableDictionary *q=query();
    NSDictionary *values=@{(__bridge id)kSecValueData:[token dataUsingEncoding:NSUTF8StringEncoding]};
    OSStatus result=SecItemUpdate((__bridge CFDictionaryRef)q,(__bridge CFDictionaryRef)values);
    if (result!=errSecItemNotFound) return result==errSecSuccess;
    [q addEntriesFromDictionary:values];
    q[(__bridge id)kSecAttrAccessible]=(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
    return SecItemAdd((__bridge CFDictionaryRef)q,NULL)==errSecSuccess;
}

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
@property(nonatomic,copy) NSString *token, *installed, *commit;
@property(nonatomic,copy) BOOL (^busy)(void);
@property(nonatomic) NSInteger target;
@property(nonatomic) BOOL host, save, background;
@end

static TDUpdater *active;
static NSTimeInterval nextCheck;
static void markChecked(void) {
    nextCheck=NSDate.timeIntervalSinceReferenceDate + 6*60*60;
}
static BOOL checkDue(void) {
    return mode()!=TDManual && NSDate.timeIntervalSinceReferenceDate>=nextCheck;
}
@implementation TDUpdater
- (void)end {
    [self.fetch cancel];
    self.fetch=nil;
    self.token=nil;
    if (active==self) active=nil;
}
- (BOOL)deferIfBusy {
    if (active!=self) return YES;
    if (self.background && (self.busy() || self.parent.attachedSheet || !self.parent.visible || self.parent.miniaturized)) {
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
    [a addButtonWithTitle:@"GitHub Access…"];
    [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse choice){
        self.target=picker.indexOfSelectedItem;
        if (choice==NSAlertFirstButtonReturn || choice==NSAlertThirdButtonReturn) {
            [NSUserDefaults.standardUserDefaults setInteger:policy.indexOfSelectedItem forKey:updateMode];
            if (!self.host) [NSUserDefaults.standardUserDefaults setInteger:self.target forKey:@"TwinDeskUpdateTarget"];
        }
        if (choice==NSAlertFirstButtonReturn) {
            self.token=savedToken(NO);
            if (self.token.length || [TDUpdateFetch cli]) [self check];
            else [self access:@"Sign in once to read the private TwinDesk repository on this Mac."];
        } else if (choice==NSAlertThirdButtonReturn) [self access:@"Use GitHub CLI if signed in, or enter a fine-grained GitHub token."];
        else [self end];
    }];
}
- (void)access:(NSString *)reason {
    NSAlert *a=[NSAlert new];
    a.messageText=@"Private GitHub access";
    a.informativeText=[reason stringByAppendingString:@"\n\nLimit the token to jerram-vcp/TwinDesk with Contents read-only. It goes directly to GitHub. Save it in Keychain to enable automatic checks."];
    NSView *v=[[NSView alloc] initWithFrame:NSMakeRect(0,0,326,91)];
    NSSecureTextField *field=[[NSSecureTextField alloc] initWithFrame:NSMakeRect(0,61,326,26)];
    field.placeholderString=@"Read-only token";
    [v addSubview:field];
    NSButton *save=[NSButton checkboxWithTitle:@"Save in this Mac’s Keychain" target:nil action:nil];
    save.frame=NSMakeRect(0,32,325,23); [v addSubview:save];
    NSButton *link=[NSButton buttonWithTitle:@"Create token on GitHub ↗" target:self action:@selector(openGitHub:)];
    link.frame=NSMakeRect(-5,0,222,30); [v addSubview:link];
    [a addButtonWithTitle:@"Check"]; [a addButtonWithTitle:@"Cancel"]; [a addButtonWithTitle:@"Forget token"];
    a.accessoryView=v; a.window.initialFirstResponder=field;
    [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse choice){
        NSString *input=[field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        field.stringValue=@"";
        if (choice==NSAlertThirdButtonReturn) {
            OSStatus s=SecItemDelete((__bridge CFDictionaryRef)query());
            [self notice:@"GitHub access" body:(s==errSecSuccess || s==errSecItemNotFound)?@"TwinDesk has no saved token on this Mac. GitHub CLI settings are unchanged.":@"Couldn’t remove this Keychain entry. Use Keychain Access."];
        } else if (choice==NSAlertFirstButtonReturn) {
            if (!input.length && [TDUpdateFetch cli]) { self.token=nil; self.save=NO; [self check]; return; }
            if (![input hasPrefix:@"github_pat_"] || input.length>512 ||
                [input rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound) {
                [self access:@"Enter a fine-grained token beginning with github_pat_."]; return;
            }
            self.token=input; self.save=save.state==NSControlStateValueOn;
            [self check];
        } else [self end];
    }];
}
- (void)openGitHub:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/settings/personal-access-tokens/new?name=TwinDesk&contents=read"]];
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
    [self access:reason];
}
- (void)asset:(NSString *)name then:(void (^)(NSData *))next {
    self.fetch=[[TDUpdateFetch alloc] initWithToken:self.token];
    [self.fetch readAsset:name atCommit:self.commit done:^(NSData *data, NSString *error){
        if ([self deferIfBusy]) return;
        if (error) [self networkError:error];
        else next(data);
    }];
}
- (void)check {
    if (!self.background) [self showProgress:@"Checking for updates…" cancellable:YES];
    self.fetch=[[TDUpdateFetch alloc] initWithToken:self.token];
    [self.fetch resolveMain:^(NSData *sha, NSString *error) {
        if ([self deferIfBusy]) return;
        if (error) { [self networkError:error]; return; }
        self.commit=[[[NSString alloc] initWithData:sha encoding:NSASCIIStringEncoding]
                     stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        [self asset:@"latest.json" then:^(NSData *raw){
            [self asset:@"latest.sig" then:^(NSData *signature){
                [self evaluate:validatedManifest(raw,signature,self.installed,self.host)];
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
    if (self.save && !remember(self.token)) {
        [self notice:@"Keychain was unavailable" body:@"Retry with Save in Keychain unchecked."]; return;
    }
    NSString *version=release[@"version"];
    if (![release[@"newer"] boolValue]) {
        markChecked();
        if (self.background) { [self end]; return; }
        [self notice:@"You’re up to date" body:[NSString stringWithFormat:@"%@ is installed. The latest published version is %@.",self.installed,version]];
        return;
    }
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
    [self asset:@(TDReleaseAsset((int)self.target)) then:^(NSData *zip){
        // This callback runs on the main thread after a final busy check.
        // Keep the panel locked through verification and launch.
        markChecked();
        self.background=NO;
        [self finishProgress];
        [self showProgress:@"Verifying and installing…" cancellable:NO];
        TDInstallUpdate(zip,release[@"digest"],release[@"version"],^(NSString *failure){
            [self finishProgress]; [self notice:@"Update stopped" body:failure];
        });
    }];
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
    if (busy) [u notice:@"Finish streaming first" body:u.host?@"Click Stop displays, then open Updates again.":@"Disconnect this iMac before opening Updates."];
    else [u choose];
}

static void schedule(NSWindow *window, BOOL (^busy)(void), int seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)seconds*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        // A busy Mac or a failed connection stays eligible for the next tick.
        // Only a verified response starts the six-hour interval.
        BOOL ready=!active && !window.attachedSheet && window.visible && !window.miniaturized && !busy();
        if (ready && checkDue()) {
            NSString *token=savedToken(YES);
            if (token.length || [TDUpdateFetch cli]) {
                TDUpdater *u=makeUpdater(window);
                u.busy=busy;
                u.background=YES;
                u.token=token;
                [u check];
            }
        }
        schedule(window,busy,5*60);
    });
}
void TDScheduleUpdates(NSWindow *window, BOOL (^busy)(void)) {
    schedule(window,busy,8);
}
