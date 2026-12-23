#import <Cocoa/Cocoa.h>
static NSMutableArray *focusNotifications;
static NSMutableArray *valueNotifications;
static void recordAccessibilityNotification(id element, NSAccessibilityNotificationName notification) {
    if ([notification isEqualToString:NSAccessibilityFocusedUIElementChangedNotification])
        [focusNotifications addObject:element];
    if ([notification isEqualToString:NSAccessibilityValueChangedNotification])
        [valueNotifications addObject:element];
}
#define NSAccessibilityPostNotification recordAccessibilityNotification
#import "../native/macos_window.m"
#undef NSAccessibilityPostNotification
#include <assert.h>

static NSBitmapImageRep *render(MoxiCanvasView *canvas) {
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:80 pixelsHigh:80
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSDeviceRGBColorSpace bitmapFormat:0 bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
    [canvas drawRect:canvas.bounds];
    [NSGraphicsContext restoreGraphicsState];
    return bitmap;
}

// Retained clients must not address a later object that reuses the same ID.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static void publishActionControl(int slot, const char *value) {
    moxi_window_begin_accessibility();
    moxi_window_set_accessibility_at(slot, 60001, -1, MOXI_ROLE_TEXT_INPUT,
        "Lifetime editor", value, "", 0, 0, 20, 20,
        1, 0, 0, 0, 0, 0, 0, 0, 0,
        MOXI_ACTION_PRESS | MOXI_ACTION_INCREMENT | MOXI_ACTION_DECREMENT |
        MOXI_ACTION_SELECT | MOXI_ACTION_EXPAND | MOXI_ACTION_COLLAPSE);
    moxi_window_set_accessibility_at(1 - slot, 60002, -1, MOXI_ROLE_LABEL,
        "Sibling", "", "", 20, 0, 20, 20, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    moxi_window_end_accessibility();
    assert(moxi_window_event_queue_depth() == 0);
}

static void checkRetiredAccessibilityActions(void) {
    publishActionControl(0, "old");
    MoxiAccessibilityElement *retired = (MoxiAccessibilityElement *)moxi_accessibility_elements[0];
    publishActionControl(1, "updated");
    assert(moxi_accessibility_elements[1] == retired);
    [retired setAccessibilityFocused:YES];
    assert(moxi_window_poll_event() == MOXI_EVENT_FOCUS);
    assert(moxi_window_event_target() == 60001 && moxi_window_event_key() == 1);
    [retired accessibilitySetValue:@"next" forAttribute:NSAccessibilityValueAttribute];
    assert(moxi_window_poll_event() == MOXI_EVENT_TEXT_INPUT);
    assert(moxi_window_event_target() == 60001 && moxi_window_event_selection_end() == 7);
    assert([retired accessibilityPerformPress]);
    assert(moxi_window_poll_event() == MOXI_EVENT_ACTION);
    assert(moxi_window_event_target() == 60001 && moxi_window_event_action() == MOXI_ACTION_PRESS);

    moxi_window_begin_accessibility();
    moxi_window_end_accessibility();
    assert(moxi_accessibility_count == 0);
    for (int reused = 0; reused <= 1; ++reused) {
        MoxiAccessibilityElement *replacement = nil;
        if (reused) {
            publishActionControl(0, "replacement");
            replacement = (MoxiAccessibilityElement *)moxi_accessibility_elements[0];
            assert(replacement != retired && replacement.moxiIdentifier == retired.moxiIdentifier);
            assert(replacement.moxiOwner == retired.moxiOwner);
        }
        assert(retired.accessibilityActionNames.count == 0);
        assert(![retired accessibilityIsAttributeSettable:NSAccessibilityValueAttribute]);
        assert(![retired accessibilityIsAttributeSettable:NSAccessibilityFocusedAttribute]);
        [retired setAccessibilityFocused:YES];
        [retired accessibilitySetValue:@YES forAttribute:NSAccessibilityFocusedAttribute];
        [retired accessibilitySetValue:@"stale" forAttribute:NSAccessibilityValueAttribute];
        for (NSString *action in @[@"AXPress", @"AXIncrement", @"AXDecrement", @"AXPick", @"AXExpand", @"AXCollapse"])
            [retired accessibilityPerformAction:action];
        assert(![retired accessibilityPerformPress]);
        assert(moxi_window_poll_event() == MOXI_EVENT_NONE);
        assert(moxi_window_event_queue_depth() == 0);
        if (replacement) {
            assert([replacement accessibilityPerformPress]);
            assert(moxi_window_poll_event() == MOXI_EVENT_ACTION);
            assert(moxi_window_event_target() == 60001);
            [replacement setAccessibilityFocused:YES];
            assert(moxi_window_poll_event() == MOXI_EVENT_FOCUS);
            [replacement accessibilitySetValue:@"live" forAttribute:NSAccessibilityValueAttribute];
            assert(moxi_window_poll_event() == MOXI_EVENT_TEXT_INPUT);
            assert(moxi_window_event_target() == 60001 && moxi_window_event_selection_end() == 11);
        }
    }
}
#pragma clang diagnostic pop

