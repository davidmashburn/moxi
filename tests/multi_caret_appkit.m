// In-process NSTextInputClient delivery and offscreen scene rasterization.
// No window is opened, ordered, or made key. No system event is posted.
#import "../native/macos_window.m"
#include <assert.h>

void caret_setup(void) {
    [NSApplication sharedApplication];
    moxi_canvas = [[MoxiCanvasView alloc] initWithFrame:NSMakeRect(0, 0, 240, 120)];
    moxi_delegate = [MoxiWindowDelegate new];
    assert(!moxi_window && !moxi_canvas.window);
}

void caret_primary(int location, int length) {
    NSRange expected = NSMakeRange(location, length);
    assert(NSEqualRanges(moxi_canvas.selectedRange, expected));
    assert(moxi_canvas.nativeMultilineEditor);
    assert(NSEqualRanges(moxi_canvas.nativeMultilineEditor.selectedRange, expected));
}

void caret_mark(void) {
    [moxi_canvas setMarkedText:@"🙂a" selectedRange:NSMakeRange(2, 1)
             replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(moxi_canvas.hasMarkedText && moxi_canvas.markedRange.length == 3);
}

void caret_cancel(void) { [moxi_canvas unmarkText]; }
void caret_left(void) { [moxi_canvas doCommandBySelector:@selector(moveLeft:)]; }
void caret_tab(void) { [moxi_canvas doCommandBySelector:@selector(insertTab:)]; }
void caret_commit(void) {
    [moxi_canvas insertText:@"!" replacementRange:NSMakeRange(NSNotFound, 0)];
}
void caret_replace(void) {
    [moxi_canvas insertText:@"x" replacementRange:NSMakeRange(1, 2)];
}
void caret_undo(void) {
    moxi_window_set_history(1, 0);
    [moxi_delegate undo:nil];
}

void caret_pixels(int primary, int secondary) {
    @autoreleasepool {
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:240 pixelsHigh:120
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bitmapFormat:0 bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
        CGContextRef context = NSGraphicsContext.currentContext.CGContext;
        CGContextTranslateCTM(context, 0, 120);
        CGContextScaleCTM(context, 1, -1);
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:context flipped:YES]];
        [moxi_canvas drawRect:moxi_canvas.bounds];
        [NSGraphicsContext restoreGraphicsState];
        const char *path = getenv("MOXI_CARET_BITMAP");
        if (path) {
            NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            assert([png writeToFile:@(path) atomically:YES]);
        }
        // Sample above the glyphs. The primary spans two points, secondary one.
        CGFloat bg = [bitmap colorAtX:2 y:5].redComponent;
        CGFloat main = [bitmap colorAtX:primary y:5].redComponent;
        CGFloat other = [bitmap colorAtX:secondary y:5].redComponent;
        fprintf(stderr, "AppKit scene red: primary %.3f secondary %.3f background %.3f\n", main, other, bg);
        assert(fabs(main - bg) > fabs(other - bg) && fabs(other - bg) > 0.05);
        assert(fabs([bitmap colorAtX:primary+1 y:5].redComponent - main) < 0.1);
        assert(fabs([bitmap colorAtX:primary+2 y:5].redComponent - bg) < 0.1);
        assert(fabs([bitmap colorAtX:secondary+1 y:5].redComponent - bg) < 0.01);
    }
}

// Unlike the canvas client, the wrapped editor reports a full-value replacement.
void caret_editor_insert(void) {
    NSTextView *editor = moxi_canvas.nativeMultilineEditor;
    [editor insertText:@"!" replacementRange:NSMakeRange(NSNotFound, 0)];
    // Replay the stale model before the addressed replacement has been polled.
    [moxi_canvas finishMoxiFrame];
    assert([editor.string isEqualToString:@"a🙂!c"]);
    assert(NSEqualRanges(editor.selectedRange, NSMakeRange(4, 0)));
}

// Replay the active slot as finishMoxiFrame does, changing only model offsets.
static void project_selection(int start, int end) {
    int i = moxi_active_text_input_index;
    assert(i >= 0 && moxi_text_input_wraps[i]);
    moxi_text_input_selection_starts[i] = start;
    moxi_text_input_selection_ends[i] = end;
    moxi_text_input_cursors[i] = end;
    [moxi_canvas finishMoxiFrame];
}

void caret_editor_selection(void) {
    NSTextView *editor = moxi_canvas.nativeMultilineEditor;
    assert([editor.string isEqualToString:@"a🙂bc"]);
    project_selection(1, 2);
    caret_primary(1, 2); // one code point, two UTF-16 units

    // AppKit can still be dragging even at the previous model range.
    NSRange emoji = editor.selectedRange;
    [editor setSelectedRange:emoji affinity:NSSelectionAffinityDownstream stillSelecting:YES];
    project_selection(3, 3);
    assert(NSEqualRanges(editor.selectedRange, emoji));
    [editor setSelectedRange:emoji affinity:NSSelectionAffinityDownstream stillSelecting:NO];
    project_selection(3, 3);
    assert(NSEqualRanges(editor.selectedRange, emoji));

    // A native-only selection survives both an unchanged and a racing frame.
    editor.selectedRange = NSMakeRange(0, 1);
    project_selection(3, 3);
    project_selection(2, 2);
    assert(NSEqualRanges(editor.selectedRange, NSMakeRange(0, 1)));
    project_selection(0, 1);
    NSArray *ranges = @[[NSValue valueWithRange:NSMakeRange(0, 1)],
                        [NSValue valueWithRange:NSMakeRange(3, 1)]];
    editor.selectedRanges = ranges;
    project_selection(1, 2);
    assert([editor.selectedRanges isEqualToArray:ranges]);

    // Composition can have exactly the same content and range as the model.
    editor.selectedRange = emoji;
    [editor setMarkedText:@"🙂" selectedRange:NSMakeRange(0, 2)
         replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(editor.hasMarkedText && NSEqualRanges(editor.selectedRange, emoji));
    project_selection(3, 3);
    assert(editor.hasMarkedText && NSEqualRanges(editor.markedRange, emoji));
    assert(NSEqualRanges(editor.selectedRange, emoji));
    int i = moxi_active_text_input_index;
    NSString *original = moxi_text_input_texts[i];
    moxi_text_input_texts[i] = @"other";
    project_selection(0, 0);
    assert(editor.hasMarkedText && [editor.string isEqualToString:original]);
    moxi_text_input_texts[i] = original;
    int key = moxi_retained_text_editor_key;
    moxi_window_text_editor_key(key + 1);
    project_selection(3, 3);
    assert(!editor.hasMarkedText);
    caret_primary(4, 0);

    // Typing can land at exactly the previous model offset. A full-value echo
    // with a different cursor must not look like a selection-only command.
    editor.selectedRange = NSMakeRange(3, 0);
    [editor insertText:@"!" replacementRange:NSMakeRange(NSNotFound, 0)];
    int event = moxi_window_poll_event();
    assert(event == MOXI_EVENT_TEXT_INPUT && moxi_event_target == key + 1);
    assert([moxi_event_text_value isEqualToString:@"a🙂!bc"]);
    moxi_text_input_texts[i] = moxi_event_text_value;
    project_selection(5, 5);
    assert(NSEqualRanges(editor.selectedRange, NSMakeRange(4, 0)));
    moxi_text_input_texts[i] = original;
    project_selection(1, 1);
    assert([editor.string isEqualToString:original]);
    caret_primary(1, 0);
    moxi_window_text_editor_key(key);
    project_selection(1, 1);
    fprintf(stderr, "Wrapped selection, drag, multiple ranges, marked emoji, identity and typing echo passed\n");
}
