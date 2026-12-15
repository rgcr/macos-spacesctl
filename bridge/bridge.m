// Adapted from Hammerspoon 2 HSSpacesPrivate.m; see LICENSE
#import "bridge.h"

@interface NSObject (DesktopMove)
- (instancetype)initWithWindows:(NSArray<NSNumber *> *)windows spaceID:(uint64_t)spaceID;
- (void)performWithWMBridgeDelegate;
@end

BOOL moveDesktopWindow(uint32_t windowID, uint64_t spaceID) {
    Class cls = NSClassFromString(@"SLSBridgedMoveWindowsToManagedSpaceOperation");
    if (!cls || ![cls instancesRespondToSelector:@selector(initWithWindows:spaceID:)] ||
        ![cls instancesRespondToSelector:@selector(performWithWMBridgeDelegate)]) {
        return NO;
    }
    id operation = [[cls alloc] initWithWindows:@[@(windowID)] spaceID:spaceID];
    if (!operation) return NO;
    [operation performWithWMBridgeDelegate];
    return YES;
}
