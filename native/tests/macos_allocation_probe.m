// Exercise the production canvas and its native field editor in one session.
#import "../../tests/native_lifecycle_probe.m"
#import "macos_window_replay.m"

void allocation_tab(int reverse) {
    NSTextField *field = moxi_canvas.nativeTextEditor;
    if (field && !field.hidden && field.currentEditor) {
        SEL command = reverse ? @selector(insertBacktab:) : @selector(insertTab:);
        assert([moxi_canvas control:field textView:(NSTextView *)field.currentEditor
                doCommandBySelector:command]);
    } else {
        moxi_replay_key(MOXI_KEY_TAB, reverse ? MOXI_MOD_SHIFT : 0);
    }
}

int allocation_visible_focus(int id, const char *label) {
    int i = moxi_accessibility_index_for_id(id);
    return i >= 0 && moxi_accessibility_focused[i] && moxi_accessibility_enabled[i]
        && [moxi_accessibility_labels[i] isEqualToString:@(label)]
        && !NSIsEmptyRect(moxi_accessibility_frames[i])
        && NSContainsRect(moxi_canvas.bounds, moxi_accessibility_frames[i]);
}
