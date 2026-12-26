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

// Values match the private replay constants in formula_live_replay.mojo.
enum {
    MOXI_DUPLICATE_PREPEND = 0,
    MOXI_DUPLICATE_APPEND = 1,
    MOXI_DUPLICATE_BACKSPACE = 2,
    MOXI_DUPLICATE_DELETE = 3,
};
// Ordinary field-editor operations: AppKit supplies their actual changed range.
void moxi_formula_duplicate_operation(int operation, int emoji) {
    NSTextView *editor = (NSTextView *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && editor == moxi_canvas.singleLineEditor);
    NSUInteger unit = emoji ? 2 : 1;
    if (operation == MOXI_DUPLICATE_PREPEND || operation == MOXI_DUPLICATE_APPEND) {
        [editor setSelectedRange:NSMakeRange(operation == MOXI_DUPLICATE_PREPEND ? 0 : 2*unit,0)];
        [editor insertText:emoji ? @"🚀" : @"a" replacementRange:NSMakeRange(NSNotFound,0)];
    } else {
        assert(operation == MOXI_DUPLICATE_BACKSPACE || operation == MOXI_DUPLICATE_DELETE);
        [editor setSelectedRange:NSMakeRange(operation == MOXI_DUPLICATE_BACKSPACE ? unit : 0,0)];
        [editor doCommandBySelector:operation == MOXI_DUPLICATE_BACKSPACE ? @selector(deleteBackward:) : @selector(deleteForward:)];
    }
}

void moxi_formula_assert_text_event(int exact, const char *text, int start, int end) {
    for (int i=moxi_event_queue_count-1;i>=0;--i) {
        MoxiQueuedEvent *event=&moxi_event_queue[(moxi_event_queue_head+i)%MOXI_EVENT_QUEUE_CAPACITY];
        if(event->kind != MOXI_EVENT_TEXT_INPUT) continue;
        assert(event->action == -1);
        assert((event->exactBefore != nil) == !!exact);
        if (exact) {
            assert([event->exactReplacement isEqualToString:@(text)]);
            assert(moxi_codepoint_index_for_utf16(event->exactBefore,event->exactRange.location) == start);
            assert(moxi_codepoint_index_for_utf16(event->exactBefore,NSMaxRange(event->exactRange)) == end);
            assert([[event->exactBefore stringByReplacingCharactersInRange:event->exactRange
                withString:event->exactReplacement] isEqualToString:event->text]);
            assert(event->selectionStart == 0);
            assert(event->selectionEnd == moxi_codepoint_index_for_utf16(event->exactBefore,event->exactBefore.length));
        } else {
            assert([event->text isEqualToString:@(text)]);
            assert(event->selectionStart == start && event->selectionEnd == end);
        }
        return;
    }
    assert(!"missing native text event");
}

void moxi_formula_assert_native_text(const char *value) {
    NSTextView *editor=(NSTextView *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && [editor.string isEqualToString:@(value)]);
    assert([moxi_canvas.nativeTextEditor.stringValue isEqualToString:@(value)]);
}

void moxi_formula_canvas_delete(int forward) {
    [moxi_canvas doCommandBySelector:forward ? @selector(deleteForward:) : @selector(deleteBackward:)];
}

// Isolated equivalent of a queued AX setter: storage remains on the old base.
void moxi_formula_queue_full(void) {
    moxi_queue_text_event_for_target(moxi_retained_text_editor_key,
        MOXI_EVENT_TEXT_INPUT, @"aaaaa", 0, 3);
}

void moxi_formula_same_text_noop(void) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && [editor.string isEqualToString:@"aa"]);
    int queued = moxi_event_queue_count;
    [editor setSelectedRange:NSMakeRange(0,1)];
    [editor insertText:@"a" replacementRange:NSMakeRange(NSNotFound,0)];
    assert(moxi_event_queue_count == queued);
    assert(!editor.capturingExactEdit && !editor.exactBefore);
    assert([editor.string isEqualToString:@"aa"]);
}

// Native prefix deletion starts collapsed; AppKit determines the changed range.
// Values are private to the hidden replay, not part of the window API.
enum {
    MOXI_PREFIX_DELETE_LINE = 0,
    MOXI_PREFIX_DELETE_PARAGRAPH = 1,
    MOXI_PREFIX_DELETE_WORD = 2,
};
void moxi_formula_prefix_delete(int command, int emoji) {
    NSTextView *editor = (NSTextView *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && editor == moxi_canvas.singleLineEditor);
    assert([editor.string isEqualToString:emoji ? @"🚀🚀 🚀🚀" : @"aa aa"]);
    SEL selectors[] = {@selector(deleteToBeginningOfLine:),
        @selector(deleteToBeginningOfParagraph:), @selector(deleteWordBackward:)};
    assert(command >= MOXI_PREFIX_DELETE_LINE && command <= MOXI_PREFIX_DELETE_WORD);
    [editor setSelectedRange:NSMakeRange(emoji ? 5 : 3, 0)];
    [editor doCommandBySelector:selectors[command]];
    assert([editor.string isEqualToString:emoji ? @"🚀🚀" : @"aa"]);
    assert(!((MoxiFieldEditor *)editor).capturingExactEdit);
    assert(!((MoxiFieldEditor *)editor).exactBefore);
}

