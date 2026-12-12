#import <Cocoa/Cocoa.h>
void TDShowUpdates(NSWindow *window, BOOL busy);
void TDScheduleUpdates(NSWindow *window, BOOL (^busy)(void));
