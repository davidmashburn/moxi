#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#include <limits.h>

// Test-only instrumentation in the real viewer. Never replaces a panel response
// or calls the exporter. A trusted external driver supplies the modal key events.
typedef NS_ENUM(NSInteger, Phase) {
    PhasePrepare, PhaseOpen, PhaseModal, PhaseStatus, PhaseDone
};
typedef NS_ENUM(NSInteger, InputMode) { InputExternal, InputLocal };
static NSArray<NSDictionary *> *scenarios, *preparation;
static NSDictionary *configuration;
static NSString *root, *exports;
static Phase phase;
static InputMode inputMode;
static NSUInteger scenarioIndex;
static NSUInteger preparationIndex;
static NSTimeInterval deadline;
static BOOL ready;
static NSString *selectedPath;
static NSDictionary *before;
static NSModalResponse (*originalModal)(id, SEL);

static void writeJSON(NSString *name, id value) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingPrettyPrinted error:NULL];
    if (!data || ![data writeToFile:[root stringByAppendingPathComponent:name] atomically:YES]) abort();
}
static void fail(NSString *reason) {
    writeJSON(@"failure.json", @{@"reason": reason, @"phase": @(phase), @"scenario": @(scenarioIndex)});
    fprintf(stderr, "%s\n", reason.UTF8String);
    exit(2);
}
static void advance(Phase next) {
    phase = next;
    fprintf(stderr, "Phase %ld scenario %lu\n", (long)phase, (unsigned long)scenarioIndex);
    deadline = NSProcessInfo.processInfo.systemUptime + (inputMode == InputExternal ? 180 : 30);
}
static NSString *name(void) { return scenarios[scenarioIndex][@"name"]; }
static BOOL cancelled(void) { return [scenarios[scenarioIndex][@"cancel"] boolValue]; }
static NSString *destination(void) { return [exports stringByAppendingPathComponent:name()]; }
static BOOL expectedURL(NSURL *url) {
    char parent[PATH_MAX];
    return url.isFileURL && realpath(url.URLByDeletingLastPathComponent.fileSystemRepresentation, parent) &&
        !strcmp(parent, exports.fileSystemRepresentation) && [url.lastPathComponent isEqual:name()];
}
static void requestInput(NSSavePanel *panel) {
    NSDictionary *request = @{
        @"scenario": @(scenarioIndex), @"filename": name(), @"cancel": @(cancelled()),
        @"ready": @(ready),
        @"destination": destination(), @"window_number": @(panel.windowNumber),
        @"panel_title": panel.title, @"directory": exports,
        @"input_mode": inputMode == InputExternal ? @"external" : @"local",
        @"screen_capture_access": @(CGPreflightScreenCaptureAccess()),
        @"post_event_access": @(CGPreflightPostEventAccess()),
        @"accessibility_trusted": @(AXIsProcessTrusted()),
        @"requested_utc": [[NSISO8601DateFormatter new] stringFromDate:NSDate.date]
    };
    writeJSON(@"request.json", request);
    writeJSON([name() stringByAppendingString:@"-request.json"], request);
}
static NSString *digest(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *hex = [NSMutableString new];
    for (NSUInteger i = 0; i < sizeof(hash); i++) [hex appendFormat:@"%02x", hash[i]];
    return hex;
}
static NSDictionary *manifest(void) {
    NSMutableDictionary *result = [NSMutableDictionary new];
    for (NSString *file in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:exports error:NULL]) {
        NSData *data = [NSData dataWithContentsOfFile:[exports stringByAppendingPathComponent:file]];
        if (!data) fail(@"Cannot read synthetic export");
        result[file] = digest(data);
    }
    return result;
}
static id findLabel(id element, NSString *text) {
    if ([[element accessibilityLabel] containsString:text]) return element;
    for (id child in [element accessibilityChildren]) {
        id match = findLabel(child, text);
        if (match) return match;
    }
    return nil;
}
static void key(NSWindow *window, NSString *text, unsigned short code) {
    for (int up = 0; up < 2; up++) {
        [NSApp postEvent:[NSEvent keyEventWithType:up ? NSEventTypeKeyUp : NSEventTypeKeyDown
            location:NSZeroPoint modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text
            isARepeat:NO keyCode:code] atStart:NO];
    }
}
static void capture(NSView *view, NSString *filename) {
    [view displayIfNeeded];
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![png writeToFile:[root stringByAppendingPathComponent:filename]
              atomically:YES]) fail(@"Cannot capture viewer result");
}
static NSModalResponse runModal(NSSavePanel *panel, SEL selector) {
    if (phase != PhaseOpen || ![panel.title isEqual:configuration[@"panel_title"]])
        fail(@"Unexpected modal panel");
    // Configure before runModal creates the remote UI. Setters on a panel that
    // is already visible did not update that remote UI in the earlier probe.
    panel.directoryURL = [NSURL fileURLWithPath:exports isDirectory:YES];
    panel.nameFieldStringValue = name();
    before = manifest();
    ready = NO;
    advance(PhaseModal);
    requestInput(panel);
    NSModalResponse response = originalModal(panel, selector);
    NSModalResponse expected = cancelled() ? NSModalResponseCancel : NSModalResponseOK;
    if (response != expected) fail(@"Unexpected native panel response");
    if (response == NSModalResponseOK && !expectedURL(panel.URL))
        fail(@"Save returned an unexpected destination");
    selectedPath = response == NSModalResponseOK ? panel.URL.path : @"";
    writeJSON([name() stringByAppendingString:@"-response.json"], @{
        @"response": @(response), @"cancel": @(cancelled()),
        @"destination": destination(), @"selected_path": selectedPath, @"before": before,
        @"returned_utc": [[NSISO8601DateFormatter new] stringFromDate:NSDate.date]
    });
    advance(PhaseStatus);
    return response;
}

