/* Reuse the retained text-input identity and value path with AppKit's standard
 * multiline editing, selection, undo and scrolling while the control is focused. */
@interface MoxiMultilineTextView : NSTextView
@property(nonatomic, weak) MoxiWindowState *moxiOwner;
@property(nonatomic) int modelStart;
@property(nonatomic) int modelEnd;
@property(nonatomic) NSRange modelRange;
@property(nonatomic) BOOL selecting;
@end
@implementation MoxiMultilineTextView
- (void)setSelectedRanges:(NSArray<NSValue *> *)ranges affinity:(NSSelectionAffinity)affinity
           stillSelecting:(BOOL)selecting {
    self.selecting = selecting;
    [super setSelectedRanges:ranges affinity:affinity stillSelecting:selecting];
}
- (BOOL)queueRun:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return NO);
    return moxi_queue_modified_enter(event);
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    return [self queueRun:event] || [super performKeyEquivalent:event];
}
- (void)keyDown:(NSEvent *)event {
    if (![self queueRun:event]) [super keyDown:event];
}
- (void)insertTab:(id)sender {
    (void)sender;
    [self insertText:@"    " replacementRange:self.selectedRange];
}
@end

// A redraw can precede delivery of the wrapped editor's full-value replacement.
// Only defer while that edit is actually queued, so rejection or undo can reset it.
static BOOL moxi_multiline_edit_queued(int key, NSString *value) {
    for (int i = 0; i < moxi_event_queue_count; i++) {
        MoxiQueuedEvent *event = &moxi_event_queue[(moxi_event_queue_head + i) % MOXI_EVENT_QUEUE_CAPACITY];
        if (event->kind == MOXI_EVENT_TEXT_INPUT && event->target == key &&
            [event->text isEqualToString:value]) return YES;
    }
    return NO;
}

