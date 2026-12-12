#import <Foundation/Foundation.h>
#import <Network/Network.h>

@interface TDNearby : NSObject
@property(nonatomic,readonly,copy) NSString *name;
@property(nonatomic,readonly,strong) nw_endpoint_t endpoint;
@end

// Use lifecycle methods on main. Changes are delivered on main. Discovery
// reports local Bonjour advertisements without opening connections.
@interface TDDiscovery : NSObject
- (void)browseReceivers:(BOOL)receivers changed:(void (^)(NSArray<TDNearby *> *machines, NSString *error))changed;
- (void)stop;
@end