__attribute__((constructor)) static void start(void) {
    const char *configPath = getenv("MOXI_SAVE_DIALOG_REPLAY");
    if (!configPath) return;
    NSData *configData = [NSData dataWithContentsOfFile:@(configPath)];
    configuration = configData ? [NSJSONSerialization JSONObjectWithData:configData options:0 error:NULL] : nil;
    if (![configuration isKindOfClass:NSDictionary.class]) abort();
    for (NSString *key in @[@"root", @"window_title", @"panel_title", @"open_label", @"cancel_status", @"saved_status_prefix"])
        if (![configuration[key] isKindOfClass:NSString.class]) abort();
    scenarios = configuration[@"scenarios"];
    preparation = configuration[@"prepare"] ?: @[];
    if (![scenarios isKindOfClass:NSArray.class] || !scenarios.count || ![preparation isKindOfClass:NSArray.class]) abort();
    for (NSDictionary *scenario in scenarios) {
        NSString *filename = scenario[@"name"];
        if (![filename isKindOfClass:NSString.class] || !filename.length ||
            ![filename.lastPathComponent isEqual:filename] || [filename isEqual:@"."] || [filename isEqual:@".."]) abort();
    }
    fprintf(stderr, "AppKit replay probe loaded\n");
    root = configuration[@"root"];
    exports = [root stringByAppendingPathComponent:@"exports"];
    inputMode = [configuration[@"local_events"] boolValue] ? InputLocal : InputExternal;
    unsetenv("DYLD_INSERT_LIBRARIES");
    unsetenv("MOXI_SAVE_DIALOG_REPLAY");
    Method method = class_getInstanceMethod(NSSavePanel.class, @selector(runModal));
    originalModal = (void *)method_setImplementation(method, (IMP)runModal);
    advance(PhasePrepare);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
            if (NSProcessInfo.processInfo.systemUptime > deadline)
                fail(phase == PhaseModal ? @"Timed out waiting for a native panel response" : @"Timed out waiting for viewer state");
            NSWindow *viewer = nil;
            for (NSWindow *window in NSApp.windows) {
                if (!window.visible) continue;
                if (phase == PhaseModal && [window isKindOfClass:NSSavePanel.class]) {
                    NSSavePanel *panel = (NSSavePanel *)window;
                    if (!ready) {
                        ready = YES;
                        requestInput(panel);
                        fprintf(stderr, "Ready: %s (%s)\n", name().UTF8String, cancelled() ? "Escape" : "Return");
                        if (inputMode == InputLocal)
                            key(panel, cancelled() ? @"\033" : @"\r", cancelled() ? 53 : 36);
                    }
                    return;
                }
                if ([window.title isEqual:configuration[@"window_title"]]) viewer = window;
            }
            if (!viewer) return;
            NSView *view = viewer.contentView;
            static BOOL observedViewer = NO;
            if (!observedViewer) {
                observedViewer = YES;
                capture(view, @"initial.png");
                writeJSON(@"viewer-ready.json", @{
                    @"window_number": @(viewer.windowNumber),
                    @"frame": NSStringFromRect(viewer.frame),
                    @"occlusion_state": @(viewer.occlusionState),
                    @"on_active_space": @(viewer.onActiveSpace),
                    @"pid": @(NSProcessInfo.processInfo.processIdentifier),
                    @"accessibility_children": @([[view accessibilityChildren] count]),
                    @"window_server": CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)viewer.windowNumber)) ?: @[]
                });
            }
            switch (phase) {
                case PhasePrepare: {
                    if (preparationIndex == preparation.count) { advance(PhaseOpen); break; }
                    NSDictionary *step = preparation[preparationIndex];
                    NSString *operation = step[@"op"];
                    id element = findLabel(view, step[@"label"]);
                    if (!element) break;
                    if ([operation isEqual:@"press"]) {
                        if (![element accessibilityPerformPress]) break;
                    } else if ([operation isEqual:@"set_value"]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                        [element accessibilitySetValue:step[@"value"] forAttribute:NSAccessibilityValueAttribute];
#pragma clang diagnostic pop
                    } else if ([operation isEqual:@"wait_value"]) {
                        if (![[element accessibilityValue] isEqual:step[@"value"]]) break;
                    } else if (![operation isEqual:@"wait"]) {
                        fail(@"Unknown preparation operation");
                    }
                    preparationIndex++;
                    advance(PhasePrepare);
                    break;
                }
                case PhaseOpen:
                    [findLabel(view, configuration[@"open_label"]) accessibilityPerformPress];
                    break;
                case PhaseStatus: {
                    NSString *expected = cancelled() ? configuration[@"cancel_status"] :
                        [configuration[@"saved_status_prefix"] stringByAppendingString:selectedPath];
                    id status = findLabel(view, expected);
                    if (!status) break;
                    NSDictionary *after = manifest();
                    if (cancelled() && ![before isEqual:after])
                        fail(@"Cancellation changed export directory bytes");
                    if (!cancelled() && !after[name()]) fail(@"Saved export is missing");
                    capture(view, [name() stringByAppendingString:@"-result.png"]);
                    writeJSON([name() stringByAppendingString:@"-result.json"], @{
                        @"status": [status accessibilityLabel], @"after": after,
                        @"destination_bytes_unchanged": @([before isEqual:after]),
                        @"content_bounds": @[@(view.bounds.size.width), @(view.bounds.size.height)],
                        @"backing_scale": @(viewer.backingScaleFactor),
                        @"captured_utc": [[NSISO8601DateFormatter new] stringFromDate:NSDate.date]
                    });
                    scenarioIndex++;
                    if (scenarioIndex == scenarios.count) {
                        advance(PhaseDone);
                        writeJSON(@"complete.json", @{@"scenarios": @(scenarioIndex)});
                        [timer invalidate];
                        [viewer performClose:nil];
                    } else {
                        advance(PhaseOpen);
                    }
                    break;
                }
                case PhaseModal: case PhaseDone: break;
            }
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
    });
}
