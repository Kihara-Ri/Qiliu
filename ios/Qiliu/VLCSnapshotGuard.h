#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// VLCKit raises an Objective-C exception when vout disappears during a
/// snapshot. Swift cannot catch it. Never let diagnostics terminate playback.
BOOL QiliuTryVideoSnapshot(id player, NSString *path, int width, int height);
NS_ASSUME_NONNULL_END
