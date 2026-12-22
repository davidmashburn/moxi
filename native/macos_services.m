#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "moxi_window_services.h"
#include <string.h>

extern void *moxi_window_canvas_view(void);

int64_t moxi_window_choose_save_path(const char *title, const char *default_name,
    const char *extensions, uint8_t *buffer, int64_t capacity) {
    return moxi_window_choose_path(MOXI_FILE_SAVE, title, default_name, extensions, "", buffer, capacity);
}

int64_t moxi_window_choose_path(int32_t mode, const char *title,
    const char *default_name, const char *extensions, const char *initial_directory,
    uint8_t *buffer, int64_t capacity) {
    if ((mode != MOXI_FILE_OPEN && mode != MOXI_FILE_SAVE) || !title || !default_name ||
        !extensions || !initial_directory || !buffer || capacity <= 0) return -1;
    NSString *nativeTitle = [NSString stringWithUTF8String:title];
    NSString *nativeName = [NSString stringWithUTF8String:default_name];
    NSString *nativeExtensions = [NSString stringWithUTF8String:extensions];
    NSString *nativeDirectory = [NSString stringWithUTF8String:initial_directory];
    if (!nativeTitle || !nativeName || !nativeExtensions || !nativeDirectory) return -1;
    NSMutableArray<UTType *> *types = [NSMutableArray new];
    if (nativeExtensions.length) {
        for (NSString *suffix in [nativeExtensions componentsSeparatedByString:@","]) {
            UTType *type = [UTType typeWithFilenameExtension:suffix];
            if (!type) return -1;
            [types addObject:type];
        }
    }
    NSSavePanel *panel = mode == MOXI_FILE_SAVE ? [NSSavePanel savePanel] : [NSOpenPanel openPanel];
    if (mode == MOXI_FILE_OPEN) {
        ((NSOpenPanel *)panel).canChooseDirectories = NO;
        ((NSOpenPanel *)panel).allowsMultipleSelection = NO;
    }
    panel.title = nativeTitle;
    panel.nameFieldStringValue = nativeName;
    if (types.count) panel.allowedContentTypes = types;
    if (nativeDirectory.length) panel.directoryURL = [NSURL fileURLWithPath:nativeDirectory];
    panel.canCreateDirectories = YES;
    if ([panel runModal] != NSModalResponseOK) return 0;
    const char *utf8 = panel.URL.path.UTF8String;
    if (!utf8) return -1;
    size_t length = strlen(utf8);
    if (length >= (size_t)capacity) return -1;
    memcpy(buffer, utf8, length + 1);
    return (int64_t)length;
}

void moxi_window_present_frame(void) {
    NSView *view = (__bridge NSView *)moxi_window_canvas_view();
    [view displayIfNeeded];
}

int32_t moxi_window_capture_frame(const char *path) {
    NSView *view = (__bridge NSView *)moxi_window_canvas_view();
    if (!view || !path) return -1;
    NSString *destination = [NSString stringWithUTF8String:path];
    if (!destination) return -1;
    [view layoutSubtreeIfNeeded];
    [view displayIfNeeded];
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    if (!bitmap) return -1;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:destination atomically:YES] ? 0 : -1;
}
