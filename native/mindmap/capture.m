// Test-only capture of this application's content view; never a screen/window capture.
#import <Cocoa/Cocoa.h>
#include <time.h>

uint64_t moxi_mm_thread_cpu_ns(void) {
    return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
}

static NSString *const MMTitle = @"Moxi · Mind map";
static NSWindow *ownWindow(void) {
    for (NSWindow *window in NSApp.windows) if ([window.title isEqualToString:MMTitle]) return window;
    return nil;
}
void moxi_mm_replay_display(void) { [NSApp updateWindows]; }

void moxi_mm_replay_resize(int width, int height) {
    [ownWindow() setContentSize:NSMakeSize(width, height)];
}

int moxi_mm_visible_window(void) {
    NSWindow *window = ownWindow();
    if (!window.screen) return 0;
    NSRect frame = window.frame, usable = window.screen.visibleFrame;
    return NSPointInRect(NSMakePoint(NSMidX(frame), NSMidY(frame)), usable)
        && NSPointInRect(NSMakePoint(NSMidX(frame), NSMaxY(frame) - 8), usable);
}
int moxi_mm_editor_line_count(void) {
    NSResponder *responder = ownWindow().firstResponder;
    if (![responder isKindOfClass:NSTextView.class]) return -1;
    NSTextView *editor = (NSTextView *)responder;
    NSLayoutManager *layout = editor.layoutManager;
    [layout ensureLayoutForTextContainer:editor.textContainer];
    NSUInteger glyph = 0;
    int lines = 0;
    while (glyph < layout.numberOfGlyphs) {
        NSRange range;
        [layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:&range];
        ++lines;
        glyph = NSMaxRange(range);
    }
    return lines;
}
int moxi_mm_capture(const char *path) {
    NSView *view=ownWindow().contentView;
    if (!view) return 0;
    [view layoutSubtreeIfNeeded]; [view displayIfNeeded];
    NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    if (!bitmap) return 0;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    return [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(path) atomically:YES];
}
// Modifier bits follow moxi.event for both keyboard and pointer replay.
static NSEventModifierFlags replayFlags(int modifiers) {
    NSEventModifierFlags flags = 0;
    if (modifiers & 1) flags |= NSEventModifierFlagShift;
    if (modifiers & 2) flags |= NSEventModifierFlagCommand;
    if (modifiers & 4) flags |= NSEventModifierFlagControl;
    if (modifiers & 8) flags |= NSEventModifierFlagOption;
    return flags;
}
int moxi_mm_native_key(int code, int modifiers) {
    NSWindow *window=ownWindow(); if (!window) return 0;
    unichar key=(unichar)code;
    NSString *text=[NSString stringWithCharacters:&key length:1];
    NSEvent *event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:replayFlags(modifiers) timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:0];
    // Replay the Edit menu action on this window even when another app
    // becomes key while the synthetic input sequence is in progress.
    if (modifiers == 2 && code == 'a' && [window.firstResponder isKindOfClass:NSTextView.class]) {
        [(NSTextView *)window.firstResponder selectAll:nil];
        return 1;
    }
    if ((modifiers & 2) && [window.firstResponder isKindOfClass:NSTextView.class]
        && [NSApp.mainMenu performKeyEquivalent:event]) return 1;
    [window.firstResponder keyDown:event];
    return 1;
}
enum { MOXI_REPLAY_DOWN, MOXI_REPLAY_DRAG, MOXI_REPLAY_UP };

// Deliver through AppKit's window hit-testing and first-mouse routing.
// Coordinates are content-view points, before conversion to window coordinates.
int moxi_mm_native_pointer(int kind, double x, double y, int count, int modifiers) {
    NSWindow *window = ownWindow();
    if (!window) return 0;
    NSEventType type;
    switch (kind) {
        case MOXI_REPLAY_DOWN: type = NSEventTypeLeftMouseDown; break;
        case MOXI_REPLAY_DRAG: type = NSEventTypeLeftMouseDragged; break;
        case MOXI_REPLAY_UP: type = NSEventTypeLeftMouseUp; break;
        default: return 0;
    }
    NSView *view = window.contentView;
    NSPoint location = [view convertPoint:NSMakePoint(x, y) toView:nil];
    NSEventModifierFlags flags = replayFlags(modifiers);
    NSEvent *event = [NSEvent mouseEventWithType:type location:location modifierFlags:flags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
        context:nil eventNumber:0 clickCount:count pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
    [NSApp sendEvent:event];
    return 1;
}

int moxi_mm_native_click(double x, double y) {
    return moxi_mm_native_pointer(MOXI_REPLAY_DOWN, x, y, 1, 0)
        && moxi_mm_native_pointer(MOXI_REPLAY_UP, x, y, 1, 0);
}
