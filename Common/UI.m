#import "UI.h"

NSColor *Mint(void) { return NSColor.systemGreenColor; }
NSColor *Subtle(void) { return NSColor.secondaryLabelColor; }

@interface Surface : NSView @end
@implementation Surface
- (BOOL)isFlipped { return YES; }
@end

@interface TDCard : Surface @end
@implementation TDCard
- (void)drawRect:(NSRect)dirty {
    [[NSColor.labelColor colorWithAlphaComponent:0.055] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:11 yRadius:11] fill];
}
@end

NSView *Card(NSView *parent, NSRect rect) {
    NSView *v=[[TDCard alloc] initWithFrame:rect];
    [parent addSubview:v]; return v;
}
void TDRule(NSView *parent, CGFloat top) {
    NSBox *line=[[NSBox alloc] initWithFrame:NSMakeRect(12,top,parent.bounds.size.width-24,1)];
    line.boxType=NSBoxSeparator; [parent addSubview:line];
}
NSTextField *Label(NSView *parent, NSString *text, NSRect rect, CGFloat size, NSColor *color) {
    NSTextField *v = [NSTextField wrappingLabelWithString:text];
    v.frame=rect;
    v.textColor=color ?: NSColor.labelColor;
    v.font=[NSFont systemFontOfSize:size weight:size>=16?NSFontWeightSemibold:NSFontWeightRegular];
    [parent addSubview:v]; return v;
}
NSTextField *Field(NSView *parent, NSString *placeholder, NSRect rect) {
    NSTextField *field=[[NSTextField alloc] initWithFrame:rect];
    field.placeholderString=placeholder;
    field.bezelStyle=NSTextFieldRoundedBezel;
    field.font=[NSFont systemFontOfSize:13];
    field.usesSingleLineMode=YES;
    [parent addSubview:field]; return field;
}
NSButton *Action(NSView *parent, NSString *text, NSRect rect, id target, SEL action) {
    NSButton *b=[NSButton buttonWithTitle:text target:target action:action];
    b.bezelStyle=NSBezelStyleRounded; b.frame=rect; [parent addSubview:b]; return b;
}

void Later(double delay, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay*NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

static NSImage *DisplayGlyph(BOOL active) {
    if (@available(macOS 11.0,*)) {
        NSImage *symbol=[NSImage imageWithSystemSymbolName:active?@"rectangle.on.rectangle.fill":@"rectangle.on.rectangle" accessibilityDescription:nil];
        if (symbol) return symbol;
    }
    // Catalina predates SF Symbols. Draw the same two screens as a template.
    NSImage *image=[NSImage imageWithSize:NSMakeSize(20,17) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        [NSColor.blackColor set];
        NSBezierPath *back=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1,5,14,11) xRadius:2 yRadius:2];
        back.lineWidth=1.5; [back stroke];
        NSRectFillUsingOperation(NSMakeRect(4,0,16,13),NSCompositingOperationClear);
        NSBezierPath *front=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(6,1,13,10) xRadius:2 yRadius:2];
        front.lineWidth=1.5; if (active) [front fill]; else [front stroke]; return YES;
    }];
    image.template=YES; return image;
}

static NSButton *GlyphButton(NSView *parent, NSString *symbol, NSString *fallback, NSString *name, CGFloat x, id target, SEL action) {
    NSButton *b=Action(parent,fallback,NSMakeRect(x,10,32,30),target,action);
    b.bordered=NO; b.contentTintColor=NSColor.labelColor; b.toolTip=name; b.accessibilityLabel=name;
    b.font=[NSFont systemFontOfSize:18];
    if (@available(macOS 11.0,*)) {
        NSImage *img=[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:name];
        if (img) { b.image=img; b.imagePosition=NSImageOnly; }
    }
    return b;
}

#import "Placement.h"
#import "Link.h"
#import "../Receiver/PairClient.h"

