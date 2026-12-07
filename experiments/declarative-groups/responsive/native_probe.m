/* Actual AppKit callbacks and field editor observations for this experiment. */
#import "../../../native/macos_window.m"

int responsive_semantic_requested(void) {
    return getenv("MOXI_RESPONSIVE_SEMANTIC_KEY") != NULL;
}

static NSTextView *responsive_field_editor(void) {
    return (NSTextView *)[moxi_canvas.window fieldEditor:NO forObject:moxi_canvas.nativeTextEditor];
}

void responsive_ax_focus(int target) {
    MoxiAccessibilityElement *element = [[MoxiAccessibilityElement alloc] init];
    element.moxiIdentifier = target;
    [element setAccessibilityFocused:YES];
}

int responsive_ax_press(int target) {
    MoxiAccessibilityElement *element = [[MoxiAccessibilityElement alloc] init];
    element.moxiIdentifier = target;
    element.accessibilityEnabled = YES;
    return [element accessibilityPerformPress];
}

void responsive_resize(float width, float height) {
    [moxi_window setContentSize:NSMakeSize(width, height)];
    moxi_update_surface_metrics();
}

unsigned long long responsive_editor_identity(void) {
    return (unsigned long long)(__bridge void *)moxi_canvas.nativeTextEditor;
}

void responsive_select(int start, int length) {
    [responsive_field_editor() setSelectedRange:NSMakeRange(start, length)];
}

void responsive_mark(void) {
    [responsive_field_editor() setMarkedText:@"かな"
        selectedRange:NSMakeRange(0, 1) replacementRange:NSMakeRange(NSNotFound, 0)];
}

void responsive_commit(void) {
    NSTextView *editor = responsive_field_editor();
    [editor insertText:@"Native: committed text." replacementRange:NSMakeRange(0, editor.string.length)];
}

int responsive_has_marked(void) {
    return [responsive_field_editor() hasMarkedText];
}

int responsive_selected_start(void) {
    return (int)responsive_field_editor().selectedRange.location;
}

int responsive_selected_length(void) {
    return (int)responsive_field_editor().selectedRange.length;
}

int responsive_native_focused(void) {
    return moxi_window.firstResponder == responsive_field_editor();
}

int responsive_capture(const char *path) {
    [moxi_canvas displayIfNeeded];
    NSRect bounds = moxi_canvas.bounds;
    NSBitmapImageRep *image = [moxi_canvas bitmapImageRepForCachingDisplayInRect:bounds];
    [moxi_canvas cacheDisplayInRect:bounds toBitmapImageRep:image];
    return [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[NSString stringWithUTF8String:path] atomically:YES];
}

void responsive_close(void) {
    [moxi_window close];
}
