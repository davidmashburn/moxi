// AppKit event delivery and frame capture for desktop replay binaries.
#import "../macos_window.m"
#include <assert.h>

int moxi_replay_capture(const char *path) {
    @autoreleasepool {
        NSView *view = moxi_window.contentView;
        [view layoutSubtreeIfNeeded];
        [view displayIfNeeded];
        NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        if (!bitmap) return 0;
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
        NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [png writeToFile:@(path) atomically:YES];
    }
}

static NSEventModifierFlags replay_modifiers(int modifiers) {
    NSEventModifierFlags flags = 0;
    if (modifiers & MOXI_MOD_SHIFT) flags |= NSEventModifierFlagShift;
    if (modifiers & MOXI_MOD_COMMAND) flags |= NSEventModifierFlagCommand;
    if (modifiers & MOXI_MOD_OPTION) flags |= NSEventModifierFlagOption;
    if (modifiers & MOXI_MOD_CONTROL) flags |= NSEventModifierFlagControl;
    return flags;
}

static NSEvent *replay_pointer_event(int kind, float x, float y, int modifiers,
                                     int clicks, NSTimeInterval timestamp) {
    NSEventType type;
    switch (kind) {
        case MOXI_EVENT_POINTER_DOWN: type = NSEventTypeLeftMouseDown; break;
        case MOXI_EVENT_POINTER_UP: type = NSEventTypeLeftMouseUp; break;
        case MOXI_EVENT_DRAG_UPDATE: type = NSEventTypeLeftMouseDragged; break;
        default: assert(0 && "Expected a pointer event"); return nil;
    }
    return [NSEvent mouseEventWithType:type
        location:[moxi_canvas convertPoint:NSMakePoint(x,y) toView:nil]
        modifierFlags:replay_modifiers(modifiers) timestamp:timestamp windowNumber:moxi_window.windowNumber
        context:nil eventNumber:1 clickCount:clicks pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
}

void moxi_replay_pointer(int kind, float x, float y, int modifiers, int clicks) {
    NSEvent *event = replay_pointer_event(kind, x, y, modifiers, clicks, 0);
    if (kind == MOXI_EVENT_POINTER_DOWN) [moxi_canvas mouseDown:event];
    else if (kind == MOXI_EVENT_POINTER_UP) [moxi_canvas mouseUp:event];
    else [moxi_canvas mouseDragged:event];
}

// The first posted click can precede application activation. Accept only
// on views driven by posted input. AppKit can copy an event on delivery.
static NSHashTable<MoxiCanvasView *> *postedViews;
@implementation MoxiCanvasView (MoxiReplay)
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return [postedViews containsObject:self] || [super acceptsFirstMouse:event];
}
@end

void moxi_replay_post_pointer(int kind, float x, float y) {
    NSEvent *event = replay_pointer_event(kind, x, y, 0, 1, NSProcessInfo.processInfo.systemUptime);
    if (kind == MOXI_EVENT_POINTER_DOWN) {
        if (!postedViews) postedViews = [NSHashTable weakObjectsHashTable];
        [postedViews addObject:moxi_canvas];
    }
    [NSApp postEvent:event atStart:YES];
}

// Posting a drag does not synthesize AppKit tracking-area callbacks.
void moxi_replay_tracking(int entering, float x, float y) {
    NSEvent *event = [NSEvent enterExitEventWithType:entering ? NSEventTypeMouseEntered : NSEventTypeMouseExited
        location:[moxi_canvas convertPoint:NSMakePoint(x, y) toView:nil]
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:moxi_window.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:NULL];
    if (entering) [moxi_canvas mouseEntered:event];
    else [moxi_canvas mouseExited:event];
}

int moxi_replay_command_enabled(int target) {
    NSMenuItem *item = [moxi_delegate commandForTarget:target];
    assert(item);
    return item.enabled;
}

