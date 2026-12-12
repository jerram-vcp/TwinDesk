#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Call on main, once the user approves the update. sha256 and version must
/// come from a trusted manifest. Failures return on main. The current process
/// stays open until the verified new app reports that it has finished launching.
void TDInstallUpdate(NSData *zip, NSString *sha256, NSString *version,
                     void (^failed)(NSString *message));

NS_ASSUME_NONNULL_END
