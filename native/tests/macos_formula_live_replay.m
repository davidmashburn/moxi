// Isolated callback fixtures for formula_live.mojo. The regular host and
// offscreen replay enforce no application activation or clipboard access.
#import "macos_window_offscreen_replay.m"

static MoxiCanvasView *formula_retained_canvas;
static NSNotification *formula_retained_notification;
static id formula_key_observer;
static unsigned formula_key_changes;

void moxi_formula_begin_guard(void) {
    assert(!formula_key_observer);
    formula_key_changes = 0;
    formula_key_observer = [NSNotificationCenter.defaultCenter
        addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:nil
        usingBlock:^(NSNotification *note) { (void)note; ++formula_key_changes; }];
}

void moxi_formula_assert_hidden(void) {
    assert(!NSApp.active && NSApp.keyWindow == nil && formula_key_changes == 0);
    assert(NSApp.activationPolicy == NSApplicationActivationPolicyProhibited);
    [NSNotificationCenter.defaultCenter removeObserver:formula_key_observer];
    formula_key_observer = nil;
}

void moxi_formula_check_geometry(void) {
    NSRect frame = moxi_window.frame;
    NSScreen *screen = moxi_window.screen ?: NSScreen.mainScreen;
    fprintf(stderr, "formula frame=%s visible=%s\n",
        NSStringFromRect(frame).UTF8String,
        screen ? NSStringFromRect(screen.visibleFrame).UTF8String : "no screen");
    assert(frame.size.width >= 480 && frame.size.height >= 600);
    if (screen && screen.visibleFrame.size.height >= frame.size.height)
        assert(NSMinY(frame) >= NSMinY(screen.visibleFrame));
}

int moxi_formula_selected_start(void) {
    NSTextView *editor = (NSTextView *)[moxi_window fieldEditor:YES
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor);
    return (int)editor.selectedRange.location;
}

void moxi_formula_select(int start, int end) {
    NSTextView *editor = (NSTextView *)[moxi_window fieldEditor:YES
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor && end >= start && end <= (int)editor.string.length);
    [editor setSelectedRange:NSMakeRange(start, end-start)];
}

void moxi_formula_insert(const char *value) {
    NSTextView *editor = (NSTextView *)[moxi_window fieldEditor:YES
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor);
    [editor insertText:@(value) replacementRange:NSMakeRange(NSNotFound, 0)];
}

void moxi_formula_backspace(void) {
    NSTextView *editor = (NSTextView *)[moxi_window fieldEditor:YES
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor);
    [editor deleteBackward:nil];
}

void moxi_formula_replace(const char *value) {
    NSTextView *editor = (NSTextView *)[moxi_window fieldEditor:YES
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor);
    [editor setSelectedRange:NSMakeRange(0, editor.string.length)];
    if (strlen(value)) [editor insertText:@(value) replacementRange:editor.selectedRange];
    else [editor deleteBackward:nil];
}

void moxi_formula_capture_owner(void) {
    formula_retained_canvas = moxi_canvas;
    formula_retained_notification = [NSNotification notificationWithName:NSControlTextDidChangeNotification
        object:moxi_canvas.nativeTextEditor];
}

void moxi_formula_late_notification(void) {
    assert(formula_retained_canvas && formula_retained_notification);
    __attribute__((cleanup(moxi_restore_context)))
    MoxiWindowState *previousContext = moxi_active_context;
    moxi_active_context = formula_retained_canvas.moxiOwner;
    int queued = moxi_event_queue_count;
    [formula_retained_canvas controlTextDidChange:formula_retained_notification];
    assert(moxi_event_queue_count == queued);
}

void moxi_formula_cancel_marked(void) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)[moxi_window fieldEditor:YES
        forObject:moxi_canvas.nativeTextEditor];
    NSString *before = [editor.string copy];
    [editor setMarkedText:@"試" selectedRange:NSMakeRange(1, 0)
        replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(editor.hasMarkedText);
    [editor doCommandBySelector:@selector(cancelOperation:)];
    assert(!editor.hasMarkedText && [editor.string isEqualToString:before]);
}

void moxi_formula_edit_retired_owner(void) {
    assert(formula_retained_canvas && formula_retained_canvas != moxi_canvas);
    [formula_retained_canvas insertText:@"retired" replacementRange:NSMakeRange(NSNotFound, 0)];
    formula_retained_canvas = nil;
    formula_retained_notification = nil;
}

int moxi_formula_selected_length(void) {
    NSTextView *editor = (NSTextView *)[moxi_window fieldEditor:NO
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor);
    return (int)editor.selectedRange.length;
}

void moxi_formula_start_marked(void) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)[moxi_window fieldEditor:NO
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor);
    [editor setMarkedText:@"試" selectedRange:NSMakeRange(1, 0)
        replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(editor.hasMarkedText);
}

void moxi_formula_finish_marked(int commit) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)[moxi_window fieldEditor:NO
        forObject:moxi_canvas.nativeTextEditor];
    assert(editor && editor.hasMarkedText);
    if (commit) [editor insertText:@"X" replacementRange:NSMakeRange(NSNotFound, 0)];
    else [editor doCommandBySelector:@selector(cancelOperation:)];
    assert(!editor.hasMarkedText);
}
