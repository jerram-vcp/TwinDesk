#import <AppKit/AppKit.h>
@interface TDPlacement : NSView
@property(nonatomic) NSInteger side; // 1=left 2=right
@property(nonatomic) BOOL both;
@property(nonatomic) BOOL allowsBoth;
@property(nonatomic) BOOL locked;
@end
