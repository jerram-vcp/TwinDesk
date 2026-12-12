// Opt-in AppKit test. The selected peer is a test Receiver on an ephemeral port.
#import "UI.h"
#import "Placement.h"
#import "PairService.h"
#import "Link.h"
#import <assert.h>

@interface TDPairService (LocalTest)
- (void)startOnPort:(const char *)port status:(void (^)(BOOL))status;
@end
@interface MenuTest : NSObject <TDMenuOwner>
@property(strong) NSWindow *panel;
@property(strong) TDPairService *service;
@property(copy) NSString *digits,*secret,*preview;
@property BOOL finished;
@property NSUInteger selected;
@end
@implementation MenuTest
- (void)save:(NSString *)name {
    if (!_preview.length) return;
    NSView *view=_panel.contentView;
    [view layoutSubtreeIfNeeded]; [view displayIfNeeded];
    NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSData *data=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([data writeToFile:[_preview stringByAppendingPathComponent:name] atomically:YES]);
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _panel=Panel(@"Host",self);
    NSStatusItem *status=[_panel valueForKey:@"item"];
    assert(status.button.image && status.menu && NSApp.activationPolicy==NSApplicationActivationPolicyAccessory);
    NSArray *titles=[status.menu.itemArray valueForKey:@"title"];
    NSArray *expected=@[@"Connect",@"Display Location…",@"Disconnect",@"",@"Check for Updates…",@"",@"Quit"];
    assert([titles isEqual:expected]);
    assert(![status.menu itemAtIndex:2].enabled);
    TDMenuState(_panel,YES,NO);
    assert([status.menu itemAtIndex:2].enabled);
    TDMenuState(_panel,NO,YES);
    _digits=TDSixDigits(); _secret=TDNewCode();
    _service=[[TDPairService alloc] initReceiverWithCode:_digits secret:_secret];
    [_service startOnPort:"0" status:^(BOOL ready) { assert(ready); [self find]; }];
    Later(15,^{ if (!self.finished) { fputs("Menu test timed out.\n",stderr); exit(2); } });
}
- (void)find {
    NSMenu *menu=[_panel valueForKey:@"connectMenu"];
    NSInteger index=[menu indexOfItemWithTitle:_service.name];
    if (index<0) { Later(.08,^{ [self find]; }); return; }
    [menu performActionForItemAtIndex:index];
}
- (void)selectMachine:(NSMenuItem *)item {
    assert([item.title isEqual:_service.name]);
    TDNearby *peer=item.representedObject;
    assert(peer.endpoint && [peer.name isEqual:_service.name]);
    TDAuthenticate(_panel,peer,nil,^(NSString *address,NSString *secret){
        assert([secret isEqual:self.secret] && address.length);
        self.selected++;
        [self showLocation:nil];
    });
    Later(.25,^{
        assert(self.panel.visible && !TDPage(self.panel,3).hidden);
        NSTextField *entry=[self.panel valueForKey:@"entry"];
        NSTextView *editor=(NSTextView *)entry.currentEditor;
        assert(editor && self.panel.keyWindow);
        [editor insertText:[self.digits substringToIndex:5] replacementRange:NSMakeRange(NSNotFound,0)];
        Later(.2,^{
            assert(!self.selected && ![[self.panel valueForKey:@"next"] isEnabled]);
            [editor insertText:[self.digits substringFromIndex:5] replacementRange:NSMakeRange(NSNotFound,0)];
        });
    });
}
- (void)showLocation:(id)sender {
    TDChooseLocation(_panel,2,NO,YES,NO,@"Connect",^(NSInteger side,BOOL both){
        assert(side==1 && both && self.selected==1);
        [self.service stop];
        [self checkForUpdates:nil];
    });
    Later(.25,^{
        assert(self.panel.visible && !TDPage(self.panel,2).hidden);
        TDPlacement *layout=[self.panel valueForKey:@"placement"];
        assert(!layout.locked && layout.side==2 && !layout.both && layout.allowsBoth);
        self.panel.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
        [self save:@"Placement.png"];
        [layout accessibilityPerformDecrement];
        NSButton *checkbox=layout.subviews.firstObject;
        [checkbox performClick:nil];
        self.panel.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        [self save:@"Placement-dark.png"];
        [[self.panel valueForKey:@"confirm"] performClick:nil];
    });
}
- (void)checkForUpdates:(id)sender {
    assert(!_panel.visible);
    TDPresent(_panel,0);
    NSTextField *message=TDStatusLabel(TDPage(_panel,0));
    message.stringValue=@"If macOS reports a mirrored screen, use Arrange Screens and choose Extended Display. Keep the Host running while making changes.";
    assert(NSHeight(_panel.frame)>196);
    message.stringValue=@"Ready";
    assert(NSHeight(_panel.frame)==196);
    NSAlert *alert=[NSAlert new]; alert.messageText=@"TwinDesk";
    [alert beginSheetModalForWindow:_panel completionHandler:^(NSModalResponse result){
        [self.panel orderOut:nil];
        self.finished=YES;
        puts("Menu, local selection, six-digit field, verified pairing, screen selection, dismissal, status sizing and sheet passed.");
        [NSApp terminate:nil];
    }];
    Later(.35,^{ assert(self.panel.visible && self.panel.attachedSheet); [self.panel endSheet:alert.window]; });
}
- (void)pairByCode:(id)sender { abort(); }
- (void)disconnectMenu:(id)sender { abort(); }
@end
int main(int argc,char **argv) {
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) MenuTest *test=[MenuTest new];
        if (argc==2) test.preview=@(argv[1]);
        app.delegate=test;
        [app run];
    }
    return 0;
}
