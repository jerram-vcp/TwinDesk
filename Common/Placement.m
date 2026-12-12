#import "Placement.h"

@interface TDPlacementPosition : NSAccessibilityElement
@property(nonatomic,weak) TDPlacement *picker;
@property(nonatomic) NSInteger position;
@end
@implementation TDPlacementPosition
- (BOOL)accessibilityPerformPress {
    if (_picker.locked) return NO;
    _picker.side=_position;
    return YES;
}
- (BOOL)isAccessibilityEnabled { return !_picker.locked; }
- (id)accessibilityValue {
    return _picker.side==_position?@"Selected":(_picker.both?@"Additional display":@"Not selected");
}
- (NSRect)accessibilityFrame {
    NSRect rect=NSMakeRect(_position==1?4:200,4,92,85);
    rect.origin.x+=(_picker.bounds.size.width-296)/2;
    return [_picker.window convertRectToScreen:[_picker convertRect:rect toView:nil]];
}
@end

@interface TDPlacement ()
@property(nonatomic,strong) NSButton *two;
@property(nonatomic,strong) TDPlacementPosition *leftPosition, *rightPosition;
@end
@implementation TDPlacement
- (instancetype)initWithFrame:(NSRect)frame {
    self=[super initWithFrame:frame];
    if (!self) return nil;
    _side=2;
    _two=[NSButton checkboxWithTitle:@"Use two iMacs" target:self action:@selector(toggleBoth:)];
    _two.font=[NSFont systemFontOfSize:11];
    [self addSubview:_two];
    _leftPosition=[TDPlacementPosition new]; _leftPosition.picker=self; _leftPosition.position=1;
    _leftPosition.accessibilityRole=NSAccessibilityButtonRole;
    _leftPosition.accessibilityLabel=@"Place iMac to the left of the MacBook";
    _leftPosition.accessibilityParent=self;
    _rightPosition=[TDPlacementPosition new]; _rightPosition.picker=self; _rightPosition.position=2;
    _rightPosition.accessibilityRole=NSAccessibilityButtonRole;
    _rightPosition.accessibilityLabel=@"Place iMac to the right of the MacBook";
    _rightPosition.accessibilityParent=self;
    self.accessibilityElement=YES;
    self.accessibilityRole=NSAccessibilityGroupRole;
    self.accessibilityLabel=@"iMac arrangement";
    self.toolTip=@"Choose which side of the MacBook your iMac sits on.";
    [self updatePresentation];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (NSSize)intrinsicContentSize { return NSMakeSize(296,121); }
- (NSArray *)accessibilityChildren {
    return _allowsBoth?@[_leftPosition,_rightPosition,_two]:@[_leftPosition,_rightPosition];
}
- (BOOL)acceptsFirstResponder { return !_locked; }
- (void)setSide:(NSInteger)side { _side=side==1?1:2; [self updatePresentation]; }
- (void)setBoth:(BOOL)both { _both=both; [self updatePresentation]; }
- (void)setAllowsBoth:(BOOL)allowsBoth { _allowsBoth=allowsBoth; [self updatePresentation]; }
- (void)setLocked:(BOOL)locked { _locked=locked; [self updatePresentation]; }
- (void)updatePresentation {
    _two.hidden=!_allowsBoth;
    _two.enabled=!_locked;
    _two.state=_both?NSControlStateValueOn:NSControlStateValueOff;
    self.accessibilityValue=_both?(_side==1?@"Two iMacs, first on the left":@"Two iMacs, first on the right"):
        (_side==1?@"Left of the MacBook":@"Right of the MacBook");
    self.accessibilityHelp=@"Use the left and right arrow keys to choose a position.";
    self.needsDisplay=YES;
    self.needsLayout=YES;
    NSAccessibilityPostNotification(self,NSAccessibilityValueChangedNotification);
}
- (void)layout {
    [super layout];
    _two.frame=NSMakeRect(98,96,180,22);
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; self.needsDisplay=YES; }
- (void)toggleBoth:(id)sender { if (!_locked) self.both=_two.state==NSControlStateValueOn; }
- (void)mouseDown:(NSEvent *)event {
    if (_locked) return;
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    point.x-=(self.bounds.size.width-296)/2;
    if (NSPointInRect(point,NSMakeRect(4,4,92,85))) self.side=1;
    else if (NSPointInRect(point,NSMakeRect(200,4,92,85))) self.side=2;
    [self.window makeFirstResponder:self];
}
- (void)keyDown:(NSEvent *)event {
    if (_locked) return;
    if (event.keyCode==123) self.side=1;
    else if (event.keyCode==124) self.side=2;
    else if (event.keyCode==49 && _allowsBoth) self.both=!_both;
    else [super keyDown:event];
}
- (BOOL)accessibilityPerformIncrement { if (_locked) return NO; self.side=2; return YES; }
- (BOOL)accessibilityPerformDecrement { if (_locked) return NO; self.side=1; return YES; }
- (void)screen:(NSRect)rect laptop:(BOOL)laptop selected:(BOOL)selected secondary:(BOOL)secondary {
    BOOL active=selected || secondary || laptop;
    if (selected) {
        NSBezierPath *ring=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect,-3,-3) xRadius:7 yRadius:7];
        [[NSColor.controlAccentColor colorWithAlphaComponent:_locked?0.45:0.85] setStroke];
        ring.lineWidth=2; [ring stroke];
    }
    NSBezierPath *body=[NSBezierPath bezierPathWithRoundedRect:rect xRadius:laptop?4:5 yRadius:laptop?4:5];
    [[NSColor colorWithCalibratedWhite:0.14 alpha:1] setFill]; [body fill];
    [[NSColor.separatorColor colorWithAlphaComponent:0.65] setStroke]; body.lineWidth=0.8; [body stroke];
    NSRect display=NSInsetRect(rect,3,3);
    if (!laptop) display.size.height-=5;
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:display xRadius:2 yRadius:2] addClip];
    if (active) {
        CGFloat opacity=secondary?0.42:(_locked?0.72:1);
        NSGradient *gradient=[[NSGradient alloc] initWithColors:@[
            [[NSColor colorWithCalibratedRed:0.20 green:0.16 blue:0.62 alpha:1] colorWithAlphaComponent:opacity],
            [[NSColor colorWithCalibratedRed:0.34 green:0.41 blue:0.97 alpha:1] colorWithAlphaComponent:opacity],
            [[NSColor colorWithCalibratedRed:0.36 green:0.78 blue:0.98 alpha:1] colorWithAlphaComponent:opacity]]];
        [gradient drawInRect:display angle:28];
        NSBezierPath *wave=[NSBezierPath bezierPath];
        [wave moveToPoint:NSMakePoint(NSMinX(display)-5,NSMaxY(display))];
        [wave curveToPoint:NSMakePoint(NSMaxX(display)+5,NSMinY(display)+6)
            controlPoint1:NSMakePoint(NSMidX(display)-8,NSMinY(display)-15)
            controlPoint2:NSMakePoint(NSMidX(display)+12,NSMaxY(display)+5)];
        [wave lineToPoint:NSMakePoint(NSMaxX(display)+5,NSMaxY(display)+5)];
        [wave closePath];
        [[NSColor colorWithCalibratedRed:0.63 green:0.74 blue:1 alpha:secondary?0.16:0.34] setFill]; [wave fill];
    } else {
        NSGradient *gradient=[[NSGradient alloc] initWithStartingColor:NSColor.tertiaryLabelColor endingColor:NSColor.quaternaryLabelColor];
        [gradient drawInRect:display angle:90];
    }
    [NSGraphicsContext restoreGraphicsState];
    if (laptop) {
        NSBezierPath *base=[NSBezierPath bezierPath];
        [base moveToPoint:NSMakePoint(NSMinX(rect)-5,NSMaxY(rect)+1)];
        [base lineToPoint:NSMakePoint(NSMaxX(rect)+5,NSMaxY(rect)+1)];
        [base lineToPoint:NSMakePoint(NSMaxX(rect)+2,NSMaxY(rect)+4)];
        [base lineToPoint:NSMakePoint(NSMinX(rect)-2,NSMaxY(rect)+4)];
        [base closePath];
        [NSColor.tertiaryLabelColor setFill]; [base fill];
    } else {
        [NSColor.tertiaryLabelColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMidX(rect)-3,NSMaxY(rect),6,8) xRadius:1 yRadius:1] fill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMidX(rect)-13,NSMaxY(rect)+7,26,3) xRadius:1.5 yRadius:1.5] fill];
    }
}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    CGFloat dx=(self.bounds.size.width-296)/2;
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform=[NSAffineTransform transform]; [transform translateXBy:dx yBy:0]; [transform concat];
    [self screen:NSMakeRect(13,12,75,47) laptop:NO selected:_side==1 secondary:_both && _side!=1];
    [self screen:NSMakeRect(117,24,62,39) laptop:YES selected:NO secondary:NO];
    [self screen:NSMakeRect(208,12,75,47) laptop:NO selected:_side==2 secondary:_both && _side!=2];
    NSArray *titles=@[@"Left",@"MacBook",@"Right"];
    CGFloat centers[]={50.5,148,245.5};
    for (NSUInteger i=0;i<3;i++) {
        BOOL selected=(i==0 && _side==1)||(i==2 && _side==2);
        NSDictionary *attributes=@{NSFontAttributeName:[NSFont systemFontOfSize:10 weight:selected?NSFontWeightSemibold:NSFontWeightRegular],
            NSForegroundColorAttributeName:selected?NSColor.labelColor:NSColor.secondaryLabelColor};
        NSSize size=[titles[i] sizeWithAttributes:attributes];
        [titles[i] drawAtPoint:NSMakePoint(centers[i]-size.width/2,76) withAttributes:attributes];
    }
    [NSGraphicsContext restoreGraphicsState];
}
@end
