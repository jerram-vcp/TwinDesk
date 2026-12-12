#import "Updater.h"
#import "Release.h"
#import "InstallUpdate.h"
#import <Security/Security.h>
#import <sys/sysctl.h>

// All endpoints are fixed to one private repository. The manifest never
// controls a URL, a command, or an extraction path.
static NSString *const repo=@"jerram-vcp/TwinDesk";
static NSString *const keyService=@"local.twindesk.github.read";
static NSString *const tdMediaType=@"application/vnd.github+json";
static NSArray *targets(void) { return @[@"MacBook Pro  ·  Host",@"2017 iMac  ·  Receiver",@"2013 iMac  ·  Receiver"]; }
static NSString *ghPath(void) {
    for (NSString *path in @[@"/opt/homebrew/bin/gh",@"/usr/local/bin/gh",@"/opt/local/bin/gh"])
        if ([NSFileManager.defaultManager isExecutableFileAtPath:path]) return path;
    return nil;
}
static NSMutableDictionary *query(void) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService:keyService,(__bridge id)kSecAttrAccount:repo} mutableCopy];
}
static NSString *savedToken(void) {
    NSMutableDictionary *q=query();
    q[(__bridge id)kSecReturnData]=@YES;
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

typedef void (^FetchCompletion)(NSData *, NSString *);
@interface TDUpdater : NSObject <NSURLSessionTaskDelegate>
@property(nonatomic,strong) NSWindow *parent;
@property(nonatomic,strong) NSAlert *progress;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSTask *task;
@property(nonatomic,copy) NSString *token, *installed;
@property(nonatomic) NSInteger target;
@property(nonatomic) BOOL host, save;
@property(nonatomic) NSUInteger request;
@end

static TDUpdater *active;
@implementation TDUpdater
- (void)end {
    self.request++;
    [self.session invalidateAndCancel];
    self.session=nil;
    if (self.task.isRunning) [self.task terminate];
    self.task=nil;
    self.token=nil;
    if (active==self) active=nil;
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
    a.informativeText=[NSString stringWithFormat:@"Installed version %@. Check the latest build in the private %@ repository.",self.installed,repo];
    NSPopUpButton *picker=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,317,30) pullsDown:NO];
    [picker addItemsWithTitles:targets()];
    picker.autoenablesItems=NO;
    for (NSInteger i=0;i<3;i++) [picker itemAtIndex:i].enabled=((i==0)==self.host);
    [picker selectItemAtIndex:self.target];
    a.accessoryView=picker;
    [a addButtonWithTitle:@"Check for Updates"];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"GitHub Access…"];
    [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse choice){
        self.target=picker.indexOfSelectedItem;
        if (choice==NSAlertFirstButtonReturn) {
            self.token=savedToken();
            if (self.token.length || ghPath()) [self check];
            else [self access:@"Sign in once to read the private TwinDesk repository on this Mac."];
        } else if (choice==NSAlertThirdButtonReturn) [self access:@"Use GitHub CLI if signed in, or enter a fine-grained GitHub token."];
        else [self end];
    }];
}
- (void)access:(NSString *)reason {
    NSAlert *a=[NSAlert new];
    a.messageText=@"Private GitHub access";
    a.informativeText=[reason stringByAppendingString:@"\n\nLimit the token to jerram-vcp/TwinDesk with Contents read-only. It goes directly to GitHub. Never paste it into chat."];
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
            if (!input.length && ghPath()) { self.token=nil; self.save=NO; [self check]; return; }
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
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
    // Do not forward the credential to a redirect target.
    completion(nil);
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
- (void)fetch:(NSString *)name done:(FetchCompletion)done {
    NSUInteger serial=++self.request;
    NSString *route=[NSString stringWithFormat:@"repos/%@/contents/dist/%@?ref=main",repo,name];
    FetchCompletion complete=^(NSData *data, NSString *error){
        dispatch_async(dispatch_get_main_queue(),^{
            if (serial!=self.request || self!=active) return;
            [self.session finishTasksAndInvalidate]; self.session=nil; self.task=nil;
            if (!data.length || data.length>2*1024*1024) {
                [self finishProgress];
                [self access:error ?: @"The download failed. Check the repository and your GitHub sign-in."];
                return;
            }
            // GitHub Contents encodes small files inside JSON. This also
            // avoids binary stream transformations by CLI output filters.
            id item=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            NSString *expected=[@"dist/" stringByAppendingString:name];
            if (![item isKindOfClass:NSDictionary.class] || ![item[@"type"] isEqual:@"file"] ||
                ![item[@"path"] isEqual:expected] || ![item[@"encoding"] isEqual:@"base64"] ||
                ![item[@"size"] isKindOfClass:NSNumber.class] || ![item[@"content"] isKindOfClass:NSString.class]) {
                [self finishProgress];
                [self notice:@"Unsupported download" body:@"Check that the signed app ZIP is under 1 MiB in the private repository."];
                return;
            }
            NSData *decoded=[[NSData alloc] initWithBase64EncodedString:item[@"content"] options:NSDataBase64DecodingIgnoreUnknownCharacters];
            if (!decoded.length || decoded.length!=[item[@"size"] unsignedIntegerValue]) {
                [self finishProgress];
                [self notice:@"Incomplete download" body:@"Check for updates again. The original app is unchanged."];
                return;
            }
            done(decoded,nil);
        });
    };
    if (!self.token.length) {
        NSString *path=ghPath();
        if (!path) { complete(nil,@"GitHub CLI is unavailable. Enter a read-only token."); return; }
        NSTask *task=[NSTask new];
        self.task=task; task.executableURL=[NSURL fileURLWithPath:path];
        task.arguments=@[@"api",@"--hostname",@"github.com",@"-H",[@"Accept: " stringByAppendingString:tdMediaType],route];
        NSPipe *pipe=[NSPipe pipe]; task.standardOutput=pipe; task.standardError=NSFileHandle.fileHandleWithNullDevice;
        task.standardInput=NSFileHandle.fileHandleWithNullDevice;
        if (![task launchAndReturnError:NULL]) { complete(nil,@"Couldn’t open GitHub CLI."); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            NSData *data=[pipe.fileHandleForReading readDataToEndOfFile]; [task waitUntilExit];
            if (task.terminationStatus) complete(nil,@"GitHub CLI could not read TwinDesk. Check account access and whether the build has been published.");
            else complete(data,nil);
        });
        return;
    }
    NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.URLCache=nil; cfg.HTTPShouldSetCookies=NO; cfg.timeoutIntervalForResource=40;
    self.session=[NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:[@"https://api.github.com/" stringByAppendingString:route]]];
    [req setValue:tdMediaType forHTTPHeaderField:@"Accept"];
    [req setValue:[@"Bearer " stringByAppendingString:self.token] forHTTPHeaderField:@"Authorization"];
    [req setValue:@"TwinDesk-macOS" forHTTPHeaderField:@"User-Agent"];
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        NSInteger status=[(NSHTTPURLResponse *)response statusCode];
        if (error) complete(nil,@"Couldn’t contact GitHub. Check this Mac’s internet connection.");
        else if (status!=200) complete(nil,[NSString stringWithFormat:@"GitHub returned %ld. Check read access and whether the private build is published.",(long)status]);
        else complete(data,nil);
    }] resume];
}
- (void)check {
    [self showProgress:@"Checking for updates…" cancellable:YES];
    [self fetch:@"latest.json" done:^(NSData *data, NSString *error){
        [self finishProgress];
        id manifest=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if (![manifest isKindOfClass:NSDictionary.class]) manifest=nil;
        NSString *version=manifest[@"version"];
        NSDictionary *hashes=manifest[@"sha256"];
        NSString *digest=[hashes isKindOfClass:NSDictionary.class] ? hashes[self.host?@"Host":@"Receiver"]:nil;
        uint64_t latest=0,current=0;
        if (![version isKindOfClass:NSString.class] || version.length!=strlen(version.UTF8String) ||
            !TDReleaseVersion(version.UTF8String,&latest) || !TDReleaseVersion(self.installed.UTF8String,&current) ||
            ![digest isKindOfClass:NSString.class] || digest.length!=64 || !TDReleaseHash(digest.UTF8String)) {
            [self notice:@"Couldn’t verify the release" body:@"The update list is invalid. This app is unchanged."]; return;
        }
        if (self.save && !remember(self.token)) {
            [self notice:@"Keychain was unavailable" body:@"Retry with Save in Keychain unchecked."]; return;
        }
        if (latest<=current) {
            [self notice:@"You’re up to date" body:[NSString stringWithFormat:@"%@ is installed. The latest published version is %@.",self.installed,version]]; return;
        }
        NSAlert *a=[NSAlert new];
        a.messageText=[NSString stringWithFormat:@"Install TwinDesk %@?",version];
        a.informativeText=[NSString stringWithFormat:@"%@\nThe update will open on this Mac. Your current copy stays available.",targets()[self.target]];
        [a addButtonWithTitle:@"Install & Relaunch"]; [a addButtonWithTitle:@"Cancel"];
        [a beginSheetModalForWindow:self.parent completionHandler:^(NSModalResponse result){
            if (result!=NSAlertFirstButtonReturn) { [self end]; return; }
            [self showProgress:@"Downloading TwinDesk…" cancellable:YES];
            [self fetch:@(TDReleaseAsset((int)self.target)) done:^(NSData *zip, NSString *fail){
                [self finishProgress];
                [self showProgress:@"Verifying and installing…" cancellable:NO];
                TDInstallUpdate(zip,digest,version,^(NSString *failure){
                    [self finishProgress]; [self notice:@"Update stopped" body:failure];
                });
            }];
        }];
    }];
}
@end

void TDShowUpdates(NSWindow *window, BOOL busy) {
    if (active || window.attachedSheet) return;
    TDUpdater *u=[TDUpdater new]; active=u;
    u.parent=window;
    u.installed=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    u.host=[NSBundle.mainBundle.bundleIdentifier isEqualToString:@"local.twindesk.host"];
    char model[128]={0}; size_t n=sizeof(model);
    sysctlbyname("hw.model",model,&n,NULL,0);
    u.target=u.host?0:(!strncmp(model,"iMac14,",7)?2:1);
    if (busy) [u notice:@"Finish streaming first" body:u.host?@"Click Stop displays, then open Updates again.":@"Disconnect this iMac before opening Updates."];
    else [u choose];
}