@interface TDMenuPanel : NSPanel <NSTextFieldDelegate, NSMenuDelegate>
@property(strong) NSStatusItem *item;
@property(strong) NSArray<NSView *> *pages;
@property(copy) NSString *role;
@property(weak) id<TDMenuOwner> owner;
@property(strong) NSMenu *connectMenu;
@property(strong) NSMenuItem *disconnect;
@property(strong) TDDiscovery *discovery;
@property(copy) NSArray<TDNearby *> *nearby;
@property(copy) NSString *browseError;
@property BOOL canAdd;
@property(strong) TDPlacement *placement;
@property(strong) NSButton *confirm,*next;
@property(strong) NSTextField *entry,*machine,*instruction;
@property(strong) TDPairClient *client;
@property(copy) void (^apply)(NSInteger,BOOL);
@property(copy) void (^paired)(NSString *,NSString *);
@property(strong) TDNearby *selected;
@property(copy) NSString *manual;
@property NSUInteger generation;
@end
@implementation TDMenuPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)positionBelowItem {
    NSWindow *bar=_item.button.window;
    NSScreen *screen=bar.screen ?: NSScreen.mainScreen;
    NSRect safe=screen.visibleFrame;
    CGFloat x=bar?NSMidX(bar.frame)-NSWidth(self.frame)/2:NSMaxX(safe)-NSWidth(self.frame)-8;
    CGFloat y=bar?MIN(NSMinY(bar.frame),NSMaxY(safe)):NSMaxY(safe);
    x=MAX(NSMinX(safe)+6,MIN(x,NSMaxX(safe)-NSWidth(self.frame)-6));
    [self setFrameTopLeftPoint:NSMakePoint(round(x),round(y-5))];
}
- (void)makeKeyAndOrderFront:(id)sender {
    [self positionBelowItem];
    [NSApp activateIgnoringOtherApps:YES];
    [super makeKeyAndOrderFront:sender];
    if (!_pages[2].hidden && !_placement.locked) [self makeFirstResponder:_placement];
    if (!_pages[3].hidden && _entry.enabled) [self makeFirstResponder:_entry];
}
- (void)resetPrompt {
    _generation++;
    [_client cancel]; _client=nil;
    _entry.stringValue=@""; _paired=nil; _selected=nil; _manual=nil; _apply=nil;
}
- (void)orderOut:(id)sender {
    [self resetPrompt];
    [super orderOut:sender];
}
- (void)resignKeyWindow {
    [super resignKeyWindow];
    dispatch_async(dispatch_get_main_queue(),^{
        if (!self.keyWindow && self.visible && !self.attachedSheet) [self orderOut:nil];
    });
}
- (void)cancelOperation:(id)sender {
    if (!self.attachedSheet) [self orderOut:nil];
}
- (void)menuWillOpen:(NSMenu *)menu {
    if (menu!=self.item.menu) return;
    if (self.attachedSheet) { [menu cancelTracking]; [self makeKeyAndOrderFront:nil]; return; }
    if (self.visible) [self orderOut:nil];
}
- (void)refreshMachines {
    NSMenu *menu=_connectMenu;
    [menu removeAllItems];
    BOOL host=[_role isEqual:@"Host"];
    if (_canAdd) {
        for (TDNearby *machine in _nearby) {
            NSMenuItem *entry=[menu addItemWithTitle:machine.name action:@selector(selectMachine:) keyEquivalent:@""];
            entry.target=_owner; entry.representedObject=machine;
        }
    }
    if (!menu.numberOfItems) {
        NSString *message=_canAdd ? (_browseError ?: (host?@"No iMacs available":@"No MacBooks available")) :
            (host?@"All displays in use":@"Connected");
        [menu addItemWithTitle:message action:nil keyEquivalent:@""].enabled=NO;
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSString *title=host ? (_disconnect.enabled ? @"Show Pairing Code" : @"Pair from iMac…") : @"Show This iMac’s Code";
    [menu addItemWithTitle:title action:@selector(pairByCode:) keyEquivalent:@""].target=_owner;
    if (!host && _canAdd) [menu addItemWithTitle:@"Enter MacBook Code…" action:@selector(selectMachine:) keyEquivalent:@""].target=_owner;
}
- (void)setupMenu {
    NSMenu *menu=[NSMenu new]; menu.autoenablesItems=NO; menu.delegate=self;
    _connectMenu=[[NSMenu alloc] initWithTitle:@"Connect"]; _connectMenu.autoenablesItems=NO;
    [menu addItemWithTitle:@"Connect" action:nil keyEquivalent:@""].submenu=_connectMenu;
    [menu addItemWithTitle:@"Display Location…" action:@selector(showLocation:) keyEquivalent:@""].target=_owner;
    _disconnect=[menu addItemWithTitle:@"Disconnect" action:@selector(disconnectMenu:) keyEquivalent:@""];
    _disconnect.target=_owner; _disconnect.enabled=NO;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Check for Updates…" action:@selector(checkForUpdates:) keyEquivalent:@""].target=_owner;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit" action:@selector(quit:) keyEquivalent:@"q"].target=self;
    self.item.menu=menu;
    _canAdd=YES;
    [self refreshMachines];
    _discovery=[TDDiscovery new];
    __weak TDMenuPanel *weak=self;
    [_discovery browseReceivers:[_role isEqual:@"Host"] changed:^(NSArray<TDNearby *> *machines, NSString *error){
        TDMenuPanel *panel=weak;
        panel.nearby=machines; panel.browseError=error; [panel refreshMachines];
    }];
}
- (void)details:(id)sender {
    if ([_owner respondsToSelector:@selector(refreshAddress)]) [_owner refreshAddress];
    TDSelectPage(self,1);
}
- (void)back:(id)sender { TDSelectPage(self,_apply?2:0); }
- (void)quit:(id)sender { [NSApp terminate:nil]; }
- (void)confirmPosition:(id)sender {
    void (^apply)(NSInteger,BOOL)=_apply;
    _apply=nil;
    [self orderOut:nil];
    if (apply) apply(_placement.side,_placement.both);
}
- (void)controlTextDidChange:(NSNotification *)note {
    NSUInteger generation=++_generation;
    _next.enabled=TDDigits(_entry.stringValue)!=nil;
    if (!_next.enabled) return;
    Later(.12,^{
        if (generation==self.generation && self.visible && !self.pages[3].hidden && !self.attachedSheet) [self verify:nil];
    });
}
- (void)verify:(id)sender {
    NSString *digits=TDDigits(_entry.stringValue);
    if (!digits || !_paired || _client || self.attachedSheet || self.pages[3].hidden) return;
    NSUInteger generation=++_generation;
    _next.enabled=NO; _entry.enabled=NO;
    _instruction.stringValue=@"Checking code…";
    _client=[TDPairClient new];
    __weak TDMenuPanel *weak=self;
    void (^done)(NSString *,NSString *)=^(NSString *address, NSString *secret){
        TDMenuPanel *panel=weak;
        if (!panel || panel.generation!=generation) return;
        panel.client=nil;
        if (address.length && TDNormalize(secret)) {
            void (^paired)(NSString *,NSString *)=panel.paired;
            [panel resetPrompt];
            if (paired) paired(address,secret);
        } else {
            panel.instruction.stringValue=@"No match. Check the code and try again.";
            panel.entry.enabled=YES; panel.entry.stringValue=@"";
            [panel makeFirstResponder:panel.entry];
        }
    };
    if (_selected) [_client startWithCode:digits endpoint:_selected.endpoint done:done];
    else [_client startWithCode:digits address:_manual done:done];
}
- (void)licenses:(id)sender {
    NSAlert *a=[NSAlert new]; a.messageText=@"Mbed TLS";
    NSScrollView *view=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,440,280)];
    view.hasVerticalScroller=YES;
    NSTextView *text=[[NSTextView alloc] initWithFrame:NSMakeRect(0,0,418,280)];
    text.editable=NO; text.font=[NSFont systemFontOfSize:12];
    text.string=[NSBundle.mainBundle objectForInfoDictionaryKey:@"TDMbedTLSLicense"] ?: @"";
    view.documentView=text; a.accessoryView=view;
    [a addButtonWithTitle:@"Done"]; [a beginSheetModalForWindow:self completionHandler:nil];
}
- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if ((e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask)==NSEventModifierFlagCommand) {
        NSString *key=e.charactersIgnoringModifiers;
        if ([key isEqualToString:@"q"]) { [self quit:nil]; return YES; }
        if ([key isEqualToString:@"w"]) { [self orderOut:nil]; return YES; }
        if ([key isEqualToString:@","] && _pages[3].hidden) { [self details:nil]; return YES; }
        NSString *selector=@{@"a":@"selectAll:",@"x":@"cut:",@"c":@"copy:",@"v":@"paste:",@"z":@"undo:"}[key];
        if (selector) return [NSApp sendAction:NSSelectorFromString(selector) to:nil from:self];
    }
    return [super performKeyEquivalent:e];
}
@end
void TDSetConnected(NSWindow *window,BOOL connected) {
    TDMenuPanel *panel=(TDMenuPanel *)window;
    panel.item.button.image=DisplayGlyph(connected);
    NSString *title=[NSString stringWithFormat:@"TwinDesk %@%@",panel.role,connected?@" • Active":@""];
    panel.item.button.accessibilityLabel=title; panel.item.button.toolTip=title;
}
NSView *TDPage(NSWindow *window,NSInteger index) { return ((TDMenuPanel *)window).pages[index]; }
void TDSelectPage(NSWindow *window,NSInteger index) {
    TDMenuPanel *panel=(TDMenuPanel *)window;
    [window makeFirstResponder:nil];
    for (NSView *page in panel.pages) page.hidden=page!=panel.pages[index];
    [window setContentSize:panel.pages[index].frame.size];
    [panel positionBelowItem];
    if (index==2 && !panel.placement.locked) [window makeFirstResponder:panel.placement];
    if (index==3 && panel.entry.enabled) [window makeFirstResponder:panel.entry];
}