void moxi_replay_choose_command(int target) {
    NSMenuItem *item = [moxi_delegate commandForTarget:target];
    assert(item);
    if (item.enabled) [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
}

void moxi_replay_inject(int kind, float x, float y, int key, int modifiers) {
    if (kind == MOXI_EVENT_POINTER_DOWN || kind == MOXI_EVENT_POINTER_UP || kind == MOXI_EVENT_DRAG_UPDATE) {
        moxi_replay_pointer(kind, x, y, modifiers, 1);
    } else if (kind == MOXI_EVENT_FOCUS && key == 0) {
        [moxi_delegate windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:moxi_window]];
    } else {
        moxi_enqueue_event(kind, key, modifiers, 0, nil, 0, 0, x, y, 0, 0);
    }
}

void moxi_replay_numeric_input(const char *text) {
  moxi_canvas.nativeTextEditor.stringValue=[NSString stringWithUTF8String:text];
  [moxi_canvas controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:moxi_canvas.nativeTextEditor]];
}

void moxi_replay_press(int id) {
    int index = moxi_accessibility_index_for_id(id);
    assert(index >= 0 && moxi_accessibility_enabled[index]);
    assert([(MoxiAccessibilityElement *)moxi_accessibility_elements[index] accessibilityPerformPress]);
}

static NSEvent *replay_key_event(int key, int modifiers) {
    unichar character = (unichar)key;
    if (key == MOXI_KEY_LEFT) character = NSLeftArrowFunctionKey;
    else if (key == MOXI_KEY_RIGHT) character = NSRightArrowFunctionKey;
    else if (key == MOXI_KEY_UP) character = NSUpArrowFunctionKey;
    else if (key == MOXI_KEY_DOWN) character = NSDownArrowFunctionKey;
    else if (key == MOXI_KEY_F2) character = NSF2FunctionKey;
    NSString *text = [NSString stringWithCharacters:&character length:1];
    NSEventModifierFlags flags = replay_modifiers(modifiers);
    if (key == MOXI_KEY_F2) flags |= NSEventModifierFlagFunction;
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:flags timestamp:0 windowNumber:moxi_window.windowNumber context:nil
        characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:key == MOXI_KEY_F2 ? 120 : 0];
    return event;
}

void moxi_replay_key(int key, int modifiers) {
    [moxi_canvas keyDown:replay_key_event(key, modifiers)];
}

void moxi_replay_dispatch_key(int key, int modifiers) {
    [NSApp sendEvent:replay_key_event(key, modifiers)];
}

void moxi_replay_resize(float width, float height) {
    [moxi_window setContentSize:NSMakeSize(width, height)];
}

void moxi_replay_assert_host(void) {
    assert(moxi_event_dropped_count == 0 && moxi_command_overflow_count == 0);
    assert(moxi_window.visible);
}

// Test adapters enter through the canvas' normal NSTextInputClient/key callbacks.
void moxi_replay_insert_text(const char *text) {
    if (strlen(text)) {
        [moxi_canvas insertText:@(text) replacementRange:NSMakeRange(NSNotFound, 0)];
    } else {
        // AppKit sends deletion rather than insertText: for an empty replacement.
        [moxi_canvas doCommandBySelector:@selector(deleteBackward:)];
    }
}

void moxi_replay_select_all(void) {
    [moxi_canvas selectAll:nil];
}

uint64_t moxi_replay_raster_builds(void) {
    return moxi_custom_paint_cache_build_count;
}

// Regression oracle: invoke the real native label painter, rather than another
// metric API that can share the sizing bug. Only the submitted frame is varied.
@interface MoxiLabelPaintProbe : NSView
@property(nonatomic) int slot;
@property(nonatomic) CGFloat labelHeight;
@end

