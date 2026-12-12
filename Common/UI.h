#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
NSColor *Mint(void);
NSColor *Subtle(void);
NSWindow *Panel(NSString *role, id owner);
NSView *TDPage(NSWindow *window, NSInteger index);
void TDSelectPage(NSWindow *window, NSInteger index);
void TDSetConnected(NSWindow *window, BOOL connected);
void TDRule(NSView *parent, CGFloat top);
NSView *Card(NSView *parent, NSRect rect);
NSTextField *Label(NSView *parent, NSString *text, NSRect rect, CGFloat size, NSColor *color);
NSTextField *TDStatusLabel(NSView *parent);
NSTextField *Field(NSView *parent, NSString *placeholder, NSRect rect);
NSButton *Action(NSView *parent, NSString *text, NSRect rect, id target, SEL action);
void Later(double delay, dispatch_block_t block);
#import "Discovery.h"
@protocol TDMenuOwner <NSApplicationDelegate>
- (void)selectMachine:(NSMenuItem *)item;
- (void)pairByCode:(id)sender;
- (void)showLocation:(id)sender;
- (void)disconnectMenu:(id)sender;
- (void)checkForUpdates:(id)sender;
@optional
- (void)refreshAddress;
@end
void TDMenuState(NSWindow *window,BOOL active,BOOL canAdd);
void TDOpenMenu(NSWindow *window,BOOL machines);
void TDPresent(NSWindow *window,NSInteger page);
void TDChooseLocation(NSWindow *window,NSInteger side,BOOL both,BOOL allowsBoth,BOOL locked,
                      NSString *action,void (^apply)(NSInteger side,BOOL both));
void TDAuthenticate(NSWindow *window,TDNearby *machine,NSString *manual,
                    void (^paired)(NSString *address,NSString *secret));
