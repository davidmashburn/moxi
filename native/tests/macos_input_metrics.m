#import <Cocoa/Cocoa.h>
#import <mach/mach_time.h>
#include "moxi_replay_metrics.h"

#ifndef MOXI_METRIC_SELECTED_WINDOW
static NSWindow *moxi_metric_window(void) { return NSApp.keyWindow; }
#endif

double moxi_metric_uptime(void) { return NSProcessInfo.processInfo.systemUptime; }
void moxi_metric_capture_window(const char *dir, const char *file) {
    NSView *view = moxi_metric_window().contentView;
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![png writeToFile:[@(dir) stringByAppendingPathComponent:@(file)] atomically:YES]) exit(3);
}
void moxi_metric_edit(int index, const char *expected, const char *replacement, int keycode, int post_event) {
    NSWindow *window = moxi_metric_window();
    NSString *before = @(expected);
    NSTextView *editor = (NSTextView *)window.firstResponder;
    if (!window.visible || (post_event && !(window.occlusionState & NSWindowOcclusionStateVisible)) ||
        ![editor isKindOfClass:NSTextView.class] || !editor.isFieldEditor ||
        ![editor.string isEqualToString:before]) {
        fprintf(stderr, "Expected a visible window and focused text field %s (visible=%d key=%d responder=%s)\n",
            before.UTF8String, window.visible, window.keyWindow, NSStringFromClass(editor.class).UTF8String);
        exit(2);
    }
    [editor setSelectedRange:NSMakeRange(0, 1)];
    NSString *digit = @(replacement);
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    uint64_t ticks = mach_absolute_time();
    uint64_t ns = ticks * timebase.numer / timebase.denom;
    NSEvent *key = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:0 timestamp:(double)ns / 1e9 windowNumber:window.windowNumber
        context:nil characters:digit charactersIgnoringModifiers:digit isARepeat:NO
        keyCode:keycode];
    if (post_event) {
        [NSApp postEvent:key atStart:NO];
    } else {
        [editor keyDown:key];
    }
    fprintf(stderr, "NATIVE_EDIT index=%d input_ns=%llu scale=%.1f width=%.0f height=%.0f\n",
        index, (unsigned long long)ns, window.backingScaleFactor,
        window.contentView.bounds.size.width, window.contentView.bounds.size.height);
}
