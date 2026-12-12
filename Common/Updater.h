#import <Cocoa/Cocoa.h>
void TDShowUpdates(NSWindow *window, BOOL busy);
void TDScheduleUpdates(NSWindow *window, BOOL (^busy)(void));
// The Host only shares a signed Receiver package with authenticated peers.
void TDProvideReceiverUpdate(void (^done)(NSDictionary *files));
void TDRememberPairedHost(NSString *address, NSString *secret);
