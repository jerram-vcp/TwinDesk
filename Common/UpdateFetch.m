#import "UpdateFetch.h"

static NSString *const root = @"repos/jerram-vcp/TwinDesk/";
static NSString *const unavailable = @"Couldn’t read the private release. Check your connection and GitHub access.";
static NSString *const oversized = @"The release file exceeded its size limit.";
static const NSUInteger MB = 1024 * 1024;

@interface TDUpdateFetch () <NSURLSessionDataDelegate>
@property(nonatomic,copy) NSString *token;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSTask *task;
@property(nonatomic,copy) TDFetchResult completion;
@property(nonatomic,strong) NSMutableData *bytes;
@property(nonatomic) NSUInteger limit;
@end

@implementation TDUpdateFetch
+ (NSString *)cli {
    for (NSString *path in @[@"/opt/homebrew/bin/gh",@"/usr/local/bin/gh",@"/opt/local/bin/gh"])
        if ([NSFileManager.defaultManager isExecutableFileAtPath:path]) return path;
    return nil;
}
- (instancetype)initWithToken:(NSString *)token {
    self = [super init];
    if (self) _token = [token copy];
    return self;
}
- (void)cancel {
    self.completion = nil;
    self.token = nil;
    [self.session invalidateAndCancel];
    self.session = nil;
    if (self.task.isRunning) [self.task terminate];
    self.task = nil;
    self.bytes = nil;
}
- (void)finish:(NSData *)data error:(NSString *)error {
    TDFetchResult done = self.completion;
    [self cancel];
    if (done) done(error ? nil : data, error ?: (data.length ? nil : unavailable));
}
- (void)resolveMain:(TDFetchResult)done {
    [self request:@"commits/main" accept:@"application/vnd.github.sha" limit:128 done:done];
}
- (void)readAsset:(NSString *)name atCommit:(NSString *)commit done:(TDFetchResult)done {
    NSDictionary *limits = @{@"latest.json":@8192, @"latest.sig":@128,
        @"TwinDesk-Host.zip":@(MB), @"TwinDesk-Receiver.zip":@(MB)};
    if (!limits[name] || commit.length!=40 || strspn(commit.UTF8String,"0123456789abcdef")!=40) {
        done(nil, @"Invalid release location.");
        return;
    }
    NSString *path = [NSString stringWithFormat:@"contents/dist/%@?ref=%@", name, commit];
    // The GitHub CLI can transform binary stdout. Contents returns lossless
    // Base64 for files up to 1 MiB. Limit both the envelope and decoded data.
    NSUInteger max = [limits[name] unsignedIntegerValue];
    [self request:path accept:@"application/vnd.github+json" limit:max*2+8192 done:^(NSData *body, NSString *error) {
        if (error) { done(nil,error); return; }
        id item=[NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
        NSString *expected=[@"dist/" stringByAppendingString:name];
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"type"] isEqual:@"file"] ||
            ![item[@"path"] isEqual:expected] || ![item[@"encoding"] isEqual:@"base64"] ||
            ![item[@"size"] isKindOfClass:NSNumber.class] || ![item[@"content"] isKindOfClass:NSString.class] ||
            [item[@"size"] unsignedIntegerValue] > max) {
            done(nil,@"GitHub returned an unexpected release file."); return;
        }
        NSString *base64 = [item[@"content"] stringByReplacingOccurrencesOfString:@"\n" withString:@""];
        NSData *decoded=[[NSData alloc] initWithBase64EncodedString:base64 options:0];
        if (!decoded.length || decoded.length!=[item[@"size"] unsignedIntegerValue]) {
            done(nil,@"Incomplete download. Try again."); return;
        }
        done(decoded,nil);
    }];
}
- (void)request:(NSString *)suffix accept:(NSString *)accept limit:(NSUInteger)limit done:(TDFetchResult)done {
    self.completion = done;
    self.limit = limit;
    NSString *route = [root stringByAppendingString:suffix];
    __weak TDUpdateFetch *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,45*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        TDUpdateFetch *fetch = weak;
        if (fetch.completion) [fetch finish:nil error:@"GitHub took too long to respond. Try again."];
    });
    if (!self.token.length) {
        NSString *path = [TDUpdateFetch cli];
        if (!path) { [self finish:nil error:@"Sign in to access TwinDesk on this Mac."]; return; }
        NSTask *task = [NSTask new];
        self.task = task;
        task.executableURL = [NSURL fileURLWithPath:path];
        task.arguments = @[@"api", @"--hostname", @"github.com", @"-H",
            [@"Accept: " stringByAppendingString:accept], route];
        NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
        [env removeObjectForKey:@"GH_DEBUG"];
        env[@"GH_PROMPT_DISABLED"]=@"1";
        env[@"GH_NO_UPDATE_NOTIFIER"]=@"1";
        task.environment=env;
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        if (![task launchAndReturnError:NULL]) { [self finish:nil error:unavailable]; return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
            NSMutableData *data = [NSMutableData data];
            NSFileHandle *stream = pipe.fileHandleForReading;
            NSString *failure = nil;
            while (YES) {
                @autoreleasepool {
                    NSData *chunk = [stream readDataOfLength:MIN(32768, limit+1-data.length)];
                    if (!chunk.length) break;
                    if (chunk.length > limit-data.length) { failure = oversized; break; }
                    [data appendData:chunk];
                }
            }
            [stream closeFile];
            if (!failure) {
                [task waitUntilExit];
                if (task.terminationStatus!=0) failure=unavailable;
            }
            dispatch_async(dispatch_get_main_queue(),^{ [weak finish:data error:failure]; });
        });
        return;
    }
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.URLCache = nil;
    cfg.HTTPCookieStorage = nil;
    cfg.URLCredentialStorage = nil;
    cfg.timeoutIntervalForResource = 40;
    self.session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:NSOperationQueue.mainQueue];
    NSURL *url = [NSURL URLWithString:[@"https://api.github.com/" stringByAppendingString:route]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:accept forHTTPHeaderField:@"Accept"];
    [req setValue:[@"Bearer " stringByAppendingString:self.token] forHTTPHeaderField:@"Authorization"];
    [req setValue:@"TwinDesk-macOS" forHTTPHeaderField:@"User-Agent"];
    self.bytes = [NSMutableData data];
    [[self.session dataTaskWithRequest:req] resume];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
    BOOL large = response.expectedContentLength > (long long)self.limit;
    BOOL ok = self.completion && !large && status==200;
    completion(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
    if (!ok) [self finish:nil error:large ? oversized : unavailable];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (data.length > self.limit-self.bytes.length) { [self finish:nil error:oversized]; return; }
    [self.bytes appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    [self finish:self.bytes error:error ? unavailable : nil];
}
@end
