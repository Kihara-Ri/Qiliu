#import <Foundation/Foundation.h>
#import "VLCSnapshotGuard.h"
@interface Fake : NSObject
@property BOOL fail;
@end
@implementation Fake
- (void)saveVideoSnapshotAt:(NSString *)path withWidth:(int)width andHeight:(int)height {
    if (self.fail) [NSException raise:@"TestVoutGone" format:@"test"];
}
@end
int main(void) { @autoreleasepool {
    Fake *f = [Fake new];
    if (!QiliuTryVideoSnapshot(f, @"/tmp/fixture", 64, 0)) return 1;
    f.fail = YES;
    if (QiliuTryVideoSnapshot(f, @"/tmp/fixture", 64, 0)) return 2;
    if (QiliuTryVideoSnapshot([NSObject new], @"/tmp/fixture", 64, 0)) return 3;
    NSLog(@"snapshot success, exception, missing selector: 3 passed");
} return 0; }
