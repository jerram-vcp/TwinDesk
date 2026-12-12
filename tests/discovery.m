#import "../Common/Discovery.m"
static TDDiscovery *discovery;
static nw_listener_t alpha, beta;
static NSString *alphaName,*betaName;
static int phase;
static void Require(BOOL good,const char *message) {
    if (!good) { fprintf(stderr,"%s\n",message); exit(1); }
}
static nw_listener_t Advertise(NSString *name,NSString *type) {
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_only(parameters,true);
    nw_listener_t listener=nw_listener_create(parameters);
    Require(listener!=nil,"Could not create isolated test advertiser.");
    nw_listener_set_queue(listener,dispatch_get_main_queue());
    nw_listener_set_advertise_descriptor(listener,nw_advertise_descriptor_create_bonjour_service(name.UTF8String,type.UTF8String,"local."));
    nw_listener_set_new_connection_handler(listener,^(nw_connection_t link){ nw_connection_cancel(link); });
    nw_listener_set_state_changed_handler(listener,^(nw_listener_state_t state,__unused nw_error_t error) {
        Require(state!=nw_listener_state_failed,"Isolated test advertiser failed.");
    });
    nw_listener_start(listener);
    return listener;
}
int main(void) {
    @autoreleasepool {
        NSString *suffix=[NSUUID.UUID.UUIDString substringToIndex:8];
        NSString *type=[NSString stringWithFormat:@"_twd%@._tcp",suffix.lowercaseString];
        alphaName=[@"Alpha-" stringByAppendingString:suffix];
        betaName=[@"Beta-" stringByAppendingString:suffix];
        discovery=[TDDiscovery new];
        [discovery browseType:type.UTF8String changed:^(NSArray<TDNearby *> *machines,NSString *error) {
            Require(NSThread.isMainThread,"Discovery callback left main.");
            Require(error==nil,"Isolated Bonjour discovery reported an error.");
            Require(machines.count<=2,"Unexpected service in isolated test namespace.");
            NSMutableSet *seen=[NSMutableSet new];
            for (TDNearby *machine in machines) {
                Require([machine.name isEqual:alphaName] || [machine.name isEqual:betaName],"Unexpected name in isolated test namespace.");
                Require(![seen containsObject:machine.name],"Duplicate service row.");
                [seen addObject:machine.name];
                Require(nw_endpoint_get_type(machine.endpoint)==nw_endpoint_type_bonjour_service,"Missing service endpoint.");
            }
            if (phase==0 && machines.count==2) {
                Require([machines[0].name isEqual:alphaName] && [machines[1].name isEqual:betaName],"Discovery list was not sorted.");
                phase=1;
                nw_listener_cancel(alpha); alpha=nil;
            } else if (phase==1 && machines.count==1 && [machines[0].name isEqual:betaName]) {
                phase=2;
                [discovery stop];
                nw_listener_cancel(beta); beta=nil;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/2),dispatch_get_main_queue(),^{
                    Require(phase==2,"Stopped browser delivered a stale update.");
                    puts("Isolated Bonjour discovery addition, sorting, deduplication, removal and stop passed");
                    exit(0);
                });
            } else if (phase==2) Require(NO,"Stopped browser delivered an update.");
        }];
        beta=Advertise(betaName,type);
        alpha=Advertise(alphaName,type);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC),dispatch_get_main_queue(),^{ Require(NO,"Isolated Bonjour discovery timed out."); });
        CFRunLoopRun();
    }
}