@implementation MoxiLabelPaintProbe
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [[NSColor blackColor] setFill];
    NSRectFill(self.bounds);
    NSRect frame = moxi_label_frames[self.slot];
    BOOL clipped = moxi_label_clip_enabled[self.slot];
    moxi_label_frames[self.slot] = NSMakeRect(0, 0, frame.size.width, self.labelHeight);
    moxi_label_clip_enabled[self.slot] = NO;
    [moxi_canvas drawOrderedSlot:self.slot kind:1];
    moxi_label_frames[self.slot] = frame;
    moxi_label_clip_enabled[self.slot] = clipped;
}
@end

static NSBitmapImageRep *moxi_replay_paint_label(int slot, CGFloat height, CGFloat referenceHeight) {
    MoxiLabelPaintProbe *probe = [[MoxiLabelPaintProbe alloc]
        initWithFrame:NSMakeRect(0, 0, ceil(moxi_label_frames[slot].size.width), referenceHeight)];
    probe.slot = slot;
    probe.labelHeight = height;
    NSBitmapImageRep *bitmap = [probe bitmapImageRepForCachingDisplayInRect:probe.bounds];
    [probe cacheDisplayInRect:probe.bounds toBitmapImageRep:bitmap];
    return bitmap;
}

int moxi_replay_label_fits(const char *text) {
    for (int i = 0; i < moxi_label_count; i++) {
        if (![moxi_label_texts[i] isEqualToString:@(text)]) continue;
        // Test-only bound: even one line per UTF-16 unit has ample space. This
        // never calls moxi_window_wrapped_text_height or TextKit glyph coverage.
        CGFloat height = moxi_label_frames[i].size.height;
        CGFloat referenceHeight = MAX(height, (moxi_label_texts[i].length + 1)
            * ceil(moxi_label_font_sizes[i] * 2));
        NSBitmapImageRep *actual = moxi_replay_paint_label(i, height, referenceHeight);
        NSBitmapImageRep *reference = moxi_replay_paint_label(i, referenceHeight, referenceHeight);
        BOOL fits = actual != nil && reference != nil && actual.bytesPerRow == reference.bytesPerRow
            && actual.pixelsHigh == reference.pixelsHigh
            && !memcmp(actual.bitmapData, reference.bitmapData, actual.bytesPerRow * actual.pixelsHigh);
        printf("PAINT %lu UTF16 units, frame %.1f, full raster equal %d\n",
            (unsigned long)moxi_label_texts[i].length, height, fits);
        // A deliberately short frame must omit ink for multiline labels. This
        // negative control keeps the oracle from silently passing empty renders.
        if (fits && moxi_label_wraps[i] && height > moxi_label_font_sizes[i] * 2) {
            NSBitmapImageRep *shortened = moxi_replay_paint_label(i, 1, referenceHeight);
            fits = memcmp(shortened.bitmapData, reference.bitmapData,
                reference.bytesPerRow * reference.pixelsHigh) != 0;
        }
        return fits;
    }
    return 0;
}

// Count real foreground pixels inside the text editor, excluding its
// border and caret. Text metrics alone do not establish that it is visible.
int moxi_replay_input_ink(const char *text) {
    for (int i = 0; i < moxi_text_input_count; i++) {
        if (![moxi_text_input_texts[i] isEqualToString:@(text)]) continue;
        NSRect rect = NSInsetRect(moxi_text_input_frames[i], 6, 4);
        NSView *view = moxi_window.contentView;
        [view layoutSubtreeIfNeeded];
        [view displayIfNeeded];
        NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:rect];
        [view cacheDisplayInRect:rect toBitmapImageRep:bitmap];
        int ink = 0;
        for (NSInteger y = 0; y < bitmap.pixelsHigh; y++) {
            for (NSInteger x = 0; x < bitmap.pixelsWide; x++) {
                NSUInteger pixel[4] = {0};
                [bitmap getPixel:pixel atX:x y:y];
                if (pixel[0] > 190 && pixel[1] > 190 && pixel[2] > 190) ink++;
            }
        }
        printf("INPUT foreground pixels %d\n", ink);
        return ink;
    }
    return 0;
}

