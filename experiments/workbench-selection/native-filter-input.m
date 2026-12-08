// Experiment-only input for the ordinary workbench event pump.
#import <Cocoa/Cocoa.h>
#import <mach/mach_time.h>

static double next;
static int edit;

int native_filter_step(void) {
    double now = NSProcessInfo.processInfo.systemUptime;
    if (!next) next = now + 1;
    if (now < next) return 0;
    if (edit == 10) return -1;
    return edit + 1;
}

static void send_digit_edit(NSWindow *window, NSString *before, BOOL post_event) {
    NSTextView *editor = (NSTextView *)window.firstResponder;
    if (!window.visible || (post_event && !(window.occlusionState & NSWindowOcclusionStateVisible)) ||
        ![editor isKindOfClass:NSTextView.class] || !editor.isFieldEditor ||
        ![editor.string isEqualToString:before]) {
        fprintf(stderr, "Expected a visible window and focused text field %s (visible=%d key=%d responder=%s)\n",
            before.UTF8String, window.visible, window.keyWindow, NSStringFromClass(editor.class).UTF8String);
        exit(2);
    }
    [editor setSelectedRange:NSMakeRange(0, 1)];
    NSString *digit = edit % 2 ? @"3" : @"4";
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    uint64_t ticks = mach_absolute_time();
    uint64_t ns = ticks * timebase.numer / timebase.denom;
    NSEvent *key = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:0 timestamp:(double)ns / 1e9 windowNumber:window.windowNumber
        context:nil characters:digit charactersIgnoringModifiers:digit isARepeat:NO
        keyCode:edit % 2 ? 20 : 21];
    if (post_event) {
        [NSApp postEvent:key atStart:NO];
    } else {
        [editor keyDown:key];
    }
    fprintf(stderr, "NATIVE_EDIT index=%d input_ns=%llu scale=%.1f width=%.0f height=%.0f\n",
        edit, (unsigned long long)ns, window.backingScaleFactor,
        window.contentView.bounds.size.width, window.contentView.bounds.size.height);
    next = NSProcessInfo.processInfo.systemUptime + 0.5;
    ++edit;
}

void native_filter_post(void) {
    send_digit_edit(NSApp.keyWindow, edit % 2 ? @"4.50" : @"3.50", YES);
}
