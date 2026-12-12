#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "DisplayState.h"

NS_ASSUME_NONNULL_BEGIN
@interface VirtualDisplays : NSObject
@property(nonatomic, readonly) CGDirectDisplayID leftID;
@property(nonatomic, readonly) CGDirectDisplayID rightID;
- (BOOL)startWithSides:(int)sides error:(NSError **)error;
// Poll on main. A non-nil error is fatal. Otherwise keep the screens
// registered so the user can switch the selected screen to extended mode.
- (BOOL)advanceWithError:(NSError **)error;
- (NSString *)progressForSide:(int)side;
- (NSString *)setupHint;
- (BOOL)isIndependent:(CGDirectDisplayID)display;
- (void)stop;
@end
NS_ASSUME_NONNULL_END
