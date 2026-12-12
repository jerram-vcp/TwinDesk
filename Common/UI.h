#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
NSColor *Mint(void);
NSColor *Subtle(void);
NSWindow *Panel(NSString *role, CGFloat w, CGFloat h);
NSView *Card(NSView *parent, NSRect rect);
NSTextField *Label(NSView *parent, NSString *text, NSRect rect, CGFloat size, NSColor *color);
NSButton *Action(NSView *parent, NSString *text, NSRect rect, id target, SEL action);
NSTextField *Field(NSView *parent, NSString *placeholder, NSRect rect);
void Later(double delay, dispatch_block_t block);
void InstallMenu(NSString *name);