NSWindow *Panel(NSString *role,id owner) {
    const CGFloat w=324,h=196;
    TDMenuPanel *panel=[[TDMenuPanel alloc] initWithContentRect:NSMakeRect(0,0,w,h)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    panel.role=role; panel.title=[@"TwinDesk " stringByAppendingString:role];
    panel.releasedWhenClosed=NO; panel.hidesOnDeactivate=NO; panel.floatingPanel=YES;
    panel.level=NSFloatingWindowLevel; panel.opaque=NO; panel.backgroundColor=NSColor.clearColor; panel.hasShadow=YES;
    panel.collectionBehavior=NSWindowCollectionBehaviorMoveToActiveSpace|NSWindowCollectionBehaviorFullScreenAuxiliary;
    panel.item=[NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    panel.owner=owner; [panel setupMenu];
    TDSetConnected(panel,NO);
    NSVisualEffectView *glass=[[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,0,w,h)];
    glass.material=NSVisualEffectMaterialPopover; glass.blendingMode=NSVisualEffectBlendingModeBehindWindow;
    glass.state=NSVisualEffectStateActive; glass.wantsLayer=YES;
    glass.layer.cornerRadius=17; glass.layer.masksToBounds=YES;
    glass.layer.borderWidth=.5; glass.layer.borderColor=[NSColor colorWithWhite:.65 alpha:.38].CGColor;
    panel.contentView=glass;
    Surface *main=[[Surface alloc] initWithFrame:NSMakeRect(0,0,w,h)];
    Surface *settings=[[Surface alloc] initWithFrame:NSMakeRect(0,0,w,[role isEqual:@"Host"]?312:266)];
    Surface *position=[[Surface alloc] initWithFrame:NSMakeRect(0,0,w,228)];
    Surface *prompt=[[Surface alloc] initWithFrame:NSMakeRect(0,0,w,196)];
    panel.pages=@[main,settings,position,prompt];
    for (NSView *page in panel.pages) [glass addSubview:page];
    NSView *icon=[[NSView alloc] initWithFrame:NSMakeRect(16,14,24,24)];
    icon.wantsLayer=YES; icon.layer.backgroundColor=NSColor.systemBlueColor.CGColor; icon.layer.cornerRadius=6;
    NSImageView *glyph=[NSImageView imageViewWithImage:DisplayGlyph(NO)];
    glyph.frame=NSMakeRect(3,3,18,18); glyph.imageScaling=NSImageScaleProportionallyUpOrDown;
    glyph.contentTintColor=NSColor.whiteColor; [icon addSubview:glyph]; [main addSubview:icon];
    NSTextField *name=Label(main,@"TwinDesk",NSMakeRect(48,16,80,21),14,nil);
    name.font=[NSFont boldSystemFontOfSize:14];
    Label(main,role,NSMakeRect(123,17,127,20),13,Subtle());
    GlyphButton(main,@"gearshape",@"⚙",@"Settings",w-44,panel,@selector(details:));
    TDRule(main,143);
    Action(main,@"Done",NSMakeRect(11,151,80,33),panel,@selector(cancelOperation:));
    Label(position,@"Display Location",NSMakeRect(17,15,232,23),16,nil);
    GlyphButton(position,@"gearshape",@"⚙",@"Settings",w-44,panel,@selector(details:));
    panel.placement=[[TDPlacement alloc] initWithFrame:NSMakeRect(14,46,296,121)];
    [position addSubview:panel.placement];
    TDRule(position,174);
    Action(position,@"Cancel",NSMakeRect(10,182,88,33),panel,@selector(cancelOperation:));
    panel.confirm=Action(position,@"Connect",NSMakeRect(147,182,166,33),panel,@selector(confirmPosition:));
    panel.confirm.keyEquivalent=@"\r";
    panel.machine=Label(prompt,@"",NSMakeRect(17,16,290,24),16,nil);
    panel.machine.lineBreakMode=NSLineBreakByTruncatingMiddle; panel.machine.maximumNumberOfLines=1;
    panel.entry=Field(prompt,@"– – –   – – –",NSMakeRect(18,50,288,46));
    panel.entry.font=[NSFont monospacedDigitSystemFontOfSize:25 weight:NSFontWeightMedium];
    panel.entry.alignment=NSTextAlignmentCenter; panel.entry.accessibilityLabel=@"Six-digit code";
    panel.entry.delegate=panel;
    panel.instruction=Label(prompt,@"",NSMakeRect(18,110,289,24),12,Subtle());
    TDRule(prompt,143);
    Action(prompt,@"Cancel",NSMakeRect(10,151,88,33),panel,@selector(cancelOperation:));
    panel.next=Action(prompt,@"Continue",NSMakeRect(184,151,129,33),panel,@selector(verify:));
    panel.next.keyEquivalent=@"\r";
    GlyphButton(settings,@"chevron.left",@"‹",@"Back",8,panel,@selector(back:));
    Label(settings,@"Settings",NSMakeRect(43,15,167,23),16,nil);
    NSString *version=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
    Label(settings,version,NSMakeRect(212,18,93,19),12,Subtle()).alignment=NSTextAlignmentRight;
    CGFloat end=NSHeight(settings.frame);
    TDRule(settings,end-54);
    NSButton *license=Action(settings,@"Licences…",NSMakeRect(10,end-42,86,30),panel,@selector(licenses:));
    license.bordered=NO;
    Action(settings,@"Done",NSMakeRect(216,end-43,97,33),panel,@selector(back:));
    TDSelectPage(panel,0);
    return panel;
}

// Keep the menu compact, but expand to fit a longer permissions or network error.
@interface TDMessage : NSTextField @end
@implementation TDMessage
- (void)setStringValue:(NSString *)value {
    [super setStringValue:value];
    NSView *page=self.superview;
    if (!page || !self.font) return;
    CGFloat textHeight=ceil([self.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(self.frame),1000)].height);
    CGFloat extra=MAX(0,textHeight-30);
    CGFloat delta=196+extra-NSHeight(page.frame);
    if (delta) {
        [page setFrameSize:NSMakeSize(324,196+extra)];
        for (NSView *v in page.subviews) {
            if (NSMinY(v.frame)>=143 && v!=self) [v setFrameOrigin:NSMakePoint(NSMinX(v.frame),NSMinY(v.frame)+delta)];
        }
        if (!page.hidden && self.window) TDSelectPage(self.window,0);
    }
    self.frame=NSMakeRect(17,textHeight>20 ? 106 : 113,290,34+extra);
}
@end
NSTextField *TDStatusLabel(NSView *parent) {
    TDMessage *v=[[TDMessage alloc] initWithFrame:NSMakeRect(17,113,290,34)];
    v.editable=NO; v.bordered=NO; v.drawsBackground=NO; v.cell.wraps=YES;
    v.textColor=Subtle(); v.font=[NSFont systemFontOfSize:12];
    [parent addSubview:v]; return v;
}

void TDMenuState(NSWindow *window,BOOL active,BOOL canAdd) {
    TDMenuPanel *panel=(TDMenuPanel *)window;
    panel.disconnect.enabled=active; panel.canAdd=canAdd;
    TDSetConnected(panel,active);
    [panel refreshMachines];
}
void TDOpenMenu(NSWindow *window,BOOL machines) {
    TDMenuPanel *panel=(TDMenuPanel *)window;
    if (panel.attachedSheet) { [panel makeKeyAndOrderFront:nil]; return; }
    [panel orderOut:nil];
    NSStatusBarButton *button=panel.item.button;
    if (machines) {
        NSPoint point=[button.window convertPointToScreen:NSMakePoint(0,0)];
        [panel.connectMenu popUpMenuPositioningItem:nil atLocation:point inView:nil];
    }
    else [button performClick:nil];
}
void TDPresent(NSWindow *window,NSInteger page) {
    if (window.attachedSheet) { [window makeKeyAndOrderFront:nil]; return; }
    TDMenuPanel *panel=(TDMenuPanel *)window;
    [panel resetPrompt];
    TDSelectPage(window,page); [window makeKeyAndOrderFront:nil];
}
void TDChooseLocation(NSWindow *window,NSInteger side,BOOL both,BOOL allowsBoth,BOOL locked,
                      NSString *action,void (^apply)(NSInteger side,BOOL both)) {
    TDMenuPanel *p=(TDMenuPanel *)window;
    if (p.attachedSheet) return;
    [p resetPrompt]; p.apply=apply;
    p.placement.allowsBoth=allowsBoth; p.placement.locked=locked; p.placement.both=both; p.placement.side=side;
    p.confirm.title=action;
    TDSelectPage(window,2); [window makeKeyAndOrderFront:nil];
}
void TDAuthenticate(NSWindow *window,TDNearby *machine,NSString *manual,void (^paired)(NSString *,NSString *)) {
    TDMenuPanel *p=(TDMenuPanel *)window;
    if (p.attachedSheet) return;
    [p resetPrompt];
    p.selected=machine; p.manual=manual; p.paired=paired;
    p.machine.stringValue=machine.name ?: @"Connect to a MacBook";
    p.machine.toolTip=p.machine.stringValue;
    p.entry.enabled=YES; p.next.enabled=NO;
    p.instruction.stringValue=[p.role isEqual:@"Host"] ? @"Enter the six digits shown on the iMac." : @"Enter the six digits shown on the MacBook.";
    TDSelectPage(window,3); [window makeKeyAndOrderFront:nil];
}