void moxi_replay_edit_last_character(const char *text) {
    // Exercise the actual focused AppKit field editor, including navigation.
    NSResponder *editor = moxi_window.firstResponder;
    [editor doCommandBySelector:@selector(moveToEndOfLine:)];
    [editor doCommandBySelector:@selector(deleteBackward:)];
    [(id<NSTextInputClient>)editor insertText:@(text) replacementRange:NSMakeRange(NSNotFound, 0)];
}


void moxi_replay_replace_field_text(const char *value) {
    NSTextView *editor = (NSTextView *)[moxi_window fieldEditor:YES forObject:moxi_canvas.nativeTextEditor];
    [editor insertText:@(value) replacementRange:NSMakeRange(0,editor.string.length)];
}

int moxi_replay_mounted_press(void *group,int controlID) {
    NSButton *button = (NSButton *)moxi_control(group,controlID);
    if (![button isKindOfClass:[NSButton class]] || !button.enabled) return 0;
    [button performClick:nil];
    return 1;
}
int moxi_replay_mounted_seek(void *group,int controlID,double value) {
    NSSlider *slider = (NSSlider *)moxi_control(group,controlID);
    if (![slider isKindOfClass:[NSSlider class]] || !slider.enabled) return 0;
    slider.doubleValue = value;
    return [slider sendAction:slider.action to:slider.target];
}
int moxi_replay_mounted_continuous(void *group,int controlID) {
    return [(NSSlider *)moxi_control(group,controlID) isContinuous];
}
int moxi_replay_mounted_selection(void *group,int controlID,int start,int end) {
    NSTextView *view = (NSTextView *)moxi_control(group,controlID);
    int actualStart, actualEnd;
    moxi_controls_selection(group,controlID,&actualStart,&actualEnd);
    return view.window.firstResponder == view && actualStart == start && actualEnd == end;
}
int moxi_replay_mounted_text(void *group,int controlID,const char *text) {
    return [[(NSTextView *)moxi_control(group,controlID) string] isEqualToString:@(text)];
}
int moxi_replay_window_shortcut(const char *key) {
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:moxi_window.windowNumber
        context:nil characters:@(key) charactersIgnoringModifiers:@(key) isARepeat:NO keyCode:0];
    return [moxi_window performKeyEquivalent:event];
}

uint64_t moxi_replay_thread_cpu_ns(void) {
    return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
}

void moxi_replay_scroll(float x, float y, float dx, float dy, int modifiers) {
    moxi_enqueue_event(MOXI_EVENT_SCROLL, 0, modifiers, 0, nil, -1, -1, x, y, dx, dy);
}
uintptr_t moxi_replay_image_identity(int resource_id) {
    int capacity = moxi_current_context()->tableCapacity;
    for (int i = 0; i < capacity; ++i) {
        if (moxi_registered_image_ids[i] == resource_id)
            return (uintptr_t)(__bridge void *)moxi_registered_images[i];
    }
    return 0;
}
void moxi_replay_resign_owner(uint64_t owner) {
    MoxiWindowState *selected = moxi_current_context();
    assert(moxi_window_select_instance(owner));
    NSWindow *window = moxi_window;
    MoxiWindowDelegate *delegate = moxi_delegate;
    moxi_active_context = selected;
    [delegate windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:window]];
}
int moxi_replay_pixel(float x, float y, double *rgb) {
    @autoreleasepool {
        NSView *view = moxi_window.contentView;
        [view displayIfNeeded];
        NSBitmapImageRep *b=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
        if (!b || !rgb) return 0;
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:b];
        double scale = b.pixelsWide/view.bounds.size.width;
        NSColor *color = [b colorAtX:(NSInteger)(x*scale) y:(NSInteger)(y*scale)];
        if (!color) return 0;
        rgb[0]=color.redComponent; rgb[1]=color.greenComponent; rgb[2]=color.blueComponent;
        return 1;
    }
}
