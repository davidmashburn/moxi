// Test-only AppKit cancellation replay configured by its portable test driver.
#import <Cocoa/Cocoa.h>

static id findLabel(id element, NSString *fragment) {
    if ([[element accessibilityLabel] containsString:fragment]) return element;
    for (id child in [element accessibilityChildren]) {
        id match = findLabel(child, fragment);
        if (match) return match;
    }
    return nil;
}

__attribute__((constructor)) static void start(void) {
    const char *path = getenv("MOXI_SAVE_DIALOG_CANCEL");
    if (!path) return;
    NSData *data = [NSData dataWithContentsOfFile:@(path)];
    NSDictionary *config = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![config isKindOfClass:NSDictionary.class]) abort();
    for (NSString *key in @[@"root", @"window_title", @"panel_title", @"filename", @"open_label", @"cancel_status", @"capture"])
        if (![config[key] isKindOfClass:NSString.class]) abort();
    NSString *root = config[@"root"];
    unsetenv("DYLD_INSERT_LIBRARIES");
    unsetenv("MOXI_SAVE_DIALOG_CANCEL");
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL requested = NO;
        __block BOOL cancelled = NO;
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
            for (NSWindow *window in NSApp.windows) {
                if (!window.visible) continue;
                if (requested && !cancelled && [window isKindOfClass:NSSavePanel.class] &&
                    [window.title isEqual:config[@"panel_title"]]) {
                    NSSavePanel *panel = (NSSavePanel *)window;
                    panel.directoryURL = [NSURL fileURLWithPath:root isDirectory:YES];
                    panel.nameFieldStringValue = config[@"filename"];
                    [panel cancel:nil];
                    cancelled = YES;
                    return;
                }
                if (![window.title isEqual:config[@"window_title"]]) continue;
                NSView *view = window.contentView;
                if (!requested) {
                    requested = [findLabel(view, config[@"open_label"]) accessibilityPerformPress];
                } else if (cancelled && findLabel(view, config[@"cancel_status"])) {
                    [timer invalidate];
                    [view displayIfNeeded];
                    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
                    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
                    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                    if (![png writeToFile:[root stringByAppendingPathComponent:config[@"capture"]] atomically:YES]) abort();
                    [window performClose:nil];
                    return;
                }
            }
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
    });
}
