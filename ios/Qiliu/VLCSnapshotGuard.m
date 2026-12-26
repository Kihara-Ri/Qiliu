#import "VLCSnapshotGuard.h"
// Avoid requiring the optional VLC framework in native-only builds.
@protocol QiliuSnapshotPlayer
- (void)saveVideoSnapshotAt:(NSString *)path withWidth:(int)width andHeight:(int)height;
@end

BOOL QiliuTryVideoSnapshot(id player, NSString *path, int width, int height) {
    if (![player respondsToSelector:@selector(saveVideoSnapshotAt:withWidth:andHeight:)]) {
        return NO;
    }
    @try {
        [(id<QiliuSnapshotPlayer>)player saveVideoSnapshotAt:path withWidth:width andHeight:height];
        return YES;
    } @catch (NSException *exception) {
        // No media path, exception text, or image is logged.
        return NO;
    }
}