@implementation MoxiCanvasView (MultilineEditor)
- (void)showNativeMultilineEditorForIndex:(int)index {
    MOXI_CALLBACK_SCOPE(return);
    if (index < 0 || index >= moxi_text_input_count) return;
    if (self.nativeMultilineEditor == nil) {
        self.nativeMultilineScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
        self.nativeMultilineScroll.hasVerticalScroller = YES;
        self.nativeMultilineScroll.borderType = NSBezelBorder;
        MoxiMultilineTextView *editor = [[MoxiMultilineTextView alloc] initWithFrame:NSZeroRect];
        editor.moxiOwner = self.moxiOwner;
        editor.delegate = self;
        editor.richText = NO;
        editor.importsGraphics = NO;
        editor.allowsUndo = YES;
        editor.automaticQuoteSubstitutionEnabled = NO;
        editor.automaticDashSubstitutionEnabled = NO;
        editor.automaticTextReplacementEnabled = NO;
        editor.automaticSpellingCorrectionEnabled = NO;
        editor.verticallyResizable = YES;
        editor.horizontallyResizable = NO;
        editor.autoresizingMask = NSViewWidthSizable;
        editor.textContainerInset = NSMakeSize(8, 8);
        editor.textContainer.widthTracksTextView = YES;
        editor.accessibilityIdentifier = @"moxi-native-multiline-input";
        self.nativeMultilineEditor = editor;
        self.nativeMultilineScroll.documentView = editor;
        [self addSubview:self.nativeMultilineScroll];
    }
    NSRect logical = moxi_text_input_frames[index];
    NSRect visible = moxi_text_input_clip_enabled[index]
        ? NSIntersectionRect(logical, moxi_text_input_clip_frames[index]) : logical;
    if (NSIsEmptyRect(visible)) {
        self.nativeMultilineScroll.hidden = YES;
        return;
    }
    BOOL newIdentity = self.nativeMultilineKey != moxi_retained_text_editor_key;
    BOOL wasHidden = self.nativeMultilineScroll.hidden || newIdentity;
    self.nativeMultilineKey = moxi_retained_text_editor_key;
    self.nativeTextEditor.hidden = YES;
    self.nativeMultilineScroll.hidden = NO;
    self.nativeMultilineScroll.frame = visible;
    MoxiMultilineTextView *editor = (MoxiMultilineTextView *)self.nativeMultilineEditor;
    editor.minSize = NSMakeSize(0, visible.size.height);
    editor.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    editor.textContainer.containerSize = NSMakeSize(self.nativeMultilineScroll.contentSize.width, CGFLOAT_MAX);
    editor.font = [NSFont monospacedSystemFontOfSize:moxi_text_input_font_sizes[index] weight:NSFontWeightRegular];
    editor.textColor = moxi_color(moxi_text_input_text_colors[index]);
    editor.backgroundColor = moxi_color(moxi_text_input_fill_colors[index]);
    NSString *value = moxi_text_input_texts[index] ?: @"";
    BOOL changed = newIdentity || ![self.nativeMultilineValue isEqualToString:value];
    BOOL nativeEdit = editor.modelRange.location == NSNotFound;
    if (!newIdentity && self.nativeMultilineValue &&
        ((changed && editor.hasMarkedText) ||
         (nativeEdit && moxi_multiline_edit_queued(self.nativeMultilineKey, self.nativeMultilineValue)))) {
        moxi_native_text_editor_seen = YES;
        return;
    }
    if (changed) {
        self.synchronizingNativeTextEditor = YES;
        [editor.undoManager removeAllActions];
        editor.string = value;
        self.nativeMultilineValue = value;
        self.synchronizingNativeTextEditor = NO;
    }
    int selectionStart = moxi_text_input_selection_starts[index];
    int selectionEnd = moxi_text_input_selection_ends[index];
    if (changed || wasHidden || nativeEdit ||
        selectionStart != editor.modelStart || selectionEnd != editor.modelEnd) {
        // A frame can arrive during a native selection, composition or edit.
        // Only move an unchanged document from the last range the model supplied.
        BOOL followsModel = !nativeEdit && !editor.hasMarkedText && !editor.selecting &&
            editor.selectedRanges.count == 1 && NSEqualRanges(editor.selectedRange, editor.modelRange) &&
            [editor.string isEqualToString:value];
        NSUInteger start = moxi_utf16_index_for_codepoint(value, selectionStart);
        NSUInteger end = moxi_utf16_index_for_codepoint(value, selectionEnd);
        editor.modelStart = selectionStart;
        editor.modelEnd = selectionEnd;
        editor.modelRange = NSMakeRange(start, end >= start ? end - start : 0);
        BOOL moved = !NSEqualRanges(editor.selectedRange, editor.modelRange);
        if (changed || (followsModel && (wasHidden || moved))) {
            editor.selectedRange = editor.modelRange;
            [editor scrollRangeToVisible:editor.selectedRange];
        }
    }
    if (self.window.firstResponder != editor) [self.window makeFirstResponder:editor];
    moxi_native_text_editor_seen = YES;
}

- (void)textDidChange:(NSNotification *)notification {
    MOXI_CALLBACK_SCOPE(return);
    if (notification.object != self.nativeMultilineEditor || self.synchronizingNativeTextEditor) return;
    NSString *value = self.nativeMultilineEditor.string ?: @"";
    NSString *previous = self.nativeMultilineValue ?: @"";
    if ([value isEqualToString:previous]) return;
    // The next model echo describes a new string, even if its offsets happen to match.
    ((MoxiMultilineTextView *)self.nativeMultilineEditor).modelRange = NSMakeRange(NSNotFound, 0);
    moxi_queue_text_event_for_target(self.nativeMultilineKey, MOXI_EVENT_TEXT_INPUT, value,
        0, moxi_codepoint_index_for_utf16(previous, previous.length));
    self.nativeMultilineValue = value;
}
@end
