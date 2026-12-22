// The offscreen host must be imported before the field probe imports the window.
#import "macos_window_offscreen_replay.m"
#import "macos_field_editor_probe.m"

int workbench_ax_focus(void) {
    assert(!NSApp.active && !moxi_window.visible);
    assert(!moxi_event_dropped_count && !moxi_command_overflow_count);
    MoxiAccessibilityElement *element = [moxi_canvas accessibilityFocusedUIElement];
    return element.moxiIdentifier;
}

static NSTextView *workbench_editor(void) {
    NSTextView *editor = moxi_probe_field_editor();
    assert(editor && editor == moxi_window.firstResponder);
    return editor;
}

void workbench_insert(const char *value) {
    // Let AppKit close the preceding event's undo group after Mojo polled it.
    moxi_window_pump();
    [workbench_editor() insertText:@(value) replacementRange:NSMakeRange(NSNotFound, 0)];
}

void workbench_cancel(void) {
    [workbench_editor() doCommandBySelector:@selector(cancelOperation:)];
}

void workbench_tab(void) {
    [workbench_editor() doCommandBySelector:@selector(insertTab:)];
}

int workbench_matches(const char *text, int start, int length, int markedLength) {
    NSTextView *editor = workbench_editor();
    return [editor.string isEqualToString:@(text)] &&
        NSEqualRanges(editor.selectedRange, NSMakeRange(start, length)) &&
        (markedLength ? NSEqualRanges(editor.markedRange, NSMakeRange(start, markedLength))
                      : !editor.hasMarkedText && [moxi_canvas.nativeTextEditor.stringValue isEqualToString:@(text)]);
}

// Replay a frame with the previous model before the host polls the edit.
void workbench_stale_frame(void) {
    [moxi_canvas finishMoxiFrame];
}

void workbench_history(int redo) {
    NSTextView *editor = workbench_editor();
    NSUndoManager *history = editor.undoManager;
    assert(redo ? history.canRedo : history.canUndo);
    BOOL handled = [editor tryToPerform:redo ? @selector(redo:) : @selector(undo:) with:nil];
    assert(handled);
}

int workbench_has_history(void) {
    NSUndoManager *history = workbench_editor().undoManager;
    return history.canUndo || history.canRedo;
}

static uint64_t workbench_open_instance(void) {
    uint64_t handle = moxi_window_create_instance();
    assert(handle && moxi_window_select_instance(handle));
    moxi_window_open("Field history", 400, 200, 0, 0, 0, 0, 0, 0);
    assert(!NSApp.active && !moxi_window.visible);
    return handle;
}

static NSTextView *workbench_field(int key) {
    moxi_window_begin_frame();
    moxi_window_text_editor_key(key);
    moxi_window_set_text_input_at(0, "abc", 10, 10, 200, 30,
        1, 1, 1, 1, 0, 0, 0, 1, 0, 14, 0, 1, 2, 1, 2, "", 0, 0);
    moxi_window_end_frame();
    return workbench_editor();
}

static void workbench_expect_edit(int key, NSString *value) {
    assert(moxi_window_poll_event() == MOXI_EVENT_TEXT_INPUT);
    assert(moxi_window_event_target() == key && [moxi_event_text_value isEqualToString:value]);
    assert(moxi_window_event_queue_depth() == 0);
}

void workbench_history_lifetime(void) {
    uint64_t first = workbench_open_instance();
    workbench_field(10);
    moxi_probe_editor_mark("仮名");
    NSTextView *editor = workbench_field(11);
    assert(workbench_matches("abc", 1, 1, 0) && !workbench_has_history());
    assert(moxi_window_event_queue_depth() == 0);
    workbench_insert("Q");
    workbench_expect_edit(11, @"aQc");
    workbench_history(0);
    workbench_expect_edit(11, @"abc");
    workbench_history(1);
    workbench_expect_edit(11, @"aQc");
    workbench_history(0);
    workbench_expect_edit(11, @"abc");
    assert(editor.undoManager.canRedo);

    uint64_t second = workbench_open_instance();
    NSTextView *sibling = workbench_field(-1);
    assert(sibling.undoManager != editor.undoManager && !workbench_has_history());
    workbench_insert("W");
    workbench_expect_edit(-1, @"aWc");

    // AppKit empties the retired editor. A retained redo used to throw
    // NSRangeException here, even after opening an unrelated replacement.
    assert(moxi_window_destroy_instance(first));
    uint64_t replacement = workbench_open_instance();
    workbench_field(11);
    assert(!editor.undoManager.canRedo);
    [editor tryToPerform:@selector(redo:) with:nil];
    assert(workbench_matches("abc", 1, 1, 0) && !workbench_has_history());
    assert(moxi_window_event_queue_depth() == 0);

    assert(moxi_window_select_instance(second));
    assert(workbench_matches("aWc", 2, 0, 0) && sibling.undoManager.canUndo);
    assert(moxi_window_event_queue_depth() == 0);
    moxi_window_close();
    assert(!sibling.undoManager.canUndo);
    [sibling tryToPerform:@selector(undo:) with:nil];
    assert(moxi_window_event_queue_depth() == 0);
    assert(moxi_window_destroy_instance(second));
    assert(moxi_window_destroy_instance(replacement));
}