static void checkDenseAccessibility(MoxiCanvasView *canvas) {
    // Publish a forward parent reference, then move the parent and drop its
    // duplicate. Both hierarchy and focus comparison must use the first slot.
    enum { Count = 300, ParentID = -42, ChildID = 50001 };
    [focusNotifications removeAllObjects];
    moxi_window_ordered_paint_begin();
    NSAccessibilityElement *child = nil;
    for (int frame = 0; frame < 3; ++frame) {
        valueNotifications = [NSMutableArray array];
        moxi_window_begin_accessibility();
        moxi_accessibility_count = Count;
        for (int i = 0; i < Count; ++i) {
            moxi_accessibility_ids[i] = i + 1;
            moxi_accessibility_roles[i] = MOXI_ROLE_LABEL;
        }
        int parentSlot = frame == 0 ? Count - 2 : 1;
        moxi_accessibility_ids[parentSlot] = ParentID;
        moxi_accessibility_roles[parentSlot] = MOXI_ROLE_CONTAINER;
        moxi_accessibility_focused[parentSlot] = YES;
        if (frame == 0) moxi_accessibility_ids[Count - 1] = ParentID;
        // Select in place, then move the selected ID without changing its value.
        int childSlot = frame == 2 ? 3 : 0;
        if (childSlot != 0) moxi_accessibility_ids[0] = childSlot + 1;
        moxi_accessibility_ids[childSlot] = ChildID;
        moxi_accessibility_parent_ids[childSlot] = ParentID;
        moxi_accessibility_selected[childSlot] = frame != 0;
        moxi_accessibility_parent_ids[2] = INT_MAX;
        NSRect bounds = NSMakeRect(frame == 0 ? 2 : 8, 4, 10, 10);
        moxi_accessibility_frames[childSlot] = bounds;
        moxi_window_end_accessibility();
        NSAccessibilityElement *parent = moxi_accessibility_elements[parentSlot];
        if (frame == 0) child = moxi_accessibility_elements[childSlot];
        assert(child == moxi_accessibility_elements[childSlot]);
        assert(valueNotifications.count == (frame == 1 ? 1 : 0));
        if (frame == 1) assert(valueNotifications.firstObject == child);
        assert(child.accessibilityParent == parent && parent.accessibilityChildren.count == 1);
        assert(moxi_accessibility_elements[2].accessibilityParent == canvas);
        assert(canvas.accessibilityFocusedUIElement == parent);
        assert(focusNotifications.count == 0);
        assert(NSEqualRects(child.accessibilityFrame, NSAccessibilityFrameInView(canvas, bounds)));
        // The next identical publication must still repair a changed AppKit frame.
        if (frame == 1) child.accessibilityFrame = NSZeroRect;
    }
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        focusNotifications = [[NSMutableArray alloc] init];
        MoxiCanvasView *canvas = [[MoxiCanvasView alloc] initWithFrame:NSMakeRect(0,0,80,80)];
        moxi_reset_commands();
        moxi_button_count = 2;
        for (int i=0; i<2; i++) {
            moxi_button_frames[i] = NSMakeRect(0,0,80,80);
            moxi_button_texts[i] = @"";
            moxi_button_font_sizes[i] = 14;
            moxi_button_enabled[i] = YES;
            moxi_copy_color(moxi_button_fill_colors[i], i==0, 0, i==1, 1);
        }
        moxi_window_ordered_paint_begin();
        moxi_window_ordered_paint(2,1);
        moxi_window_ordered_paint(2,0);
        NSColor *red = [[render(canvas) colorAtX:40 y:40] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
        assert(red.redComponent>0.9 && red.blueComponent<0.1);
        moxi_window_add_custom_rect(0,0,80,80,0,1,0,1,0,0,0,0,0);
        moxi_window_ordered_paint_begin();
        moxi_window_ordered_paint(2,0);
        moxi_window_ordered_paint(100,0);
        moxi_window_ordered_paint(2,1);
        NSColor *blue = [[render(canvas) colorAtX:40 y:40] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
        assert(blue.blueComponent>0.9 && blue.greenComponent<0.3);
        moxi_canvas = canvas;
        moxi_window_set_button_border(0, 0, 1, 0, 1, 4);
        moxi_window_ordered_paint_begin();
        moxi_window_ordered_paint(2, 0);
        NSColor *border = [[render(canvas) colorAtX:2 y:40] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
        assert(border.greenComponent > 0.9 && border.redComponent < 0.1);
        moxi_window_set_label_at(0, "", 20, 20, 40, 40, 1, 1, 1, 1, 14, 0);
        moxi_window_set_label_background(0, 0, 1, 1, 1, 6);
        moxi_window_ordered_paint(1, 0);
        NSColor *badge = [[render(canvas) colorAtX:40 y:40] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
        assert(badge.greenComponent > 0.9 && badge.blueComponent > 0.9);
        checkRetiredAccessibilityActions();
        // Retained AX identity follows keys, not frame order; retired keys leave the cache.
        moxi_window_begin_accessibility();
        moxi_accessibility_count = 2;
        moxi_accessibility_ids[0] = 1;
        moxi_accessibility_roles[0] = MOXI_ROLE_CONTAINER;
        moxi_accessibility_ids[1] = 2;
        moxi_accessibility_parent_ids[1] = 1;
        moxi_accessibility_roles[1] = MOXI_ROLE_LABEL;
        moxi_accessibility_labels[1] = @"Dataset";
        moxi_accessibility_frames[1] = NSMakeRect(10,10,20,20);
        moxi_window_end_accessibility();
        NSAccessibilityElement *retainedRoot = moxi_accessibility_elements[0];
        NSAccessibilityElement *retainedLabel = moxi_accessibility_elements[1];
        for (int frame=0; frame<100; frame++) {
            moxi_window_begin_accessibility();
            moxi_accessibility_count = 2;
            moxi_accessibility_ids[0] = 1;
            moxi_accessibility_roles[0] = MOXI_ROLE_CONTAINER;
            moxi_accessibility_ids[1] = 2;
            moxi_accessibility_parent_ids[1] = 1;
            moxi_accessibility_roles[1] = MOXI_ROLE_LABEL;
            moxi_accessibility_labels[1] = @"Dataset";
            moxi_accessibility_frames[1] = NSMakeRect(10+frame,10,20,20);
            moxi_window_end_accessibility();
            assert(moxi_accessibility_elements[0]==retainedRoot);
            assert(moxi_accessibility_elements[1]==retainedLabel);
            assert(((MoxiAccessibilityElement *)retainedRoot).moxiChildren.count==1);
            assert(moxi_retained_accessibility_elements.count==2);
        }
        moxi_window_begin_accessibility();
        moxi_accessibility_count = 1;
        moxi_accessibility_ids[0] = 1;
        moxi_accessibility_roles[0] = MOXI_ROLE_CONTAINER;
        moxi_window_end_accessibility();
        assert(moxi_accessibility_elements[0]==retainedRoot);
        assert(moxi_retained_accessibility_elements.count==1);
        assert(((MoxiAccessibilityElement *)retainedRoot).moxiChildren.count==0);
        // A scoped modal publishes only its dialog and descendants, and announces
        // a newly mounted focused control even though it had no previous AX entry.
        for (int frame=0; frame<2; frame++) {
            moxi_window_begin_accessibility();
            moxi_accessibility_count = 2;
            moxi_accessibility_ids[0] = 90;
            moxi_accessibility_roles[0] = MOXI_ROLE_DIALOG;
            moxi_accessibility_labels[0] = @"Layout dialog";
            moxi_accessibility_expanded[0] = YES;
            moxi_accessibility_ids[1] = 92;
            moxi_accessibility_parent_ids[1] = 90;
            moxi_accessibility_roles[1] = MOXI_ROLE_BUTTON;
            moxi_accessibility_focused[1] = YES;
            moxi_window_end_accessibility();
            NSArray *roots = [canvas accessibilityChildrenInNavigationOrder];
            assert(roots.count==1 && roots[0]==moxi_accessibility_elements[0]);
            NSArray *children = [roots[0] accessibilityChildrenInNavigationOrder];
            assert(children.count==1 && children[0]==moxi_accessibility_elements[1]);
            assert([canvas accessibilityFocusedUIElement]==children[0]);
            assert(focusNotifications.count==1 && focusNotifications[0]==children[0]);
        }
        moxi_window_begin_accessibility();
        moxi_accessibility_count = 1;
        moxi_accessibility_ids[0] = 1;
        moxi_accessibility_roles[0] = MOXI_ROLE_CONTAINER;
        moxi_accessibility_focused[0] = YES;
        moxi_window_end_accessibility();
        assert([canvas accessibilityChildrenInNavigationOrder].count==1);
        assert([canvas accessibilityFocusedUIElement]==moxi_accessibility_elements[0]);
        assert(focusNotifications.count==2 && focusNotifications[1]==moxi_accessibility_elements[0]);
        // Clip movement preserves the editor object and its full logical size.
        moxi_text_input_count = 1;
        moxi_text_input_frames[0] = NSMakeRect(10,10,60,40);
        moxi_text_input_clip_enabled[0] = YES;
        moxi_text_input_clip_frames[0] = NSMakeRect(10,30,60,20);
        moxi_text_input_font_sizes[0] = 14;
        moxi_text_input_texts[0] = @"日本語";
        [canvas showNativeTextEditorForIndex:0];
        NSTextField *editor = canvas.nativeTextEditor;
        assert(NSEqualRects(canvas.nativeTextEditorClip.frame, NSMakeRect(10,30,60,20)));
        assert(NSEqualRects(editor.frame, NSMakeRect(0,-20,60,40)));
        moxi_text_input_clip_frames[0] = NSMakeRect(10,60,60,10);
        [canvas showNativeTextEditorForIndex:0];
        assert(canvas.nativeTextEditor==editor);
        assert(NSIsEmptyRect(canvas.nativeTextEditorClip.frame));
        assert(!editor.hidden);
        // Exercise the real AppKit field editor's marked range across clip movement.
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,80,80)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.contentView = canvas;
        moxi_window_text_editor_key(13);
        moxi_text_input_clip_frames[0] = NSMakeRect(10,10,60,40);
        [canvas showNativeTextEditorForIndex:0];
        NSTextView *fieldEditor = (NSTextView *)[window fieldEditor:YES forObject:editor];
        assert([window makeFirstResponder:editor]);
        [fieldEditor setMarkedText:@"かな" selectedRange:NSMakeRange(1,0)
            replacementRange:NSMakeRange(NSNotFound,0)];
        assert(fieldEditor.hasMarkedText);
        NSRange marked = fieldEditor.markedRange;
        // Normal native edit notifications submit the live value back to the model.
        moxi_text_input_texts[0] = editor.stringValue;
        canvas.nativeTextEditorValue = editor.stringValue;
        moxi_text_input_clip_frames[0] = NSMakeRect(10,60,60,10);
        moxi_window_text_editor_key(13);
        [canvas showNativeTextEditorForIndex:0];
        assert(canvas.nativeTextEditor==editor && fieldEditor.hasMarkedText);
        assert(NSEqualRanges(fieldEditor.markedRange,marked));
        moxi_window_text_editor_key(14);
        assert(!fieldEditor.hasMarkedText);
        // Per-frame opt-in does not change the legacy host's draw ordering.
        moxi_window_begin_frame();
        assert(!moxi_ordered_paint_enabled && moxi_ordered_paint_count==0);
        moxi_window_begin_accessibility();
        assert(moxi_retained_accessibility_elements==nil);
        // The checked track follows the theme's foreground. The thumb must
        // remain visible on both light and dark tracks.
        for (int lightTrack = 0; lightTrack <= 1; lightTrack++) {
            moxi_window_begin_frame();
            moxi_window_set_toggle_at(0, "", 0, 20, 80, 40,
                0, 0, 0, 1, lightTrack, lightTrack, lightTrack, 1,
                6, 14, 0, 0, 0, 1, 1, 0);
            NSBitmapImageRep *toggle = render(canvas);
            NSColor *track = [[toggle colorAtX:10 y:40] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
            NSColor *thumb = [[toggle colorAtX:31 y:40] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
            assert(fabs(track.redComponent - thumb.redComponent) > 0.9);
        }
        checkDenseAccessibility(canvas);
        puts("Retained native paint, AX identity and field-editor marked-range retention passed");
    }
    return 0;
}