// Private hidden-replay bridges; these do not extend the window API.
void moxi_formula_mark_text(const char *value) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && !editor.hasMarkedText && !editor.beforeMark);
    NSString *draft = @(value);
    [editor setMarkedText:draft selectedRange:NSMakeRange(draft.length,0)
        replacementRange:NSMakeRange(NSNotFound,0)];
    assert(editor.hasMarkedText);
}

void moxi_formula_unmark_text(void) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && editor.hasMarkedText && editor.beforeMark);
    [editor unmarkText];
    assert(!editor.hasMarkedText && !editor.beforeMark);
}

// The explicit edit narrows AppKit's mark to Z. The leading a is still
// provisional, so cancelling must discard both characters.
void moxi_formula_narrow_mark(void) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor.hasMarkedText && NSEqualRanges(editor.markedRange, NSMakeRange(1, 2)));
    [editor setMarkedText:@"Z" selectedRange:NSMakeRange(1, 0) replacementRange:NSMakeRange(2, 1)];
    assert([editor.string isEqualToString:@"saZm"]);
    assert(editor.hasMarkedText && NSEqualRanges(editor.markedRange, NSMakeRange(2, 1)));
}

// Values match PARTIAL_* in formula_live_replay.mojo.
enum {
    MOXI_PARTIAL_UNDO = 0,
    MOXI_PARTIAL_REDO = 1,
    MOXI_PARTIAL_REFRESH_CANCEL = 2,
    MOXI_PARTIAL_REFRESH_UNMARK = 3,
    MOXI_PARTIAL_REFRESH_INSERT = 4,
};

// Leave the real field-editor history ready to reinsert Q into sum. Each
// native operation has its own group, independent of the replay's run loop.
void moxi_formula_seed_partial_history(int redo) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && !editor.hasMarkedText && [editor.string isEqualToString:@"sum"]);
    NSUndoManager *manager = editor.undoManager;
    [manager removeAllActions];
    BOOL groupsByEvent = manager.groupsByEvent;
    manager.groupsByEvent = NO;
    [manager beginUndoGrouping];
    [editor setSelectedRange:NSMakeRange(editor.string.length, 0)];
    [editor insertText:@"Q" replacementRange:NSMakeRange(NSNotFound, 0)];
    [editor breakUndoCoalescing];
    [manager endUndoGrouping];
    if (redo) [editor undo:nil];
    else {
        [manager beginUndoGrouping];
        [editor deleteBackward:nil];
        [editor breakUndoCoalescing];
        [manager endUndoGrouping];
    }
    assert([editor.string isEqualToString:@"sum"]);
    assert(redo ? manager.canRedo : manager.canUndo);
    manager.groupsByEvent = groupsByEvent;
}

int moxi_formula_finish_partial(int action) {
    MoxiFieldEditor *editor = (MoxiFieldEditor *)moxi_canvas.nativeTextEditor.currentEditor;
    assert(editor && editor.hasMarkedText && [editor.string isEqualToString:@"saZm"]);
    if (action == MOXI_PARTIAL_UNDO) [editor undo:nil];
    else if (action == MOXI_PARTIAL_REDO) [editor redo:nil];
    else {
        assert(action >= MOXI_PARTIAL_REFRESH_CANCEL && action <= MOXI_PARTIAL_REFRESH_INSERT);
        [editor setMarkedText:@"Y" selectedRange:NSMakeRange(1, 0)
             replacementRange:editor.markedRange];
        assert(editor.hasMarkedText && [editor.string isEqualToString:@"saYm"]);
        if (action == MOXI_PARTIAL_REFRESH_CANCEL)
            [editor doCommandBySelector:@selector(cancelOperation:)];
        else if (action == MOXI_PARTIAL_REFRESH_UNMARK) [editor unmarkText];
        else [editor insertText:@"Y" replacementRange:NSMakeRange(NSNotFound, 0)];
    }
    NSString *expected = action <= MOXI_PARTIAL_REDO ? @"sumQ" :
        (action == MOXI_PARTIAL_REFRESH_CANCEL ? @"sum" : @"saYm");
    int textEvents = 0;
    for (int i = 0; i < moxi_event_queue_count; ++i)
        textEvents += moxi_event_queue[(moxi_event_queue_head + i) % MOXI_EVENT_QUEUE_CAPACITY].kind == MOXI_EVENT_TEXT_INPUT;
    BOOL success = !editor.hasMarkedText &&
        (action > MOXI_PARTIAL_REFRESH_CANCEL || !editor.beforeMark) &&
        [editor.string isEqualToString:expected] &&
        textEvents == (action == MOXI_PARTIAL_REFRESH_CANCEL ? 0 : 1);
    fprintf(stderr, "partial recovery action=%d text=%s marked=%d events=%d success=%d\n",
        action, editor.string.UTF8String, editor.hasMarkedText, textEvents, success);
    return success;
}
