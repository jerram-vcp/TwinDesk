#import "UpdateFetch.h"

static NSString *const unavailable = @"Couldn’t reach the TwinDesk release on GitHub. Check your internet connection and try again.";
static NSString *const oversized = @"The release file exceeded its size limit.";

static void OnMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

@interface TDUpdateFetch () <NSURLSessionDataDelegate>
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSMutableData *bytes;
@property(nonatomic,copy) TDFetchResult completion;
@property(nonatomic) NSUInteger limit;
@end

@implementation TDUpdateFetch
- (void)cancel {
    OnMain(^{
        NSURLSession *session=self.session;
        self.session=nil;
        self.completion=nil;
        self.bytes=nil;
        [session invalidateAndCancel];
    });
}
- (void)finish:(NSData *)data error:(NSString *)error {
    TDFetchResult done=self.completion;
    [self cancel];
    if (done) done(error ? nil : data, error ?: (data.length ? nil : unavailable));
}
- (void)resolveMain:(TDFetchResult)done {
    OnMain(^{
        // Resolve once per check. All four assets must come from this one revision.
        [self request:@"https://api.github.com/repos/jerram-vcp/TwinDesk/commits/main"
            accept:@"application/vnd.github.sha" limit:128 done:done];
    });
}
- (void)readAsset:(NSString *)name atCommit:(NSString *)commit done:(TDFetchResult)done {
    OnMain(^{
        NSDictionary *limits=@{@"latest.json":@8192, @"latest.sig":@128,
            @"TwinDesk-Host.zip":@1048576, @"TwinDesk-Receiver.zip":@1048576};
        const char *sha=commit.UTF8String;
        if (!name || !limits[name] || !sha || commit.length!=40 ||
            strlen(sha)!=40 || strspn(sha,"0123456789abcdef")!=40) {
            [self cancel];
            done(nil,@"Invalid release location.");
            return;
        }
        NSString *url=[NSString stringWithFormat:
            @"https://raw.githubusercontent.com/jerram-vcp/TwinDesk/%@/dist/%@",commit,name];
        [self request:url accept:@"*/*" limit:[limits[name] unsignedIntegerValue] done:done];
    });
}
- (void)request:(NSString *)url accept:(NSString *)accept limit:(NSUInteger)limit done:(TDFetchResult)done {
    [self cancel];
    self.limit=limit;
    self.bytes=[NSMutableData data];
    self.completion=done;
    NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.URLCache=nil;
    cfg.HTTPCookieStorage=nil;
    cfg.HTTPShouldSetCookies=NO;
    cfg.URLCredentialStorage=nil;
    cfg.requestCachePolicy=NSURLRequestReloadIgnoringLocalCacheData;
    cfg.timeoutIntervalForRequest=15;
    cfg.timeoutIntervalForResource=40;
    self.session=[NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:NSOperationQueue.mainQueue];
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    [request setValue:accept forHTTPHeaderField:@"Accept"];
    [request setValue:@"TwinDesk-macOS" forHTTPHeaderField:@"User-Agent"];
    [[self.session dataTaskWithRequest:request] resume];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    // A previous request can still receive cancellation events after its replacement starts.
    if (session!=self.session) { completion(NSURLSessionResponseCancel); return; }
    NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
    BOOL large=response.expectedContentLength>(long long)self.limit;
    BOOL ok=status==200 && !large;
    completion(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
    if (!ok) {
        BOOL limited=status==403 || status==429;
        [self finish:nil error:limited ? @"GitHub is limiting requests. Try again later." :
            (large ? oversized : unavailable)];
    }
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (session!=self.session) return;
    if (data.length>self.limit-self.bytes.length) { [self finish:nil error:oversized]; return; }
    [self.bytes appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (session!=self.session) return;
    [self finish:[self.bytes copy] error:error ? unavailable : nil];
}
@end
