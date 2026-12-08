// Capture two settled threshold states in separate, untimed verification runs.
#define native_filter_step threshold_step
#include "native-filter-input.m"
#undef native_filter_step

int native_filter_step(void) {
    int step = threshold_step();
    const char *directory = getenv("MOXI_DRAW_CAPTURE");
    if (directory && (step == 2 || step == 3)) {
        NSView *view = NSApp.keyWindow.contentView;
        NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
        NSString *name = step == 2 ? @"narrow.png" : @"wide.png";
        NSString *path = [[NSString stringWithUTF8String:directory] stringByAppendingPathComponent:name];
        NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (!data || ![data writeToFile:path atomically:YES]) exit(3);
    }
    return step;
}
