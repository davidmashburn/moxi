// Replay AppKit callbacks and rendering without activating a window.
// Fail if an isolated test attempts to access the system clipboard.
#import <Cocoa/Cocoa.h>

@implementation NSApplication (MoxiOffscreenReplay)
- (void)moxi_skipActivation:(BOOL)flag {
    (void)flag;
    if (self.active || self.activationPolicy != NSApplicationActivationPolicyProhibited)
        abort();
}
@end

@implementation NSPasteboard (MoxiOffscreenReplay)
+ (NSPasteboard *)moxi_unexpectedClipboardAccess {
    abort();
}
@end

#define NSApplicationActivationPolicyRegular NSApplicationActivationPolicyProhibited
#define makeKeyAndOrderFront orderOut
#define activateIgnoringOtherApps moxi_skipActivation
#define generalPasteboard moxi_unexpectedClipboardAccess
#import "macos_window_replay.m"
