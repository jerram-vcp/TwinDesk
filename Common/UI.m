#import "UI.h"

static NSColor *RGB(unsigned rgb) {
    return [NSColor colorWithSRGBRed:(rgb>>16)/255. green:(rgb>>8&255)/255.
                               blue:(rgb&255)/255. alpha:1];
}
NSColor *Mint(void) { return RGB(0x7DE8CD); }
NSColor *Subtle(void) { return RGB(0xB1BDCC); }

@interface Surface : NSView @end
@implementation Surface
- (BOOL)isFlipped { return YES; }
@end

NSView *Card(NSView *parent, NSRect rect) {
    Surface *v = [[Surface alloc] initWithFrame:rect];
    v.wantsLayer = YES;
    v.layer.backgroundColor = RGB(0x202B39).CGColor;
    v.layer.cornerRadius = 12;
    [parent addSubview:v];
    return v;
}
NSTextField *Label(NSView *parent, NSString *text, NSRect rect, CGFloat size, NSColor *color) {
    NSTextField *v = [NSTextField wrappingLabelWithString:text];
    v.frame = rect;
    v.textColor = color ?: NSColor.whiteColor;
    v.font = [NSFont systemFontOfSize:size weight:size>=17 ? NSFontWeightSemibold : NSFontWeightRegular];
    [parent addSubview:v];
    return v;
}
NSTextField *Field(NSView *parent, NSString *placeholder, NSRect rect) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:rect];
    field.placeholderString = placeholder;
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.font = [NSFont monospacedSystemFontOfSize:15 weight:NSFontWeightRegular];
    field.usesSingleLineMode = YES;
    [parent addSubview:field];
    return field;
}
NSButton *Action(NSView *parent, NSString *text, NSRect rect, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:text target:target action:action];
    b.bezelStyle = NSBezelStyleRounded;
    b.frame = rect;
    [parent addSubview:b];
    return b;
}
NSWindow *Panel(NSString *role, CGFloat w, CGFloat h) {
    NSRect rect = NSMakeRect(0,0,w,h);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    win.releasedWhenClosed = NO;
    win.title = [@"TwinDesk " stringByAppendingString:role];
    win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    win.backgroundColor = RGB(0x121B27);
    win.contentView = [[Surface alloc] initWithFrame:rect];
    NSImageView *logo = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    logo.frame = NSMakeRect(22,17,52,52);
    [win.contentView addSubview:logo];
    Label(win.contentView, @"TwinDesk", NSMakeRect(83,20,200,30), 22, nil);
    Label(win.contentView, role.uppercaseString, NSMakeRect(84,48,170,20), 11, Mint());
    [win center];
    return win;
}
void Later(double delay, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay*NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}
void InstallMenu(NSString *name) {
    NSMenu *menu = [NSMenu new];
    NSMenuItem *app = [menu addItemWithTitle:name action:nil keyEquivalent:@""];
    app.submenu = [[NSMenu alloc] initWithTitle:name];
    [app.submenu addItemWithTitle:[@"Hide " stringByAppendingString:name] action:@selector(hide:) keyEquivalent:@"h"];
    [app.submenu addItemWithTitle:[@"Quit " stringByAppendingString:name] action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenuItem *edit = [menu addItemWithTitle:@"Edit" action:nil keyEquivalent:@""];
    edit.submenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit.submenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit.submenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit.submenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit.submenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu = menu;
}
