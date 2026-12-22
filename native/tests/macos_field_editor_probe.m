// Exercise the active AppKit field editor through native accessibility and IME callbacks.
#import "macos_window_replay.m"

static NSTextView *moxi_probe_field_editor(void) {
    return (NSTextView *)[moxi_canvas.window fieldEditor:NO forObject:moxi_canvas.nativeTextEditor];
}

void moxi_probe_focus(int target) {
    MoxiAccessibilityElement *element = (MoxiAccessibilityElement *)moxi_accessibility_element_for_id(target);
    [element setAccessibilityFocused:YES];
}

int moxi_probe_press(int target) {
    MoxiAccessibilityElement *element = (MoxiAccessibilityElement *)moxi_accessibility_element_for_id(target);
    return [element accessibilityPerformPress];
}

unsigned long long moxi_probe_editor_identity(void) {
    return (unsigned long long)(__bridge void *)moxi_canvas.nativeTextEditor;
}

void moxi_probe_editor_select(int start, int length) {
    [moxi_probe_field_editor() setSelectedRange:NSMakeRange(start, length)];
}

void moxi_probe_editor_mark(const char *text) {
    [moxi_probe_field_editor() setMarkedText:@(text)
        selectedRange:NSMakeRange(0, 1) replacementRange:NSMakeRange(NSNotFound, 0)];
}

void moxi_probe_editor_commit(const char *text) {
    NSTextView *editor = moxi_probe_field_editor();
    [editor insertText:@(text) replacementRange:NSMakeRange(0, editor.string.length)];
}

int moxi_probe_editor_has_marked(void) {
    return [moxi_probe_field_editor() hasMarkedText];
}

int moxi_probe_selection_start(void) {
    return (int)moxi_probe_field_editor().selectedRange.location;
}

int moxi_probe_selection_length(void) {
    return (int)moxi_probe_field_editor().selectedRange.length;
}

int moxi_probe_editor_has_focus(void) {
    return moxi_window.firstResponder == moxi_probe_field_editor();
}
