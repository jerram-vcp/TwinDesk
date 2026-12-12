#import "Discovery.h"

enum { DiscoveryLimit=32 };
@interface TDNearby ()
@property(nonatomic,readwrite,copy) NSString *name;
@property(nonatomic,readwrite,strong) nw_endpoint_t endpoint;
@property(nonatomic,copy) NSString *identity;
@end
@implementation TDNearby
@end

@interface TDDiscovery ()
@property(nonatomic,strong) nw_browser_t browser;
@property(nonatomic,strong) NSMutableDictionary<NSString *,TDNearby *> *machines;
@property(nonatomic,copy) void (^changed)(NSArray<TDNearby *> *,NSString *);
@property(nonatomic) NSUInteger epoch;
- (void)browseType:(const char *)type changed:(void (^)(NSArray<TDNearby *> *,NSString *))changed;
@end
@implementation TDDiscovery
- (void)publish:(NSString *)error {
    NSArray *list=[_machines.allValues sortedArrayUsingComparator:^NSComparisonResult(TDNearby *a,TDNearby *b) {
        NSComparisonResult order=[a.name localizedStandardCompare:b.name];
        return order==NSOrderedSame?[a.identity compare:b.identity]:order;
    }];
    if (list.count>DiscoveryLimit) list=[list subarrayWithRange:NSMakeRange(0,DiscoveryLimit)];
    if (_changed) _changed(list,error);
}
- (void)browseReceivers:(BOOL)receivers changed:(void (^)(NSArray<TDNearby *> *,NSString *))changed {
    [self browseType:receivers?"_twreceive._tcp":"_twpair._tcp" changed:changed];
}
- (void)browseType:(const char *)type changed:(void (^)(NSArray<TDNearby *> *,NSString *))changed {
    NSAssert(NSThread.isMainThread,@"Discovery must run on main.");
    [self stop];
    _machines=[NSMutableDictionary new]; _changed=[changed copy];
    nw_browse_descriptor_t descriptor=nw_browse_descriptor_create_bonjour_service(type,"local.");
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_only(parameters,true);
    _browser=nw_browser_create(descriptor,parameters);
    if (!_browser) { [self publish:@"Nearby Macs could not be found. Try again."]; return; }
    NSUInteger epoch=_epoch;
    __weak TDDiscovery *weak=self;
    nw_browser_set_queue(_browser,dispatch_get_main_queue());
    nw_browser_set_state_changed_handler(_browser,^(nw_browser_state_t state,__unused nw_error_t error) {
        TDDiscovery *discovery=weak;
        if (!discovery || discovery.epoch!=epoch) return;
        if (state==nw_browser_state_waiting) [discovery publish:@"Allow Local Network access to find nearby Macs."];
        else if (state==nw_browser_state_failed) {
            [discovery.machines removeAllObjects];
            [discovery publish:@"Nearby Macs could not be found. Check Local Network access and try again."];
        } else if (state==nw_browser_state_ready) [discovery publish:nil];
    });
    nw_browser_set_browse_results_changed_handler(_browser,^(nw_browse_result_t old,nw_browse_result_t result,bool complete) {
        TDDiscovery *discovery=weak;
        if (!discovery || discovery.epoch!=epoch) return;
        if (old) [discovery update:old removing:YES];
        if (result) [discovery update:result removing:NO];
        if (complete) [discovery publish:nil];
    });
    nw_browser_start(_browser);
}
- (void)update:(nw_browse_result_t)result removing:(BOOL)removing {
    nw_endpoint_t endpoint=nw_browse_result_copy_endpoint(result);
    if (!endpoint || nw_endpoint_get_type(endpoint)!=nw_endpoint_type_bonjour_service) return;
    const char *rawName=nw_endpoint_get_bonjour_service_name(endpoint);
    const char *rawType=nw_endpoint_get_bonjour_service_type(endpoint);
    const char *rawDomain=nw_endpoint_get_bonjour_service_domain(endpoint);
    if (!rawName || !rawType || !rawDomain) return;
    NSString *name=[NSString stringWithUTF8String:rawName];
    NSString *type=[NSString stringWithUTF8String:rawType];
    NSString *domain=[NSString stringWithUTF8String:rawDomain];
    if (!name.length || name.length>255 || !type || !domain) return;
    NSString *key=[NSString stringWithFormat:@"%lu:%@%lu:%@%@",(unsigned long)name.length,name,(unsigned long)type.length,type,domain];
    if (removing) { [_machines removeObjectForKey:key]; return; }
    // Retain only a bounded number of advertisements. The public list is
    // always sorted, and one service seen on multiple interfaces has one row.
    if (!_machines[key] && _machines.count>=DiscoveryLimit) return;
    NSMutableCharacterSet *unreadable=[NSCharacterSet.controlCharacterSet mutableCopy];
    [unreadable formUnionWithCharacterSet:NSCharacterSet.illegalCharacterSet];
    NSString *display=[[name componentsSeparatedByCharactersInSet:unreadable] componentsJoinedByString:@""];
    display=[display stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!display.length) return;
    TDNearby *machine=[TDNearby new];
    machine.name=display; machine.endpoint=endpoint; machine.identity=key;
    _machines[key]=machine;
}
- (void)stop {
    NSAssert(NSThread.isMainThread,@"Discovery must run on main.");
    _epoch++;
    if (_browser) {
        nw_browser_set_state_changed_handler(_browser,nil);
        nw_browser_set_browse_results_changed_handler(_browser,nil);
        nw_browser_cancel(_browser); _browser=nil;
    }
    _changed=nil; _machines=nil;
}
- (void)dealloc {
    if (_browser) {
        nw_browser_set_state_changed_handler(_browser,nil);
        nw_browser_set_browse_results_changed_handler(_browser,nil);
        nw_browser_cancel(_browser);
    }
}
@end
