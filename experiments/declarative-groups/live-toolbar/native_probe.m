#import <Cocoa/Cocoa.h>
#include <stdint.h>

static NSWindow *toolbarWindow(void) {
    for (NSWindow *window in NSApp.windows) {
        if ([window.title hasPrefix:@"Moxi · live call-data"]) return window;
    }
    return nil;
}

/* These synthetic events enter AppKit's existing native event callbacks. */
int32_t moxi_toolbar_key(int32_t character) {
    NSWindow *window = toolbarWindow();
    if (!window) return 0;
    NSString *text = [NSString stringWithFormat:@"%C", (unichar)character];
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown
        location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
        context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:0];
    [window.contentView keyDown:event];
    return 1;
}

int32_t moxi_toolbar_click(float x, float y) {
    NSWindow *window = toolbarWindow();
    if (!window) return 0;
    NSPoint point = [window.contentView convertPoint:NSMakePoint(x, y) toView:nil];
    for (NSUInteger type = NSEventTypeLeftMouseDown; type <= NSEventTypeLeftMouseUp; type++) {
        NSEvent *event = [NSEvent mouseEventWithType:(NSEventType)type location:point
            modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
        if (type == NSEventTypeLeftMouseDown) [window.contentView mouseDown:event];
        else [window.contentView mouseUp:event];
    }
    return 1;
}

/* Capture the running window's actual content, not a scene reconstruction. */
int32_t moxi_toolbar_capture(const char *path) {
    NSView *view = toolbarWindow().contentView;
    if (!view) return 0;
    [view displayIfNeeded];
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    if (!bitmap) return 0;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES] ? 1 : 0;
}
