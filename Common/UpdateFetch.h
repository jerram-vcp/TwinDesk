#import <Foundation/Foundation.h>

// A single, cancellable request. All callbacks arrive on the main thread.
typedef void (^TDFetchResult)(NSData *data, NSString *error);
@interface TDUpdateFetch : NSObject
- (instancetype)initWithToken:(NSString *)token;
- (void)resolveMain:(TDFetchResult)done;
- (void)readAsset:(NSString *)name atCommit:(NSString *)commit done:(TDFetchResult)done;
- (void)cancel;
+ (NSString *)cli;
@end
