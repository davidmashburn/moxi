#import "macos_paragraph.h"
#import <CoreText/CoreText.h>
#include "button_state.h"
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <string.h>

@class MoxiWindowState;

@interface MoxiWindowDelegate : NSObject <NSWindowDelegate, NSMenuItemValidation>
@property(nonatomic, weak) MoxiWindowState *moxiOwner;
@property(nonatomic, strong) NSMutableArray<NSMenuItem *> *commandGroups;
- (void)detachCommands;
- (NSMenuItem *)commandForTarget:(int)target;
@end

@interface MoxiEditorClipView : NSView
@end
@implementation MoxiEditorClipView
- (BOOL)isFlipped { return YES; }
@end

@interface MoxiCanvasView : NSView <NSTextInputClient, NSTextFieldDelegate, NSTextViewDelegate>
@property(nonatomic, weak) MoxiWindowState *moxiOwner;
// Optional destination-side geometry for experimental composed content.
@property(nonatomic, copy) NSRect (^composedCharacterRect)(NSRange, NSRangePointer);
@property(nonatomic, strong) NSTextField *nativeTextEditor;
@property(nonatomic, strong) NSTextView *singleLineEditor;
@property(nonatomic, strong) MoxiEditorClipView *nativeTextEditorClip;
@property(nonatomic, strong) NSString *nativeTextEditorValue;
@property(nonatomic, assign) BOOL synchronizingNativeTextEditor;
// Private formula-editor opt-in; other native controls retain full-value events.
@property(nonatomic, strong) NSNumber *exactTextEditorKey;
@property(nonatomic, strong) NSScrollView *nativeMultilineScroll;
@property(nonatomic, strong) NSTextView *nativeMultilineEditor;
@property(nonatomic, copy) NSString *nativeMultilineValue;
@property(nonatomic) int nativeMultilineKey;
@property(nonatomic, strong) NSTrackingArea *moxiTrackingArea;
- (void)hideNativeTextEditor;
- (void)showNativeTextEditorForIndex:(int)index;
- (void)finishMoxiFrame;
- (BOOL)nativeTextEditorIsVisibleForIndex:(int)index;
@end

@interface MoxiCanvasView (MultilineEditor)
- (void)showNativeMultilineEditorForIndex:(int)index;
@end

@interface MoxiAccessibilityElement : NSAccessibilityElement
@property(nonatomic, weak) MoxiWindowState *moxiOwner;
@property(nonatomic) int moxiIdentifier;
@property(nonatomic) NSRect moxiLastPublishedFrame;
@property(nonatomic, strong) NSMutableArray *moxiChildren;
@end

/* Bounded per-kind slots and ordered entries. Fits the D03 1,000-visible-node
 * consumer (3,015 views), including selection/move overlays. Instance-owned
 * tables grow from the original 1024-entry baseline on valid demand. */
#define MOXI_MAX_DRAW_COMMANDS 4096
#define MOXI_MAX_CUSTOM_LINES 32768
#define MOXI_MAX_CUSTOM_CIRCLES 4096
#define MOXI_MAX_CUSTOM_RECTS 262144 /* 100k observations plus selection overlays */
#define MOXI_MAX_CUSTOM_TEXT 256
#define MOXI_MAX_CUSTOM_BITMAPS 64
#define MOXI_MAX_BITMAP_DIMENSION 4096
#define MOXI_EVENT_QUEUE_CAPACITY 64
#define MOXI_POINTER_DRAG_THRESHOLD 4.0f

#include "moxi_window_events.h"

#define MOXI_ACTION_PRESS 1
#define MOXI_ACTION_INCREMENT 2
#define MOXI_ACTION_DECREMENT 4
#define MOXI_ACTION_SELECT 8
#define MOXI_ACTION_EXPAND 16
#define MOXI_ACTION_COLLAPSE 32

#define MOXI_ROLE_LABEL 1
#define MOXI_ROLE_BUTTON 2
#define MOXI_ROLE_TEXT_INPUT 3
#define MOXI_ROLE_SPACER 4
#define MOXI_ROLE_CONTAINER 5
#define MOXI_ROLE_CHECKBOX 6
#define MOXI_ROLE_PROGRESS_INDICATOR 7
#define MOXI_ROLE_SLIDER 8
#define MOXI_ROLE_SWITCH 9
#define MOXI_ROLE_RADIO 10
#define MOXI_ROLE_IMAGE 11
#define MOXI_ROLE_TEXT_AREA 12
#define MOXI_ROLE_COMBO_BOX 13
#define MOXI_ROLE_LIST 14
#define MOXI_ROLE_TABLE 15
#define MOXI_ROLE_TREE 16
#define MOXI_ROLE_MENU 17
#define MOXI_ROLE_DIALOG 18
#define MOXI_ROLE_TAB_GROUP 19
#define MOXI_ROLE_CANVAS 20
#define MOXI_ROLE_SEPARATOR 21

typedef int (*MoxiLiveFrameFunction)(float, float, float, float);

// Shared only by a marked native commit and the exact evidence it queues.
@interface MoxiMarkedCommit : NSObject
@property(nonatomic) BOOL valid;
@end
@implementation MoxiMarkedCommit
@end

typedef struct {
    int kind;
    int key;
    int modifiers;
    int clickCount;
    int codepoint;
    int selectionStart;
    int selectionEnd;
    float x;
    float y;
    float scrollX;
    float scrollY;
    int target;
    int action;
    NSString *text;
    // Optional evidence only: the queued event itself stays a full value.
    NSString *exactBefore;
    NSString *exactReplacement;
    // Unready marked evidence must remain a full-value fallback at preparation.
    MoxiMarkedCommit *markedCommit;
    NSRange exactRange;
    int exactDropCount;
    uint64_t receivedAtNs;
} MoxiQueuedEvent;

static void moxi_clear_queued_text_edit(MoxiQueuedEvent *queued) {
    queued->exactBefore = nil;
    queued->exactReplacement = nil;
    queued->markedCommit = nil;
    queued->exactRange = NSMakeRange(0, 0);
    queued->exactDropCount = 0;
}

typedef struct {
    BOOL active;
    BOOL frameReady;
    int firstEventKind;
    int lastEventKind;
    int eventCount;
    int queueDepthAtPoll;
    uint64_t receiptNs;
    uint64_t dispatchStartNs;
    uint64_t dispatchEndNs;
    uint64_t sceneStartNs;
    uint64_t sceneEndNs;
    uint64_t frameReadyNs;
    uint64_t drawStartNs;
} MoxiNativeTiming;

typedef struct {
    NSString *text;
    NSRect frame;
    float fill[4];
    float textColor[4];
    float radius;
    float fontSize;
    float value;
    BOOL focused;
    BOOL hovered;
    BOOL pressed;
    BOOL enabled;
    BOOL clipEnabled;
    NSRect clipFrame;
} MoxiSliderSlot;

typedef struct {
    NSString *text;
    NSRect frame;
    float fill[4];
    float textColor[4];
    float radius;
    float fontSize;
    BOOL focused;
    BOOL hovered;
    BOOL pressed;
    BOOL enabled;
    BOOL checked;
    BOOL radio;
    BOOL clipEnabled;
    NSRect clipFrame;
} MoxiToggleSlot;

/*
 * Opt-in native timing for the real window path. This is deliberately kept
 * private to the native window and the workbench example. The logged draw
 * boundary is the final probe in -drawRect:, before trace I/O and return.
 * It measures CPU work in AppKit's view callback, not compositor presentation
 * or input-to-photon latency.
 */

typedef struct {
    NSString *text;
    NSRect frame;
    float fill[4];
    float textColor[4];
    float radius;
    float fontSize;
    int kind;
    BOOL focused;
    BOOL enabled;
    BOOL selected;
    BOOL expanded;
    BOOL clipEnabled;
    NSRect clipFrame;
} MoxiNativeWidgetSlot;

typedef struct {
    NSRect track;
    NSRect thumb;
    float trackColor[4];
    float thumbColor[4];
    float radius;
    BOOL visible;
    BOOL clipEnabled;
    NSRect clipFrame;
} MoxiScrollbarSlot;

static NSTask *moxi_demo_task;
static void *moxi_live_handle;
static MoxiLiveFrameFunction moxi_live_frame;
static void moxi_copy_color(float destination[4], float red, float green, float blue, float alpha);
#include "macos_window_state.h"

static uint64_t moxi_native_timing_now_ns(void) {
    static mach_timebase_info_data_t timebase;
    if (timebase.denom == 0) {
        (void)mach_timebase_info(&timebase);
    }
    uint64_t ticks = mach_absolute_time();
    return (ticks * (uint64_t)timebase.numer) / (uint64_t)timebase.denom;
}

static double moxi_native_timing_ms(uint64_t start, uint64_t end) {
    if (start == 0 || end < start) {
        return -1.0;
    }
    return (double)(end - start) / 1000000.0;
}

static BOOL moxi_native_timing_from_environment(void) {
    const char *value = getenv("MOXI_NATIVE_TIMING");
    const char *path = getenv("MOXI_NATIVE_TIMING_FILE");
    return (
        (value != NULL && value[0] != '\0' && strcmp(value, "0") != 0)
        || (path != NULL && path[0] != '\0')
    );
}

static void moxi_native_timing_reset(void) {
    memset(&moxi_native_timing, 0, sizeof(moxi_native_timing));
}

static void moxi_native_timing_close_output(void) {
    if (moxi_native_timing_output != NULL &&
        moxi_native_timing_output != stderr) {
        fclose(moxi_native_timing_output);
    }
    moxi_native_timing_output = NULL;
}

static void moxi_native_timing_configure_output(void) {
    moxi_native_timing_close_output();
    if (!moxi_native_timing_active) {
        return;
    }
    const char *path = getenv("MOXI_NATIVE_TIMING_FILE");
    if (path != NULL && path[0] != '\0') {
        moxi_native_timing_output = fopen(path, "a");
    }
}

static void moxi_native_timing_draw_started(void) {
    if (!moxi_native_timing_active || !moxi_native_timing.active ||
        !moxi_native_timing.frameReady) {
        return;
    }
    moxi_native_timing.drawStartNs = moxi_native_timing_now_ns();
}

static void moxi_native_timing_draw_completed(void) {
    if (!moxi_native_timing_active || !moxi_native_timing.active ||
        !moxi_native_timing.frameReady) {
        return;
    }
    uint64_t drawEndNs = moxi_native_timing_now_ns();
    FILE *output = moxi_native_timing_output == NULL
        ? stderr
        : moxi_native_timing_output;
    fprintf(
        output,
        "MOXI_NATIVE_TIMING first_event=%d last_event=%d events=%d queue_depth=%d "
        "queue_wait_ms=%.3f dispatch_layout_ms=%.3f scene_ms=%.3f "
        "scene_to_frame_ready_ms=%.3f frame_ready_to_drawRect_return_ms=%.3f "
        "drawRect_cpu_ms=%.3f "
        "receipt_to_drawRect_return_ms=%.3f receipt_ns=%llu "
        "dispatch_start_ns=%llu dispatch_end_ns=%llu scene_start_ns=%llu "
        "scene_end_ns=%llu frame_ready_ns=%llu draw_start_ns=%llu "
        "draw_end_ns=%llu\n",
        moxi_native_timing.firstEventKind,
        moxi_native_timing.lastEventKind,
        moxi_native_timing.eventCount,
        moxi_native_timing.queueDepthAtPoll,
        moxi_native_timing_ms(
            moxi_native_timing.receiptNs,
            moxi_native_timing.dispatchStartNs
        ),
        moxi_native_timing_ms(
            moxi_native_timing.dispatchStartNs,
            moxi_native_timing.dispatchEndNs
        ),
        moxi_native_timing_ms(
            moxi_native_timing.sceneStartNs,
            moxi_native_timing.sceneEndNs
        ),
        moxi_native_timing_ms(
            moxi_native_timing.sceneEndNs,
            moxi_native_timing.frameReadyNs
        ),
        moxi_native_timing_ms(
            moxi_native_timing.frameReadyNs,
            drawEndNs
        ),
        moxi_native_timing_ms(moxi_native_timing.drawStartNs, drawEndNs),
        moxi_native_timing_ms(moxi_native_timing.receiptNs, drawEndNs),
        (unsigned long long)moxi_native_timing.receiptNs,
        (unsigned long long)moxi_native_timing.dispatchStartNs,
        (unsigned long long)moxi_native_timing.dispatchEndNs,
        (unsigned long long)moxi_native_timing.sceneStartNs,
        (unsigned long long)moxi_native_timing.sceneEndNs,
        (unsigned long long)moxi_native_timing.frameReadyNs,
        (unsigned long long)moxi_native_timing.drawStartNs,
        (unsigned long long)drawEndNs
    );
    fflush(output);
    moxi_native_timing_reset();
}

static void moxi_queue_accessibility_action(int id, int action);
static void moxi_queue_semantic_action(int target, int action);
static void moxi_reset_custom_commands(void);
static void moxi_custom_paint_cache_discard(void);
static void moxi_custom_paint_cache_invalidate(void);

static void moxi_copy_color(float destination[4], float red, float green, float blue, float alpha) {
    destination[0] = red;
    destination[1] = green;
    destination[2] = blue;
    destination[3] = alpha;
}

static NSColor *moxi_color(const float color[4]) {
    return [NSColor colorWithCalibratedRed:color[0]
                                     green:color[1]
                                      blue:color[2]
                                     alpha:color[3]];
}

static CGFloat moxi_linear_channel(CGFloat value) {
    return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4);
}

static NSColor *moxi_switch_knob_color(const float track[4]) {
    CGFloat luminance = 0.2126 * moxi_linear_channel(track[0]) +
                        0.7152 * moxi_linear_channel(track[1]) +
                        0.0722 * moxi_linear_channel(track[2]);
    // Choose the greater contrast ratio against the painted track.
    return (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05)
        ? NSColor.blackColor : NSColor.whiteColor;
}

static void moxi_draw_control_text(
    NSString *text,
    NSRect frame,
    NSDictionary *attributes,
    NSTextAlignment alignment
) {
    if (text.length == 0 || frame.size.width <= 0.0 || frame.size.height <= 0.0) {
        return;
    }
    NSMutableDictionary *textAttributes = [attributes mutableCopy];
    NSMutableParagraphStyle *paragraph = [attributes[NSParagraphStyleAttributeName] mutableCopy];
    if (paragraph == nil) paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.alignment = alignment;
    textAttributes[NSParagraphStyleAttributeName] = paragraph;
    NSRect measured = [text boundingRectWithSize:NSMakeSize(frame.size.width, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
        attributes:textAttributes];
    NSRect textFrame = frame;
    textFrame.origin.y += MAX(0.0, (frame.size.height - ceil(measured.size.height)) * 0.5);
    // Keep oversized and wrapped titles inside the control, including when the
    // containing view did not submit a separate paint clip.
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(frame);
    [text drawInRect:textFrame withAttributes:textAttributes];
    [NSGraphicsContext restoreGraphicsState];
}

static BOOL moxi_custom_line_style_equal(int left, int right) {
    if (moxi_custom_line_widths[left] != moxi_custom_line_widths[right]) {
        return NO;
    }
    for (int component = 0; component < 4; component++) {
        if (moxi_custom_line_colors[left][component] !=
            moxi_custom_line_colors[right][component]) {
            return NO;
        }
    }
    return YES;
}

static void moxi_begin_clip(BOOL enabled, NSRect frame) {
    if (enabled) {
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(frame);
    }
}

static void moxi_end_clip(BOOL enabled) {
    if (enabled) {
        [NSGraphicsContext restoreGraphicsState];
    }
}

static void moxi_draw_scrollbars(void) {
    for (int i = 0; i < moxi_scrollbar_count; i++) {
        MoxiScrollbarSlot slot = moxi_scrollbar_slots[i];
        if (!slot.visible) {
            continue;
        }
        moxi_begin_clip(slot.clipEnabled, slot.clipFrame);
        [moxi_color(slot.trackColor) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:slot.track
                                          xRadius:slot.radius
                                          yRadius:slot.radius] fill];
        [moxi_color(slot.thumbColor) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:slot.thumb
                                          xRadius:slot.radius
                                          yRadius:slot.radius] fill];
        moxi_end_clip(slot.clipEnabled);
    }
}

static NSAccessibilityRole moxi_accessibility_role(int role) {
    switch (role) {
        case MOXI_ROLE_BUTTON:
            return NSAccessibilityButtonRole;
        case MOXI_ROLE_TEXT_INPUT:
            return NSAccessibilityTextFieldRole;
        case MOXI_ROLE_CONTAINER:
            return NSAccessibilityGroupRole;
        case MOXI_ROLE_CHECKBOX:
            return NSAccessibilityCheckBoxRole;
        case MOXI_ROLE_PROGRESS_INDICATOR:
            return NSAccessibilityProgressIndicatorRole;
        case MOXI_ROLE_SLIDER:
            return NSAccessibilitySliderRole;
        case MOXI_ROLE_SWITCH:
            /* Older AppKit SDKs do not publish a switch role. Keep the
             * interoperable checkbox role and expose the more precise role
             * description below. */
            return NSAccessibilityCheckBoxRole;
        case MOXI_ROLE_RADIO:
            return NSAccessibilityRadioButtonRole;
        case MOXI_ROLE_IMAGE:
            return NSAccessibilityImageRole;
        case MOXI_ROLE_TEXT_AREA:
            return NSAccessibilityTextAreaRole;
        case MOXI_ROLE_COMBO_BOX:
            return NSAccessibilityComboBoxRole;
        case MOXI_ROLE_LIST:
            return NSAccessibilityListRole;
        case MOXI_ROLE_TABLE:
            return NSAccessibilityTableRole;
        case MOXI_ROLE_TREE:
            return NSAccessibilityOutlineRole;
        case MOXI_ROLE_MENU:
            return NSAccessibilityMenuRole;
        case MOXI_ROLE_DIALOG:
            return NSAccessibilityWindowRole;
        case MOXI_ROLE_TAB_GROUP:
            return NSAccessibilityTabGroupRole;
        case MOXI_ROLE_CANVAS:
            return NSAccessibilityGroupRole;
        case MOXI_ROLE_SEPARATOR:
            return NSAccessibilitySplitterRole;
        case MOXI_ROLE_LABEL:
        default:
            return NSAccessibilityStaticTextRole;
    }
}

// Parent and snapshot comparisons use the first occurrence of an ID, while
// retained elements use the last. Keep these indexes local to publication.
typedef NSDictionary<NSNumber *, NSNumber *> MoxiAccessibilityIndex;
enum { MoxiAccessibilityIndexThreshold = 256 };

static MoxiAccessibilityIndex *moxi_accessibility_make_index(const int *ids, int count)
    __attribute__((ns_returns_retained)) {
    // Avoid building dictionaries for ordinary small snapshots.
    if (count < MoxiAccessibilityIndexThreshold ||
        moxi_accessibility_count < MoxiAccessibilityIndexThreshold) return nil;
    NSMutableDictionary *index = [[NSMutableDictionary alloc] initWithCapacity:count];
    if (index == nil) return nil;
    for (int i = count - 1; i >= 0; --i) index[@(ids[i])] = @(i);
    return index;
}

static int moxi_accessibility_find(MoxiAccessibilityIndex *index, const int *ids,
                                   int count, int identifier) {
    if (index != nil) {
        NSNumber *slot = index[@(identifier)];
        return slot == nil ? -1 : slot.intValue;
    }
    // Small scenes and unavailable indexes retain the original linear scan.
    for (int i = 0; i < count; i++) {
        if (ids[i] == identifier) return i;
    }
    return -1;
}

static int moxi_accessibility_index_for_id(int id) {
    return moxi_accessibility_find(nil, moxi_accessibility_ids, moxi_accessibility_count, id);
}

// Numeric IDs may be reused after an element leaves the published tree.
// Callbacks must still belong to this exact object, including after reordering.
static int moxi_accessibility_index_for_element(MoxiAccessibilityElement *element) {
    int index = moxi_accessibility_index_for_id(element.moxiIdentifier);
    return index >= 0 && moxi_accessibility_elements[index] == element ? index : -1;
}

static NSAccessibilityElement *moxi_accessibility_element_for_id(int id) {
    int slot = moxi_accessibility_index_for_id(id);
    return slot < 0 ? nil : moxi_accessibility_elements[slot];
}

static NSAccessibilityElement *moxi_accessibility_parent(MoxiAccessibilityIndex *index, int parentID) {
    if (index == nil) return moxi_accessibility_element_for_id(parentID);
    NSNumber *slot = index[@(parentID)];
    return slot == nil ? nil : moxi_accessibility_elements[slot.intValue];
}

static void moxi_accessibility_capture_previous(void) {
    [moxi_current_context() captureAccessibilitySnapshot];
}

static void moxi_accessibility_reset_storage(void) {
    [moxi_current_context() resetAccessibilitySlots];
    moxi_accessibility_count = 0;
    moxi_accessibility_focused_text_input = NO;
    if (!moxi_ordered_paint_enabled) moxi_retained_accessibility_elements = nil;
    moxi_accessibility_owned_elements = [NSMutableArray new];
    moxi_accessibility_root_children = [NSMutableArray new];
}

static void moxi_accessibility_build_elements(void) {
    if (moxi_canvas == nil) {
        return;
    }
    [moxi_accessibility_owned_elements removeAllObjects];
    [moxi_accessibility_root_children removeAllObjects];
    NSMutableDictionary *nextRetained = moxi_ordered_paint_enabled
        ? [[NSMutableDictionary alloc] initWithCapacity:moxi_accessibility_count] : nil;
    BOOL structureChanged = moxi_retained_accessibility_elements.count != (NSUInteger)moxi_accessibility_count;

    for (int i = 0; i < moxi_accessibility_count; i++) {
        NSRect screenFrame = NSAccessibilityFrameInView(
            moxi_canvas,
            moxi_accessibility_frames[i]
        );
        NSString *label = moxi_accessibility_labels[i] == nil
            ? @""
            : moxi_accessibility_labels[i];
        NSNumber *key = @(moxi_accessibility_ids[i]);
        MoxiAccessibilityElement *element = moxi_retained_accessibility_elements[key];
        BOOL reused = element != nil && [element.accessibilityRole isEqualToString:
            moxi_accessibility_role(moxi_accessibility_roles[i])];
        if (!reused) {
            element = [[MoxiAccessibilityElement alloc] init];
            element.moxiChildren = [[NSMutableArray alloc] init];
            element.accessibilityElement = YES;
            element.accessibilityRole = moxi_accessibility_role(moxi_accessibility_roles[i]);
            element.moxiIdentifier = moxi_accessibility_ids[i];
            element.accessibilityIdentifier = [NSString stringWithFormat:@"moxi-%d", moxi_accessibility_ids[i]];
            structureChanged = YES;
        }
        [element.moxiChildren removeAllObjects];
        // A moved element needs the AppKit setter anyway. Only pay for its
        // screen-space getter when we might be able to skip that setter.
        if (!reused || !NSEqualRects(element.moxiLastPublishedFrame, screenFrame) ||
            !NSEqualRects(element.accessibilityFrame, screenFrame)) {
            element.accessibilityFrame = screenFrame;
            element.moxiLastPublishedFrame = screenFrame;
        }
        if (!reused || ![element.accessibilityLabel isEqualToString:label])
            element.accessibilityLabel = label;
        if (!reused || element.accessibilityEnabled != moxi_accessibility_enabled[i])
            element.accessibilityEnabled = moxi_accessibility_enabled[i];
        // Focus getters read the published snapshot. Do not call the external
        // focus setter here: publication must never enqueue input feedback.
        if (!reused || element.accessibilitySelected != moxi_accessibility_selected[i])
            element.accessibilitySelected = moxi_accessibility_selected[i];
        NSString *value = moxi_accessibility_values[i] ?: @"";
        if (moxi_accessibility_roles[i] != MOXI_ROLE_TEXT_INPUT &&
            (!reused || ![element.accessibilityValue isEqual:value]))
            element.accessibilityValue = value;
        NSString *hint = moxi_accessibility_hints[i] ?: @"";
        if (!reused || ![element.accessibilityHelp isEqualToString:hint])
            element.accessibilityHelp = hint;
        moxi_accessibility_elements[i] = element;
        [moxi_accessibility_owned_elements addObject:element];
        if (nextRetained != nil) nextRetained[key] = element;
    }

    MoxiAccessibilityIndex *currentIndex = moxi_accessibility_make_index(
        moxi_accessibility_ids, moxi_accessibility_count);
    for (int i = 0; i < moxi_accessibility_count; i++) {
        NSAccessibilityElement *element = moxi_accessibility_elements[i];
        int parentID = moxi_accessibility_parent_ids[i];
        NSAccessibilityElement *parent = moxi_accessibility_parent(currentIndex, parentID);
        if (parent == nil) {
            if (element.accessibilityParent != moxi_canvas)
                [element setAccessibilityParent:moxi_canvas];
            [moxi_accessibility_root_children addObject:element];
        } else {
            if (element.accessibilityParent != parent)
                [element setAccessibilityParent:parent];
            if ([parent isKindOfClass:[MoxiAccessibilityElement class]]) {
                MoxiAccessibilityElement *parentElement =
                    (MoxiAccessibilityElement *)parent;
                [parentElement.moxiChildren addObject:element];
            }
        }
    }
    moxi_retained_accessibility_elements = nextRetained;
    [moxi_canvas setNeedsDisplay:YES];
    if (moxi_ordered_paint_enabled && structureChanged)
        NSAccessibilityPostNotification(moxi_canvas, NSAccessibilityLayoutChangedNotification);

    if (moxi_accessibility_has_previous_snapshot) {
        MoxiAccessibilityIndex *previousIndex = moxi_accessibility_make_index(
            moxi_previous_accessibility_ids, moxi_previous_accessibility_count);
        for (int i = 0; i < moxi_accessibility_count; i++) {
            int previous = moxi_accessibility_find(
                previousIndex, moxi_previous_accessibility_ids,
                moxi_previous_accessibility_count, moxi_accessibility_ids[i]);
            if (previous < 0 ||
                moxi_previous_accessibility_roles[previous] != moxi_accessibility_roles[i]) {
                if (moxi_accessibility_focused[i]) {
                    NSAccessibilityPostNotification(
                        moxi_accessibility_elements[i],
                        NSAccessibilityFocusedUIElementChangedNotification
                    );
                }
                continue;
            }
            NSString *previousValue = moxi_previous_accessibility_values[previous] == nil
                ? @""
                : moxi_previous_accessibility_values[previous];
            NSString *currentValue = moxi_accessibility_values[i] == nil
                ? @""
                : moxi_accessibility_values[i];
            BOOL scalarChanged =
                moxi_previous_accessibility_has_value_range[previous] !=
                    moxi_accessibility_has_value_range[i] ||
                moxi_previous_accessibility_value_min[previous] !=
                    moxi_accessibility_value_min[i] ||
                moxi_previous_accessibility_value_max[previous] !=
                    moxi_accessibility_value_max[i] ||
                moxi_previous_accessibility_value_now[previous] !=
                    moxi_accessibility_value_now[i];
            BOOL stateChanged =
                moxi_previous_accessibility_checked[previous] !=
                    moxi_accessibility_checked[i] ||
                moxi_previous_accessibility_expanded[previous] !=
                    moxi_accessibility_expanded[i] ||
                moxi_previous_accessibility_selected[previous] !=
                    moxi_accessibility_selected[i] ||
                scalarChanged;
            BOOL enabledChanged = moxi_previous_accessibility_enabled[previous] !=
                moxi_accessibility_enabled[i];
            if (![previousValue isEqualToString:currentValue] || stateChanged) {
                NSAccessibilityPostNotification(
                    moxi_accessibility_elements[i],
                    NSAccessibilityValueChangedNotification
                );
            }
            if (enabledChanged) {
                NSAccessibilityPostNotification(
                    moxi_accessibility_elements[i],
                    NSAccessibilityLayoutChangedNotification
                );
            }
            if (moxi_previous_accessibility_selected[previous] !=
                moxi_accessibility_selected[i]) {
                NSAccessibilityElement *parent = moxi_accessibility_parent(
                    currentIndex, moxi_accessibility_parent_ids[i]);
                NSAccessibilityPostNotification(
                    parent == nil ? moxi_canvas : parent,
                    NSAccessibilitySelectedChildrenChangedNotification
                );
            }
            if (moxi_previous_accessibility_focused[previous] !=
                moxi_accessibility_focused[i]) {
                NSAccessibilityPostNotification(
                    moxi_accessibility_elements[i],
                    NSAccessibilityFocusedUIElementChangedNotification
                );
            }
        }
    }
    moxi_accessibility_has_previous_snapshot = NO;
}

static NSUInteger moxi_utf16_index_for_codepoint(NSString *text, int cursor) {
    NSUInteger index = 0;
    int codepoints = 0;
    NSUInteger length = [text length];
    while (index < length && codepoints < cursor) {
        unichar value = [text characterAtIndex:index];
        if (value >= 0xD800 && value <= 0xDBFF && index + 1 < length) {
            unichar low = [text characterAtIndex:index + 1];
            if (low >= 0xDC00 && low <= 0xDFFF) {
                index += 2;
                codepoints += 1;
                continue;
            }
        }
        index += 1;
        codepoints += 1;
    }
    return index;
}

static int moxi_first_codepoint(NSString *text) {
    if ([text length] == 0) {
        return -1;
    }
    unichar high = [text characterAtIndex:0];
    if (high >= 0xD800 && high <= 0xDBFF && [text length] > 1) {
        unichar low = [text characterAtIndex:1];
        if (low >= 0xDC00 && low <= 0xDFFF) {
            return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
        }
    }
    return (int)high;
}

static BOOL moxi_has_pending_events(void) {
    return moxi_event_queue_count > 0;
}

static void moxi_wake_event_wait(void) {
    if (!moxi_waiting_for_event) return;
    /* AX and other run-loop callbacks can enqueue normalized input without
     * an NSEvent. Wake nextEventMatchingMask so Mojo can drain that input. */
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
        location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0
        context:nil subtype:0 data1:0 data2:0];
    [NSApp postEvent:wake atStart:NO];
}

static void moxi_reset_event_queue(void) {
    for (int i = 0; i < MOXI_EVENT_QUEUE_CAPACITY; i++) {
        moxi_event_queue[i].kind = MOXI_EVENT_NONE;
        moxi_event_queue[i].key = 0;
        moxi_event_queue[i].modifiers = 0;
        moxi_event_queue[i].codepoint = -1;
        moxi_event_queue[i].selectionStart = -1;
        moxi_event_queue[i].selectionEnd = -1;
        moxi_event_queue[i].x = 0.0;
        moxi_event_queue[i].y = 0.0;
        moxi_event_queue[i].scrollX = 0.0;
        moxi_event_queue[i].scrollY = 0.0;
        moxi_event_queue[i].target = -1;
        moxi_event_queue[i].action = -1;
        moxi_event_queue[i].text = nil;
        moxi_clear_queued_text_edit(&moxi_event_queue[i]);
        moxi_event_queue[i].receivedAtNs = 0;
    }
    moxi_event_queue_head = 0;
    moxi_event_queue_tail = 0;
    moxi_event_queue_count = 0;
    moxi_waiting_for_event = NO;
    moxi_event_dropped_count = 0;
    moxi_event_kind = MOXI_EVENT_NONE;
    moxi_event_key = 0;
    moxi_event_modifiers = 0;
    moxi_event_codepoint = -1;
    moxi_event_selection_start = -1;
    moxi_event_selection_end = -1;
    moxi_event_text_value = nil;
    moxi_event_x = 0.0;
    moxi_event_y = 0.0;
    moxi_event_scroll_x = 0.0;
    moxi_event_scroll_y = 0.0;
    moxi_event_target = -1;
    moxi_event_action = -1;
    moxi_current_event_receipt_ns = 0;
    moxi_current_event_queue_depth = 0;
}

static BOOL moxi_enqueue_event(
    int kind,
    int key,
    int modifiers,
    int codepoint,
    NSString *text,
    int selectionStart,
    int selectionEnd,
    float x,
    float y,
    float scrollX,
    float scrollY
) {
    if (moxi_event_queue_count >= MOXI_EVENT_QUEUE_CAPACITY) {
        moxi_event_dropped_count += 1;
        return NO;
    }
#ifdef MOXI_QUEUE_SLOT_WRITTEN
    MOXI_QUEUE_SLOT_WRITTEN(moxi_event_queue_tail);
#endif
    MoxiQueuedEvent *queued = &moxi_event_queue[moxi_event_queue_tail];
    moxi_clear_queued_text_edit(queued);
    queued->kind = kind;
    queued->key = key;
    queued->modifiers = modifiers;
    queued->clickCount = (kind == MOXI_EVENT_POINTER_DOWN || kind == MOXI_EVENT_POINTER_UP)
        ? moxi_event_click_count : 0;
    queued->codepoint = codepoint;
    queued->selectionStart = selectionStart;
    queued->selectionEnd = selectionEnd;
    queued->x = x;
    queued->y = y;
    queued->scrollX = scrollX;
    queued->scrollY = scrollY;
    queued->target = -1;
    queued->action = -1;
    queued->text = text == nil ? nil : [text copy];
    queued->receivedAtNs = moxi_native_timing_active
        ? moxi_native_timing_now_ns()
        : 0;
    moxi_event_queue_tail =
        (moxi_event_queue_tail + 1) % MOXI_EVENT_QUEUE_CAPACITY;
    moxi_event_queue_count += 1;
    if (moxi_event_queue_count == 1) moxi_wake_event_wait();
    return YES;
}

static void moxi_queue_event(int kind) {
    moxi_enqueue_event(
        kind,
        moxi_event_key,
        moxi_event_modifiers,
        moxi_event_codepoint,
        moxi_event_text_value,
        moxi_event_selection_start,
        moxi_event_selection_end,
        moxi_event_x,
        moxi_event_y,
        0.0,
        0.0
    );
}

static void moxi_queue_accessibility_action(int id, int action) {
    if (moxi_canvas == nil) {
        return;
    }
    for (int i = 0; i < moxi_accessibility_count; i++) {
        if (moxi_accessibility_ids[i] == id &&
            (moxi_accessibility_actions[i] & action) != 0 &&
            moxi_accessibility_enabled[i]) {
            /* AX already identified the stable semantic target. Preserve it
             * instead of converting the action into a coordinate click: the
             * custom canvas and the accessibility tree may use different
             * coordinate spaces (and neither should have to agree for AX
             * activation to work). */
            moxi_queue_semantic_action(id, action);
            return;
        }
    }
}

static void moxi_queue_semantic_action(int target, int action) {
    if (moxi_canvas == nil || target < 0) {
        return;
    }
    if (moxi_event_queue_count >= MOXI_EVENT_QUEUE_CAPACITY) {
        moxi_event_dropped_count += 1;
        return;
    }
#ifdef MOXI_QUEUE_SLOT_WRITTEN
    MOXI_QUEUE_SLOT_WRITTEN(moxi_event_queue_tail);
#endif
    MoxiQueuedEvent *queued = &moxi_event_queue[moxi_event_queue_tail];
    moxi_clear_queued_text_edit(queued);
    queued->kind = MOXI_EVENT_ACTION;
    queued->key = 0;
    queued->modifiers = 0;
    queued->clickCount = 0;
    queued->codepoint = -1;
    queued->selectionStart = -1;
    queued->selectionEnd = -1;
    queued->x = 0.0;
    queued->y = 0.0;
    queued->scrollX = 0.0;
    queued->scrollY = 0.0;
    queued->target = target;
    queued->action = action;
    queued->text = nil;
    queued->receivedAtNs = moxi_native_timing_active
        ? moxi_native_timing_now_ns()
        : 0;
    moxi_event_queue_tail =
        (moxi_event_queue_tail + 1) % MOXI_EVENT_QUEUE_CAPACITY;
    moxi_event_queue_count += 1;
    if (moxi_event_queue_count == 1) moxi_wake_event_wait();
}

static int moxi_event_modifiers_for_flags(NSEventModifierFlags flags) {
    int modifiers = 0;
    if ((flags & NSEventModifierFlagShift) != 0) {
        modifiers |= MOXI_MOD_SHIFT;
    }
    if ((flags & NSEventModifierFlagCommand) != 0) {
        modifiers |= MOXI_MOD_COMMAND;
    }
    if ((flags & NSEventModifierFlagControl) != 0) {
        modifiers |= MOXI_MOD_CONTROL;
    }
    if ((flags & NSEventModifierFlagOption) != 0) {
        modifiers |= MOXI_MOD_OPTION;
    }
    return modifiers;
}

// AppKit function characters and the portable event ABI use different values.
static int moxi_portable_key_for_character(unichar ch) {
    switch (ch) {
        case NSLeftArrowFunctionKey: return MOXI_KEY_LEFT;
        case NSRightArrowFunctionKey: return MOXI_KEY_RIGHT;
        case NSUpArrowFunctionKey: return MOXI_KEY_UP;
        case NSDownArrowFunctionKey: return MOXI_KEY_DOWN;
        case NSHomeFunctionKey: return MOXI_KEY_HOME;
        case NSEndFunctionKey: return MOXI_KEY_END;
        case NSF2FunctionKey: return MOXI_KEY_F2;
        case NSPageUpFunctionKey: return MOXI_KEY_PAGE_UP;
        case NSPageDownFunctionKey: return MOXI_KEY_PAGE_DOWN;
        case NSF6FunctionKey: return MOXI_KEY_F6;
        default: return ch;
    }
}

static void moxi_reset_commands(void) {
    moxi_ordered_paint_enabled = NO;
    moxi_ordered_paint_count = 0;
    moxi_current_context()->customSliceCount = 0;
    moxi_native_text_editor_seen = NO;
    [moxi_current_context() resetDrawSlots];
    moxi_label_count = 0;
    moxi_button_count = 0;
    moxi_checkbox_count = 0;
    moxi_progress_count = 0;
    moxi_text_input_count = 0;
    moxi_image_count = 0;
    moxi_slider_count = 0;
    moxi_toggle_count = 0;
    moxi_command_overflow_count = 0;
    moxi_current_clip_enabled = NO;
    moxi_current_clip_frame = NSZeroRect;
    moxi_active_text_input_index = -1;
    moxi_panel_count = 0;
    moxi_native_widget_count = 0;
    moxi_scrollbar_count = 0;
    /* A cache-enabled host may submit a table-only frame. Keep the last
     * custom command stream so a backing-size change can rebuild the retained
     * raster; begin_custom_paint() is the explicit replacement boundary. */
    if (!moxi_custom_paint_cache_enabled) {
        moxi_reset_custom_commands();
    }
    moxi_copy_color(moxi_surface_fill, 0.08, 0.10, 0.16, 1.0);
}

static void moxi_reset_custom_commands(void) {
    moxi_current_context()->scopedCustomPaint = NO;
    moxi_current_context()->sceneSRGB = NO;
    [moxi_current_context()->scopedCustomSlices setLength:0];
    moxi_custom_line_count = 0;
    moxi_custom_circle_count = 0;
    moxi_custom_rect_count = 0;
    moxi_custom_text_count = 0;
    for (int i = 0; i < moxi_custom_bitmap_count; i++) {
        moxi_custom_bitmaps[i] = nil;
    }
    moxi_custom_bitmap_count = 0;
    for (int i = 0; i < MOXI_MAX_CUSTOM_TEXT; i++) {
        moxi_custom_texts[i] = nil;
        moxi_current_context()->anchoredText[i] = nil;
        moxi_custom_text_frames[i] = NSZeroRect;
        moxi_copy_color(moxi_custom_text_colors[i], 1.0, 1.0, 1.0, 1.0);
        moxi_custom_text_font_sizes[i] = 14.0;
    }
    /* Rectangle slots are initialized when appended; reset only the count. */
    moxi_custom_clip_enabled = NO;
    moxi_custom_clip_frame = NSZeroRect;
}

static void moxi_custom_paint_cache_discard(void) {
    moxi_custom_paint_cache_bitmap = nil;
    moxi_custom_paint_cache_valid = NO;
    moxi_custom_paint_cache_bounds = NSZeroRect;
    moxi_custom_paint_cache_scale = 0.0;
}

static void moxi_custom_paint_cache_invalidate(void) {
    if (!moxi_custom_paint_cache_enabled) {
        return;
    }
    moxi_custom_paint_cache_valid = NO;
}

static NSUInteger moxi_advance_codepoint(NSString *text, NSUInteger index) {
    if (index + 1 < [text length]) {
        unichar high = [text characterAtIndex:index];
        unichar low = [text characterAtIndex:index + 1];
        if (high >= 0xD800 && high <= 0xDBFF && low >= 0xDC00 && low <= 0xDFFF) {
            return index + 2;
        }
    }
    return index + 1;
}

static int moxi_codepoint_index_for_utf16(NSString *text, NSUInteger target) {
    NSUInteger index = 0;
    int codepoints = 0;
    NSUInteger length = [text length];
    if (target > length) {
        target = length;
    }
    while (index < target) {
        NSUInteger next = moxi_advance_codepoint(text, index);
        if (next > target) {
            index = target;
            break;
        }
        index = next;
        codepoints += 1;
    }
    return codepoints;
}

static NSString *moxi_input_string(id value) {
    if ([value isKindOfClass:[NSAttributedString class]]) {
        return [(NSAttributedString *)value string];
    }
    if ([value isKindOfClass:[NSString class]]) {
        return (NSString *)value;
    }
    return @"";
}

static void moxi_queue_text_event(
    int kind,
    NSString *text,
    int selectionStart,
    int selectionEnd
) {
    moxi_enqueue_event(
        kind,
        0,
        moxi_interpreting_modifiers,
        moxi_first_codepoint(text),
        text,
        selectionStart,
        selectionEnd,
        0.0,
        0.0,
        0.0,
        0.0
    );
}

static void moxi_queue_text_event_for_target(
    int target,
    int kind,
    NSString *text,
    int selectionStart,
    int selectionEnd
) {
    if (!moxi_enqueue_event(
            kind,
            0,
            moxi_interpreting_modifiers,
            moxi_first_codepoint(text),
            text,
            selectionStart,
            selectionEnd,
            0.0,
            0.0,
            0.0,
            0.0)) {
        return;
    }
    int queuedIndex = (moxi_event_queue_tail + MOXI_EVENT_QUEUE_CAPACITY - 1) %
        MOXI_EVENT_QUEUE_CAPACITY;
    moxi_event_queue[queuedIndex].target = target;
}

static void moxi_queue_key_event(int key) {
    moxi_event_key = key;
    moxi_event_modifiers = moxi_interpreting_modifiers;
    moxi_queue_event(MOXI_EVENT_KEY_DOWN);
}

static BOOL moxi_queue_modified_enter(NSEvent *event) {
    NSString *chars = event.charactersIgnoringModifiers;
    int modifiers = moxi_event_modifiers_for_flags(event.modifierFlags);
    if (chars.length != 1 || [chars characterAtIndex:0] != MOXI_KEY_ENTER ||
        !(modifiers & (MOXI_MOD_COMMAND | MOXI_MOD_CONTROL))) return NO;
    moxi_interpreting_modifiers = modifiers;
    moxi_queue_key_event(MOXI_KEY_ENTER);
    moxi_interpreting_modifiers = 0;
    return YES;
}

static void moxi_clear_marked_text(void) {
    moxi_marked_text = nil;
    moxi_marked_selection_start = 0;
    moxi_marked_selection_end = 0;
}

static NSString *moxi_active_text_input_text(void) {
    if (moxi_active_text_input_index < 0 ||
        moxi_active_text_input_index >= moxi_text_input_count ||
        moxi_text_input_texts[moxi_active_text_input_index] == nil) {
        return @"";
    }
    return moxi_text_input_texts[moxi_active_text_input_index];
}

static NSRange moxi_active_selected_range(void) {
    if (moxi_active_text_input_index < 0 ||
        moxi_active_text_input_index >= moxi_text_input_count) {
        return NSMakeRange(0, 0);
    }
    NSString *text = moxi_active_text_input_text();
    NSUInteger start = moxi_utf16_index_for_codepoint(
        text,
        moxi_text_input_selection_starts[moxi_active_text_input_index]
    );
    NSUInteger end = moxi_utf16_index_for_codepoint(
        text,
        moxi_text_input_selection_ends[moxi_active_text_input_index]
    );
    return NSMakeRange(start, end - start);
}

static NSRect moxi_active_caret_rect_at_utf16(NSUInteger cursor) {
    if (moxi_canvas == nil ||
        moxi_canvas.window == nil ||
        moxi_active_text_input_index < 0 ||
        moxi_active_text_input_index >= moxi_text_input_count) {
        return NSZeroRect;
    }
    NSString *text = moxi_active_text_input_text();
    cursor = MIN(cursor, [text length]);
    NSString *prefix = [text substringToIndex:cursor];
    NSDictionary *attributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:
            moxi_text_input_font_sizes[moxi_active_text_input_index]],
    };
    NSRect frame = moxi_text_input_frames[moxi_active_text_input_index];
    CGFloat x = frame.origin.x + 10.0 + [prefix sizeWithAttributes:attributes].width;
    NSRect localRect = NSMakeRect(x, frame.origin.y + 6.0, 1.0, frame.size.height - 12.0);
    NSRect windowRect = [moxi_canvas convertRect:localRect toView:nil];
    return [moxi_canvas.window convertRectToScreen:windowRect];
}

void moxi_clipboard_set(const char *text) {
    @autoreleasepool {
        NSString *value = text == NULL
            ? @""
            : [NSString stringWithUTF8String:text];
        if (value == nil) {
            value = @"";
        }
        NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
        [pasteboard clearContents];
        [pasteboard setString:value forType:NSPasteboardTypeString];
    }
}

int moxi_clipboard_read_snapshot(void) {
    @autoreleasepool {
        moxi_clipboard_value = [[[NSPasteboard generalPasteboard]
            stringForType:NSPasteboardTypeString] copy] ?: @"";
        NSUInteger index = 0;
        int count = 0;
        while (index < moxi_clipboard_value.length) {
            index = moxi_advance_codepoint(moxi_clipboard_value,index);
            ++count;
        }
        return count;
    }
}

int moxi_clipboard_codepoint_at(int target) {
    @autoreleasepool {
        if (target < 0) return -1;
        NSString *value = moxi_clipboard_value ?: @"";

        NSUInteger index = 0;
        int current = 0;
        while (index < [value length] && current < target) {
            index = moxi_advance_codepoint(value, index);
            current += 1;
        }
        if (current != target || index >= [value length]) {
            return -1;
        }
        unichar high = [value characterAtIndex:index];
        if (high >= 0xD800 && high <= 0xDBFF && index + 1 < [value length]) {
            unichar low = [value characterAtIndex:index + 1];
            if (low >= 0xDC00 && low <= 0xDFFF) {
                return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
            }
        }
        return (int)high;
    }
}

@implementation MoxiAccessibilityElement
- (instancetype)init {
    self = [super init];
    if (self) {
        MoxiWindowState *owner = moxi_current_context();
        self.moxiOwner = owner;
    }
    return self;
}
static NSString * const MoxiAccessibilityChildrenInNavigationOrderAttribute =
    @"AXChildrenInNavigationOrder";

- (NSArray *)accessibilityChildren {
    MOXI_CALLBACK_SCOPE(return 0);
    return self.moxiChildren == nil ? @[] : self.moxiChildren;
}

- (NSArray *)accessibilityChildrenInNavigationOrder {
    MOXI_CALLBACK_SCOPE(return 0);
    return [self accessibilityChildren];
}

- (BOOL)isAccessibilityFocused {
    MOXI_CALLBACK_SCOPE(return 0);
    int index = moxi_accessibility_index_for_element(self);
    return index >= 0 && moxi_accessibility_focused[index];
}

- (void)setAccessibilityFocused:(BOOL)focused {
    MOXI_CALLBACK_SCOPE(return);
    int index = moxi_accessibility_index_for_element(self);
    if (index < 0 || !moxi_accessibility_enabled[index] ||
        moxi_accessibility_roles[index] != MOXI_ROLE_TEXT_INPUT) return;
    int queuedIndex = moxi_event_queue_tail;
    if (moxi_enqueue_event(MOXI_EVENT_FOCUS, focused ? 1 : 0, 0, -1,
        nil, -1, -1, 0, 0, 0, 0)) {
        moxi_event_queue[queuedIndex].target = self.moxiIdentifier;
    }
}

- (NSArray *)accessibilityAttributeNames {
    MOXI_CALLBACK_SCOPE(return 0);
    NSMutableArray *names = [[super accessibilityAttributeNames] mutableCopy];
    if (names == nil) {
        names = [NSMutableArray array];
    }
    NSArray *semanticNames = @[
        NSAccessibilityTitleAttribute,
        NSAccessibilityRoleAttribute,
        NSAccessibilityRoleDescriptionAttribute,
        NSAccessibilityEnabledAttribute,
        NSAccessibilityFocusedAttribute,
        NSAccessibilitySelectedAttribute,
        NSAccessibilityValueAttribute,
        NSAccessibilityHelpAttribute,
        NSAccessibilityExpandedAttribute,
        NSAccessibilityMinValueAttribute,
        NSAccessibilityMaxValueAttribute,
        NSAccessibilitySelectedChildrenAttribute,
        NSAccessibilityVisibleChildrenAttribute,
        NSAccessibilityHiddenAttribute,
    ];
    for (NSString *name in semanticNames) {
        if (![names containsObject:name]) {
            [names addObject:name];
        }
    }
    return names;
}

- (id)accessibilityAttributeValue:(NSAccessibilityAttributeName)attribute {
    MOXI_CALLBACK_SCOPE(return 0);
    if ([attribute isEqualToString:NSAccessibilityFocusedAttribute]) {
        return @([self isAccessibilityFocused]);
    }
    if ([attribute isEqualToString:NSAccessibilityChildrenAttribute] ||
        [attribute isEqualToString:MoxiAccessibilityChildrenInNavigationOrderAttribute]) {
        return [self accessibilityChildren];
    }
    if ([attribute isEqualToString:NSAccessibilityVisibleChildrenAttribute]) {
        return [self accessibilityChildren];
    }
    if ([attribute isEqualToString:NSAccessibilitySelectedChildrenAttribute]) {
        NSMutableArray *selected = [NSMutableArray array];
        for (MoxiAccessibilityElement *child in [self accessibilityChildren]) {
            id selectedValue = [child accessibilityAttributeValue:
                NSAccessibilitySelectedAttribute];
            if ([selectedValue boolValue]) {
                [selected addObject:child];
            }
        }
        return selected;
    }
    int index = moxi_accessibility_index_for_element(self);
    if (index >= 0) {
        int role = moxi_accessibility_roles[index];
        if ([attribute isEqualToString:NSAccessibilityTitleAttribute]) {
            return moxi_accessibility_labels[index] == nil
                ? @""
                : moxi_accessibility_labels[index];
        }
        if ([attribute isEqualToString:NSAccessibilityRoleAttribute]) {
            return moxi_accessibility_role(role);
        }
        if ([attribute isEqualToString:NSAccessibilityRoleDescriptionAttribute]) {
            if (role == MOXI_ROLE_SWITCH) {
                return @"switch";
            }
            return NSAccessibilityRoleDescription(moxi_accessibility_role(role), nil);
        }
        if ([attribute isEqualToString:NSAccessibilityEnabledAttribute]) {
            return @(moxi_accessibility_enabled[index]);
        }
        if ([attribute isEqualToString:NSAccessibilityFocusedAttribute]) {
            return @(moxi_accessibility_focused[index]);
        }
        if ([attribute isEqualToString:NSAccessibilitySelectedAttribute]) {
            return @(moxi_accessibility_selected[index]);
        }
        if ([attribute isEqualToString:NSAccessibilityExpandedAttribute]) {
            return @(moxi_accessibility_expanded[index]);
        }
        if ([attribute isEqualToString:NSAccessibilityHiddenAttribute]) {
            return @(role == MOXI_ROLE_DIALOG && !moxi_accessibility_expanded[index]);
        }
        if ([attribute isEqualToString:NSAccessibilityValueAttribute]) {
            if (role == MOXI_ROLE_CHECKBOX || role == MOXI_ROLE_SWITCH ||
                role == MOXI_ROLE_RADIO) {
                return @(moxi_accessibility_checked[index]);
            }
            if (moxi_accessibility_has_value_range[index]) {
                return @(moxi_accessibility_value_now[index]);
            }
            return moxi_accessibility_values[index] == nil
                ? @""
                : moxi_accessibility_values[index];
        }
        if ([attribute isEqualToString:NSAccessibilityMinValueAttribute] &&
            moxi_accessibility_has_value_range[index]) {
            return @(moxi_accessibility_value_min[index]);
        }
        if ([attribute isEqualToString:NSAccessibilityMaxValueAttribute] &&
            moxi_accessibility_has_value_range[index]) {
            return @(moxi_accessibility_value_max[index]);
        }
        if ([attribute isEqualToString:NSAccessibilityHelpAttribute]) {
            return moxi_accessibility_hints[index] == nil
                ? @""
                : moxi_accessibility_hints[index];
        }
    }
    return [super accessibilityAttributeValue:attribute];
}

- (NSArray *)accessibilityActionNames {
    MOXI_CALLBACK_SCOPE(return 0);
    int index = moxi_accessibility_index_for_element(self);
    if (index < 0 || !self.accessibilityEnabled) {
        return @[];
    }
    int actions = moxi_accessibility_actions[index];
    NSMutableArray *names = [NSMutableArray array];
    if ((actions & MOXI_ACTION_PRESS) != 0) {
        [names addObject:@"AXPress"];
    }
    if ((actions & MOXI_ACTION_INCREMENT) != 0) {
        [names addObject:@"AXIncrement"];
    }
    if ((actions & MOXI_ACTION_DECREMENT) != 0) {
        [names addObject:@"AXDecrement"];
    }
    if ((actions & MOXI_ACTION_SELECT) != 0) {
        [names addObject:@"AXPick"];
    }
    if ((actions & MOXI_ACTION_EXPAND) != 0) {
        [names addObject:@"AXExpand"];
    }
    if ((actions & MOXI_ACTION_COLLAPSE) != 0) {
        [names addObject:@"AXCollapse"];
    }
    return names;
}

- (BOOL)accessibilityIsAttributeSettable:(NSAccessibilityAttributeName)attribute {
    MOXI_CALLBACK_SCOPE(return 0);
    int index = moxi_accessibility_index_for_element(self);
    if (index >= 0 &&
        moxi_accessibility_roles[index] == MOXI_ROLE_TEXT_INPUT &&
        ([attribute isEqualToString:NSAccessibilityValueAttribute] ||
         [attribute isEqualToString:NSAccessibilityFocusedAttribute])) {
        return moxi_accessibility_enabled[index];
    }
    // NSAccessibilityElement does not implement this legacy setter query.
    return NO;
}

- (void)accessibilitySetValue:(id)value
                  forAttribute:(NSAccessibilityAttributeName)attribute {
    MOXI_CALLBACK_SCOPE(return);
    int index = moxi_accessibility_index_for_element(self);
    // Retained accessibility clients may call an element after root reset.
    // It no longer belongs to the published tree; do not invoke superclass
    // attribute mutation for this retired target.
    if (index < 0) return;
    if ([attribute isEqualToString:NSAccessibilityFocusedAttribute]) {
        [self setAccessibilityFocused:[value boolValue]];
        return;
    }
    if (moxi_accessibility_roles[index] != MOXI_ROLE_TEXT_INPUT ||
        ![attribute isEqualToString:NSAccessibilityValueAttribute] ||
        !moxi_accessibility_enabled[index]) {
        // Unsupported or disabled setters are no-ops; the superclass has no
        // implementation of the legacy attribute setter.
        return;
    }

    NSString *next = moxi_input_string(value);
    NSString *current = moxi_accessibility_values[index] == nil
        ? @""
        : moxi_accessibility_values[index];
    moxi_queue_text_event_for_target(
        self.moxiIdentifier,
        MOXI_EVENT_TEXT_INPUT,
        next,
        0,
        moxi_codepoint_index_for_utf16(current, [current length])
    );
}

- (void)accessibilityPerformAction:(NSString *)action {
    MOXI_CALLBACK_SCOPE(return);
    int index = moxi_accessibility_index_for_element(self);
    if (index < 0 || !self.accessibilityEnabled) {
        return;
    }
    int actions = moxi_accessibility_actions[index];
    if ([action isEqualToString:@"AXPress"] &&
        (actions & MOXI_ACTION_PRESS) != 0) {
        moxi_queue_accessibility_action(self.moxiIdentifier, MOXI_ACTION_PRESS);
    } else if ([action isEqualToString:@"AXPick"] &&
               (actions & MOXI_ACTION_SELECT) != 0) {
        moxi_queue_accessibility_action(self.moxiIdentifier, MOXI_ACTION_SELECT);
    } else if ([action isEqualToString:@"AXIncrement"] &&
               (actions & MOXI_ACTION_INCREMENT) != 0) {
        moxi_queue_semantic_action(self.moxiIdentifier, MOXI_ACTION_INCREMENT);
    } else if ([action isEqualToString:@"AXDecrement"] &&
               (actions & MOXI_ACTION_DECREMENT) != 0) {
        moxi_queue_semantic_action(self.moxiIdentifier, MOXI_ACTION_DECREMENT);
    } else if ([action isEqualToString:@"AXExpand"] &&
               (actions & MOXI_ACTION_EXPAND) != 0) {
        moxi_queue_semantic_action(self.moxiIdentifier, MOXI_ACTION_EXPAND);
    } else if ([action isEqualToString:@"AXCollapse"] &&
               (actions & MOXI_ACTION_COLLAPSE) != 0) {
        moxi_queue_semantic_action(self.moxiIdentifier, MOXI_ACTION_COLLAPSE);
    }
}

- (BOOL)accessibilityPerformPress {
    MOXI_CALLBACK_SCOPE(return 0);
    int index = moxi_accessibility_index_for_element(self);
    if (index >= 0 &&
        (moxi_accessibility_actions[index] & MOXI_ACTION_PRESS) != 0 &&
        self.accessibilityEnabled) {
        moxi_queue_accessibility_action(self.moxiIdentifier, MOXI_ACTION_PRESS);
        return YES;
    }
    return NO;
}
@end

static void moxi_update_surface_metrics(void);

// Evidence for one implicit-selection composition. A later stage must replace
// the entire draft to authorize exact commit. A confined partial update can
// still establish the extent to discard on cancellation in the same session.
typedef NS_ENUM(NSUInteger, MoxiMarkedEditPhase) {
    MoxiMarkedEditIdle,
    MoxiMarkedEditDraft,
    MoxiMarkedEditRestoreRequested,
    MoxiMarkedEditRestoring,
    MoxiMarkedEditClearing,
    MoxiMarkedEditRestoreInsertion,
    MoxiMarkedEditReinserting,
    MoxiMarkedEditRestored,
    MoxiMarkedEditCommit,
};
@interface MoxiMarkedEdit : NSObject
@property(nonatomic, weak) MoxiCanvasView *canvas;
@property(nonatomic, weak) MoxiWindowState *owner;
@property(nonatomic, copy) NSNumber *key;
@property(nonatomic, copy) NSString *base;
@property(nonatomic) NSRange origin;
@property(nonatomic, copy) NSString *draft;
@property(nonatomic) NSRange draftRange;
@property(nonatomic) BOOL cancellationOnly;
@property(nonatomic) MoxiMarkedEditPhase phase;
@property(nonatomic, copy) NSString *stageBefore;
@property(nonatomic, copy) NSString *stageReplacement;
@property(nonatomic) NSRange stageRange;
@property(nonatomic) NSUInteger callbacks;
@property(nonatomic) BOOL queued;
@property(nonatomic) BOOL unmarking;
@property(nonatomic, strong) MoxiMarkedCommit *commit;
@end
@implementation MoxiMarkedEdit
@end

// AppKit registers the deletion of a selected span on the first mark, then
// registers the insertion on unmark. Restoring textStorage alone leaves both
// operations in history with ranges that refer to the provisional string.
@interface MoxiFieldEditor : NSTextView
@property(nonatomic, weak) MoxiCanvasView *canvas;
@property(nonatomic, strong) NSUndoManager *fieldHistory;
@property(nonatomic, copy) NSString *beforeMark;
@property(nonatomic, strong) MoxiMarkedEdit *markedEdit;
@property(nonatomic) BOOL markedOperationActive;
// An ordinary nested frame uses its own live edit evidence while remembering
// the marked ancestor, whose invalidated proof must never be recreated below it.
@property(nonatomic) BOOL enclosingMarkedOperation;
@property(nonatomic) BOOL markedCallbackActive;
// Exists only inside an ordinary native insert/delete call. The authoritative
// shouldChange range is accepted only if the resulting full value validates it.
@property(nonatomic) BOOL capturingExactEdit;
// Only NSNotFound insertion may authorize replacing the whole old selection.
@property(nonatomic, strong) NSValue *exactInsertionSelection;
@property(nonatomic, copy) NSString *exactBefore;
@property(nonatomic, copy) NSString *exactAfter;
@property(nonatomic, copy) NSString *exactReplacement;
@property(nonatomic) NSRange exactRange;
@property(nonatomic) int exactKey;
- (void)clearExactEdit;
- (void)invalidateMarkedEdit;
- (BOOL)isCurrentMarkedEdit:(MoxiMarkedEdit *)edit;
- (BOOL)hasCurrentMarkedOwner:(MoxiMarkedEdit *)edit;
- (BOOL)isRestoringMarkedEdit:(MoxiMarkedEdit *)edit;
- (BOOL)forwardRestoringText:(id)value clearing:(BOOL)clearing operation:(void (^)(void))operation;
- (void)commitText:(id)value replacementRange:(NSRange)range unmark:(BOOL)unmark;
- (NSRange)discardDraft;
@end
@implementation MoxiFieldEditor
- (void)clearExactEdit {
    self.exactBefore = nil;
    self.exactAfter = nil;
    self.exactReplacement = nil;
}

- (void)invalidateMarkedEdit {
    self.markedEdit = nil;
    if (self.markedOperationActive) {
        self.capturingExactEdit = NO;
        [self clearExactEdit];
    }
}

- (BOOL)hasCurrentMarkedOwner:(MoxiMarkedEdit *)edit {
    MoxiCanvasView *canvas = self.canvas;
    MoxiWindowState *owner = edit.owner;
    NSString *committed = edit.queued
        ? [edit.base stringByReplacingCharactersInRange:edit.stageRange withString:edit.stageReplacement]
        : edit.base;
    if (!edit || self.markedEdit != edit || !owner || owner->retired ||
        canvas != edit.canvas || canvas.moxiOwner != owner ||
        self.undoManager.isUndoing ||
        self.undoManager.isRedoing || self.window != canvas.window ||
        self.window.firstResponder != self || canvas.nativeTextEditor.hidden ||
        canvas.nativeTextEditor.currentEditor != self ||
        ![canvas.exactTextEditorKey isEqualToNumber:edit.key] ||
        ![canvas.nativeTextEditorValue isEqualToString:committed]) return NO;
    __attribute__((cleanup(moxi_restore_context))) MoxiWindowState *previousContext = moxi_active_context;
    moxi_active_context = owner;
    return edit.key.intValue == moxi_retained_text_editor_key;
}

- (BOOL)isCurrentMarkedEdit:(MoxiMarkedEdit *)edit {
    return !self.canvas.synchronizingNativeTextEditor && [self hasCurrentMarkedOwner:edit];
}

- (BOOL)isRestoringMarkedEdit:(MoxiMarkedEdit *)edit {
    return self.markedOperationActive && edit.unmarking &&
        self.canvas.synchronizingNativeTextEditor && [self hasCurrentMarkedOwner:edit] &&
        [self.beforeMark isEqualToString:edit.base] && !self.capturingExactEdit;
}

// AppKit's unmark clears the current mark, then inserts its saved marked span.
// Each forwarding frame admits exactly one observed callback. A callback or
// observer reentering either method sees an in-flight phase and invalidates it.
- (BOOL)forwardRestoringText:(id)value clearing:(BOOL)clearing operation:(void (^)(void))operation {
    MoxiMarkedEdit *edit = self.markedEdit;
    if (!edit.unmarking) return NO;
    MoxiMarkedEditPhase ready = clearing ? MoxiMarkedEditRestoring : MoxiMarkedEditRestoreInsertion;
    if (![self isRestoringMarkedEdit:edit] || self.markedCallbackActive || edit.phase != ready ||
        ![moxi_input_string(value) isEqualToString:edit.stageReplacement] ||
        ![self.string isEqualToString:edit.stageBefore] ||
        (clearing ? (!self.hasMarkedText || !NSEqualRanges(self.markedRange, edit.draftRange))
                  : self.hasMarkedText)) {
        [self invalidateMarkedEdit];
        return NO;
    }
    NSString *after = [edit.stageBefore stringByReplacingCharactersInRange:edit.stageRange
                                                               withString:edit.stageReplacement];
    edit.phase = clearing ? MoxiMarkedEditClearing : MoxiMarkedEditReinserting;
    edit.callbacks = 0;
    [self clearExactEdit];
    NSUndoManager *manager = clearing ? self.undoManager : nil;
    [manager disableUndoRegistration];
    BOOL finished = NO;
    @try { operation(); finished = YES; }
    @finally {
        [manager enableUndoRegistration];
        if (finished && [self isRestoringMarkedEdit:edit] && edit.callbacks == 1 &&
            !self.hasMarkedText && [self.string isEqualToString:after]) {
            if (clearing) {
                edit.phase = MoxiMarkedEditRestoreInsertion;
                edit.stageBefore = after;
                edit.stageRange = NSMakeRange(edit.draftRange.location, 0);
                edit.stageReplacement = [edit.draft substringWithRange:edit.draftRange];
            } else edit.phase = MoxiMarkedEditRestored;
        } else [self invalidateMarkedEdit];
        [self clearExactEdit];
    }
    return YES;
}

- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)replacement {
    [self clearExactEdit];
    MoxiMarkedEdit *edit = self.markedEdit;
    NSString *observedBefore = edit ? [self.string copy] : nil;
    BOOL previousCallback = self.markedCallbackActive;
    self.markedCallbackActive = YES;
    if (previousCallback && self.markedOperationActive) [self invalidateMarkedEdit];
    BOOL accepted;
    @try { accepted = [super shouldChangeTextInRange:range replacementString:replacement]; }
    @finally { self.markedCallbackActive = previousCallback; }
    if (edit) {
        BOOL restoring = edit.phase == MoxiMarkedEditClearing || edit.phase == MoxiMarkedEditReinserting;
        // A callback establishes the range; the resulting string only validates it.
        if (!self.markedOperationActive ||
            !(restoring ? [self isRestoringMarkedEdit:edit] : [self isCurrentMarkedEdit:edit]) ||
            (!restoring && edit.phase != MoxiMarkedEditDraft && edit.phase != MoxiMarkedEditCommit) ||
            !accepted || ++edit.callbacks != 1 ||
            !NSEqualRanges(range, edit.stageRange) ||
            ![replacement isEqualToString:edit.stageReplacement] ||
            ![observedBefore isEqualToString:edit.stageBefore] ||
            ![self.string isEqualToString:observedBefore]) [self invalidateMarkedEdit];
    }
    MoxiCanvasView *canvas = self.canvas;
    MoxiWindowState *owner = canvas.moxiOwner;
    if (!accepted || !owner || owner->retired || !self.capturingExactEdit ||
        self.undoManager.isUndoing || self.undoManager.isRedoing ||
        canvas.synchronizingNativeTextEditor || self.hasMarkedText || self.beforeMark ||
        !canvas.exactTextEditorKey || !replacement ||
        self.window.firstResponder != self || canvas.nativeTextEditor.currentEditor != self)
        return accepted;
    __attribute__((cleanup(moxi_restore_context))) MoxiWindowState *previousContext = moxi_active_context;
    moxi_active_context = owner;
    NSString *before = canvas.nativeTextEditorValue;
    if (canvas.exactTextEditorKey.intValue != moxi_retained_text_editor_key ||
        !before || ![self.string isEqualToString:before] ||
        range.location == NSNotFound || range.location > before.length ||
        range.length > before.length - range.location ||
        (range.location == 0 && range.length == before.length &&
         (!self.exactInsertionSelection ||
          !NSEqualRanges(range,self.exactInsertionSelection.rangeValue)))) return accepted;
    int start = moxi_codepoint_index_for_utf16(before, range.location);
    int end = moxi_codepoint_index_for_utf16(before, NSMaxRange(range));
    if (moxi_utf16_index_for_codepoint(before,start) != range.location ||
        moxi_utf16_index_for_codepoint(before,end) != NSMaxRange(range)) return accepted;
    self.exactBefore = before;
    self.exactAfter = [before stringByReplacingCharactersInRange:range withString:replacement];
    self.exactReplacement = replacement;
    self.exactRange = range;
    self.exactKey = moxi_retained_text_editor_key;
    return accepted;
}

// Capture only observed edits within these native deletion commands. Nested
// commands preserve the enclosing scope; all existing evidence checks still apply.
- (void)captureExactDeletion:(void (^)(void))deletion {
    BOOL previous = self.capturingExactEdit;
    BOOL previousOperation = self.markedOperationActive;
    BOOL previousEnclosing = self.enclosingMarkedOperation;
    [self invalidateMarkedEdit];
    self.enclosingMarkedOperation = previousEnclosing || previousOperation;
    self.markedOperationActive = self.hasMarkedText || self.beforeMark != nil;
    NSValue *previousSelection = self.exactInsertionSelection;
    self.exactInsertionSelection = nil;
    self.capturingExactEdit = !self.markedOperationActive;
    [self clearExactEdit];
    @try { deletion(); }
    @finally {
        self.markedOperationActive = previousOperation;
        self.enclosingMarkedOperation = previousEnclosing;
        self.capturingExactEdit = !previousOperation && previous;
        self.exactInsertionSelection = previousSelection;
        [self clearExactEdit];
    }
}

- (void)deleteBackward:(id)sender {
    [self captureExactDeletion:^{ [super deleteBackward:sender]; }];
}

- (void)deleteForward:(id)sender {
    [self captureExactDeletion:^{ [super deleteForward:sender]; }];
}

- (void)deleteWordBackward:(id)sender {
    [self captureExactDeletion:^{ [super deleteWordBackward:sender]; }];
}

- (void)deleteWordForward:(id)sender {
    [self captureExactDeletion:^{ [super deleteWordForward:sender]; }];
}

- (void)deleteToBeginningOfLine:(id)sender {
    [self captureExactDeletion:^{ [super deleteToBeginningOfLine:sender]; }];
}

- (void)deleteToEndOfLine:(id)sender {
    [self captureExactDeletion:^{ [super deleteToEndOfLine:sender]; }];
}

- (void)deleteToBeginningOfParagraph:(id)sender {
    [self captureExactDeletion:^{ [super deleteToBeginningOfParagraph:sender]; }];
}

- (void)deleteToEndOfParagraph:(id)sender {
    [self captureExactDeletion:^{ [super deleteToEndOfParagraph:sender]; }];
}

// A custom field editor otherwise shares the window's undo stack, including
// other controls. Keep history local to the active field session.
- (NSUndoManager *)undoManager {
    if (!_fieldHistory) {
        _fieldHistory = [NSUndoManager new];
        for (NSNotificationName name in @[NSUndoManagerDidUndoChangeNotification,
                                         NSUndoManagerDidRedoChangeNotification]) {
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(historyChanged:)
                                                       name:name object:_fieldHistory];
        }
    }
    return _fieldHistory;
}

// AppKit empties a detached field editor's storage. Its private undo manager
// must not replay ranges from that session against the now-empty string.
- (void)viewDidMoveToWindow {
    [self invalidateMarkedEdit];
    [super viewDidMoveToWindow];
    if (!self.window) {
        [_fieldHistory removeAllActions];
        self.beforeMark = nil;
    }
}

- (BOOL)resignFirstResponder {
    [self invalidateMarkedEdit];
    return [super resignFirstResponder];
}

- (void)undo:(id)sender {
    if (self.hasMarkedText && [self discardDraft].location == NSNotFound) return;
    [self invalidateMarkedEdit];
    [self.undoManager undo];
}

- (void)redo:(id)sender {
    if (self.hasMarkedText && [self discardDraft].location == NSNotFound) return;
    [self invalidateMarkedEdit];
    [self.undoManager redo];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(undo:)) return self.undoManager.canUndo;
    if (item.action == @selector(redo:)) return self.undoManager.canRedo;
    return [super validateMenuItem:item];
}

- (void)historyChanged:(NSNotification *)notification {
    [self invalidateMarkedEdit];
    if (self.window.firstResponder == self) [self didChangeText];
}

- (void)setMarkedText:(id)value selectedRange:(NSRange)selection replacementRange:(NSRange)replacement {
    if ([self forwardRestoringText:value clearing:YES operation:^{
            [super setMarkedText:value selectedRange:selection replacementRange:replacement];
        }]) return;
    BOOL previousOperation = self.markedOperationActive;
    BOOL nestedOperation = previousOperation || self.enclosingMarkedOperation;
    BOOL first = !self.hasMarkedText;
    if (nestedOperation || first) [self invalidateMarkedEdit];
    // Capture the live field, even when the model has not polled its last edit.
    if (first) self.beforeMark = self.string;
    self.markedOperationActive = YES;
    self.capturingExactEdit = NO;
    MoxiMarkedEdit *edit = self.markedEdit;
    if (!nestedOperation && first && replacement.location == NSNotFound &&
        self.selectedRanges.count == 1) {
        NSRange origin = self.selectedRange;
        NSString *base = self.beforeMark;
        if (origin.location != NSNotFound && origin.location <= base.length &&
            origin.length <= base.length - origin.location &&
            moxi_utf16_index_for_codepoint(base, moxi_codepoint_index_for_utf16(base, origin.location)) == origin.location &&
            moxi_utf16_index_for_codepoint(base, moxi_codepoint_index_for_utf16(base, NSMaxRange(origin))) == NSMaxRange(origin)) {
            edit = [MoxiMarkedEdit new];
            edit.canvas = self.canvas;
            edit.owner = self.canvas.moxiOwner;
            edit.key = self.canvas.exactTextEditorKey;
            edit.base = base;
            edit.origin = origin;
            edit.draft = base;
            edit.draftRange = origin;
            self.markedEdit = edit;
        }
    }
    BOOL implicit = replacement.location == NSNotFound;
    BOOL confined = !first && !implicit && replacement.location >= edit.draftRange.location &&
        replacement.location < NSMaxRange(edit.draftRange) && replacement.length > 0 &&
        replacement.length < edit.draftRange.length &&
        replacement.length <= NSMaxRange(edit.draftRange) - replacement.location;
    // A full explicit refresh may preserve an already narrowed draft's
    // cancellation proof. It must never promote it to an exact commit.
    BOOL refresh = !first && !implicit && edit.cancellationOnly &&
        NSEqualRanges(replacement, edit.draftRange);
    if (!nestedOperation && (implicit || confined || refresh) &&
        [self isCurrentMarkedEdit:edit] && edit.phase == MoxiMarkedEditIdle &&
        [self.beforeMark isEqualToString:edit.base] &&
        [self.string isEqualToString:edit.draft] &&
        (first || NSEqualRanges(self.markedRange, edit.draftRange))) {
        edit.phase = MoxiMarkedEditDraft;
        edit.stageBefore = self.string;
        edit.stageReplacement = moxi_input_string(value);
        edit.stageRange = implicit ? edit.draftRange : replacement;
        if (confined) edit.cancellationOnly = YES;
        edit.callbacks = 0;
    } else {
        [self invalidateMarkedEdit];
    }
    NSUndoManager *manager = self.undoManager;
    [manager disableUndoRegistration];
    BOOL finished = NO;
    @try {
        [super setMarkedText:value selectedRange:selection replacementRange:replacement];
        finished = YES;
    } @finally {
        [manager enableUndoRegistration];
        NSRange expected = NSMakeRange(edit.stageRange.location, edit.stageReplacement.length);
        if (finished && [self isCurrentMarkedEdit:edit] && edit.callbacks == 1 &&
            self.hasMarkedText && NSEqualRanges(self.markedRange, expected) &&
            [self.beforeMark isEqualToString:edit.base] &&
            [self.string isEqualToString:[edit.stageBefore stringByReplacingCharactersInRange:edit.stageRange
                                                                                   withString:edit.stageReplacement]]) {
            edit.draft = self.string;
            edit.draftRange = self.markedRange;
            edit.phase = MoxiMarkedEditIdle;
            edit.stageBefore = nil;
            edit.stageReplacement = nil;
        } else {
            [self invalidateMarkedEdit];
        }
        self.markedOperationActive = previousOperation;
    }
}

- (NSRange)discardDraft {
    MoxiMarkedEdit *edit = self.markedEdit;
    // AppKit narrows markedRange to the last partial update. The rest of
    // the observed draft is still provisional. Restore the original span
    // only for cancellation, never for a commit through this same helper.
    BOOL partial = !self.markedOperationActive && edit.cancellationOnly &&
        [self isCurrentMarkedEdit:edit] && edit.phase == MoxiMarkedEditIdle &&
        [self.beforeMark isEqualToString:edit.base] && [self.string isEqualToString:edit.draft] &&
        NSEqualRanges(self.markedRange, edit.draftRange);
    NSRange origin = edit.origin;
    if (self.markedOperationActive && [self isCurrentMarkedEdit:edit] &&
        edit.phase == MoxiMarkedEditRestoreRequested) {
        edit.phase = MoxiMarkedEditRestoring;
        edit.stageBefore = edit.draft;
        edit.stageRange = edit.draftRange;
        edit.stageReplacement = @"";
    } else {
        [self invalidateMarkedEdit];
        edit = nil;
    }
    NSString *committed = self.beforeMark;
    NSRange mark = self.markedRange;
    NSString *draft = self.string;
    NSRange missing = NSMakeRange(NSNotFound, 0);
    if (!self.hasMarkedText || !committed || NSMaxRange(mark) > draft.length) return missing;
    if (partial) {
        NSUInteger unchanged = committed.length - origin.length;
        if (draft.length < unchanged) return missing;
        mark = NSMakeRange(origin.location, draft.length - unchanged);
    }
    NSUInteger suffix = draft.length - NSMaxRange(mark);
    if (committed.length < mark.location + suffix) return missing;
    NSRange original = NSMakeRange(mark.location, committed.length - mark.location - suffix);
    NSString *replacement = [committed substringWithRange:original];
    if (![[draft stringByReplacingCharactersInRange:mark withString:replacement]
            isEqualToString:committed]) return missing;

    NSUndoManager *manager = self.undoManager;
    BOOL syncing = self.canvas.synchronizingNativeTextEditor;
    self.canvas.synchronizingNativeTextEditor = YES;
    [manager disableUndoRegistration];
    @try {
        edit.unmarking = YES;
        @try { [super unmarkText]; }
        @finally { edit.unmarking = NO; }
        if (edit && (self.markedEdit != edit || edit.phase != MoxiMarkedEditRestored))
            [self invalidateMarkedEdit];
        [self.textStorage replaceCharactersInRange:mark withString:replacement];
        [self setSelectedRange:original];
        self.beforeMark = nil;
    } @finally {
        [manager enableUndoRegistration];
        self.canvas.synchronizingNativeTextEditor = syncing;
    }
    return original;
}

// Both commit routes retain the old restoration/fallback behavior. Only an
// observed, confined composition may open exact capture after restoration.
- (void)commitText:(id)value replacementRange:(NSRange)range unmark:(BOOL)unmark {
    if (!unmark && [self forwardRestoringText:value clearing:NO operation:^{
            [super insertText:value replacementRange:range];
        }]) return;
    BOOL previousExact = self.capturingExactEdit;
    BOOL previousOperation = self.markedOperationActive;
    BOOL previousEnclosing = self.enclosingMarkedOperation;
    BOOL nestedOperation = previousOperation || previousEnclosing;
    BOOL markedOperation = self.hasMarkedText || self.beforeMark != nil;
    NSValue *previousSelection = self.exactInsertionSelection;
    BOOL implicit = range.location == NSNotFound;
    MoxiMarkedEdit *edit = self.markedEdit;
    if (nestedOperation || !markedOperation) [self invalidateMarkedEdit];
    self.enclosingMarkedOperation = nestedOperation;
    self.markedOperationActive = markedOperation;
    self.capturingExactEdit = !markedOperation;
    self.exactInsertionSelection = self.capturingExactEdit && implicit
        ? [NSValue valueWithRange:self.selectedRange] : nil;
    [self clearExactEdit];
    @try {
        BOOL restored = NO;
        if (self.hasMarkedText) {
            NSRange mark = self.markedRange;
            BOOL proven = !nestedOperation && !edit.cancellationOnly && [self isCurrentMarkedEdit:edit] &&
                edit.phase == MoxiMarkedEditIdle &&
                [self.beforeMark isEqualToString:edit.base] &&
                [self.string isEqualToString:edit.draft] &&
                NSEqualRanges(mark, edit.draftRange) &&
                (implicit || NSEqualRanges(range, mark));
            if (proven) edit.phase = MoxiMarkedEditRestoreRequested;
            else [self invalidateMarkedEdit];
            if (implicit) range = mark;
            if (range.location <= mark.location && NSMaxRange(range) >= NSMaxRange(mark)) {
                NSRange original = [self discardDraft];
                if (original.location != NSNotFound) {
                    restored = YES;
                    range.length = range.length - mark.length + original.length;
                    if (proven && [self isCurrentMarkedEdit:edit] &&
                        edit.phase == MoxiMarkedEditRestored &&
                        NSEqualRanges(original, edit.origin) && NSEqualRanges(range, edit.origin) &&
                        !self.hasMarkedText && !self.beforeMark &&
                        [self.string isEqualToString:edit.base]) {
                        edit.phase = MoxiMarkedEditCommit;
                        edit.stageBefore = edit.base;
                        edit.stageReplacement = moxi_input_string(value);
                        edit.stageRange = original;
                        edit.callbacks = 0;
                        edit.queued = NO;
                        edit.commit = [MoxiMarkedCommit new];
                        self.capturingExactEdit = YES;
                        // Restoration selected a synthetic range. Whole-field
                        // permission comes only from the original implicit call.
                        self.exactInsertionSelection = implicit
                            ? [NSValue valueWithRange:edit.origin] : nil;
                    } else [self invalidateMarkedEdit];
                }
            }
        }
        if (unmark && !restored) [super unmarkText];
        else [super insertText:value replacementRange:range];
        if ([self isCurrentMarkedEdit:edit] && edit.phase == MoxiMarkedEditCommit &&
            edit.callbacks == 1 && edit.queued && !self.hasMarkedText && !self.beforeMark &&
            [self.string isEqualToString:[edit.base stringByReplacingCharactersInRange:edit.stageRange
                                                                                  withString:edit.stageReplacement]]) {
            // Reentrant preparation sees false and consumes only the full value.
            // An invalidated or exceptional outer call can never authorize it.
            edit.commit.valid = YES;
        }
    } @finally {
        if (markedOperation) [self invalidateMarkedEdit];
        self.markedOperationActive = previousOperation;
        self.enclosingMarkedOperation = previousEnclosing;
        self.capturingExactEdit = !previousOperation && previousExact;
        self.exactInsertionSelection = previousSelection;
        [self clearExactEdit];
    }
}

- (void)insertText:(id)value replacementRange:(NSRange)range {
    [self commitText:value replacementRange:range unmark:NO];
}

- (void)unmarkText {
    if (self.hasMarkedText) {
        NSString *value = [self.string substringWithRange:self.markedRange];
        [self commitText:value replacementRange:NSMakeRange(NSNotFound, 0) unmark:YES];
        return;
    }
    [self invalidateMarkedEdit];
    [super unmarkText];
}

@end

@implementation MoxiWindowDelegate
- (id)windowWillReturnFieldEditor:(NSWindow *)sender toObject:(id)client {
    MOXI_CALLBACK_SCOPE(return nil);
    if (!client || client != moxi_canvas.nativeTextEditor) return nil;
    if (!moxi_canvas.singleLineEditor) {
        MoxiFieldEditor *editor = [[MoxiFieldEditor alloc] initWithFrame:NSZeroRect];
        editor.canvas = moxi_canvas;
        editor.fieldEditor = YES;
        editor.richText = NO;
        editor.importsGraphics = NO;
        editor.allowsUndo = YES;
        moxi_canvas.singleLineEditor = editor;
    }
    return moxi_canvas.singleLineEditor;
}
- (void)windowDidResize:(NSNotification *)notification {
    MOXI_CALLBACK_SCOPE(return);
    (void)notification;
    // A programmatic or accessibility resize can arrive while the application
    // is asleep without an NSEvent. Queue the new metrics and wake the driver.
    moxi_update_surface_metrics();
}
// The menu bar is process-wide. Only the key window publishes its groups.
// Keep the items on their delegate so changing the selected renderer cannot
// redirect a command or change another window's enablement.
- (void)windowDidBecomeKey:(NSNotification *)notification {
    MOXI_CALLBACK_SCOPE(return);
    (void)notification;
    for (NSMenuItem *group in self.commandGroups) {
        if (!group.menu) [NSApp.mainMenu addItem:group];
    }
}
- (void)detachCommands {
    for (NSMenuItem *group in self.commandGroups) {
        [group.menu removeItem:group];
    }
}
- (NSMenuItem *)commandForTarget:(int)target {
    for (NSMenuItem *group in self.commandGroups) {
        NSMenuItem *command = [group.submenu itemWithTag:target];
        if (command) return command;
    }
    return nil;
}
- (void)moxiPerformCommand:(NSMenuItem *)item {
    MOXI_CALLBACK_SCOPE(return);
    if (item.enabled && [self commandForTarget:(int)item.tag] == item) {
        moxi_queue_semantic_action((int)item.tag, MOXI_ACTION_PRESS);
    }
}
- (void)moxiMenuSelected:(NSMenuItem *)item {
    MOXI_CALLBACK_SCOPE(return);
    owner->menuResult = item.tag;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    MOXI_CALLBACK_SCOPE(return NO);
    if (item.action == @selector(undo:)) {
        item.title = @"Undo";
        return owner->historyEnabled && owner->canUndo;
    }
    if (item.action == @selector(redo:)) {
        item.title = @"Redo";
        return owner->historyEnabled && owner->canRedo;
    }
    return YES;
}
- (void)undo:(id)sender {
    MOXI_CALLBACK_SCOPE(return);
    (void)sender;
    if (!owner->historyEnabled || !owner->canUndo) return;
    moxi_interpreting_modifiers = MOXI_MOD_COMMAND;
    moxi_queue_key_event(MOXI_KEY_Z);
    moxi_interpreting_modifiers = 0;
}
- (void)redo:(id)sender {
    MOXI_CALLBACK_SCOPE(return);
    (void)sender;
    if (!owner->historyEnabled || !owner->canRedo) return;
    moxi_interpreting_modifiers = MOXI_MOD_COMMAND | MOXI_MOD_SHIFT;
    moxi_queue_key_event(MOXI_KEY_Z);
    moxi_interpreting_modifiers = 0;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        MoxiWindowState *owner = moxi_current_context();
        self.moxiOwner = owner;
    }
    return self;
}
- (void)windowDidResignKey:(NSNotification *)notification {
    MOXI_CALLBACK_SCOPE(return);
    [self detachCommands];
    (void)notification;
    /* AppKit can switch applications without delivering mouseUp. End the
     * current stream and clear hover so the next window cannot inherit a
     * pressed control or a stale highlight. */
    moxi_event_modifiers = 0;
    moxi_queue_event(MOXI_EVENT_POINTER_CANCEL);
    moxi_mouse_is_down = NO;
    moxi_mouse_dragging = NO;
    moxi_click_pending = NO;
}

- (void)windowWillClose:(NSNotification *)notification {
    MOXI_CALLBACK_SCOPE(return);
    [self detachCommands];
    self.commandGroups = nil;
    if (owner->documentKeyMonitor) {
        [NSEvent removeMonitor:owner->documentKeyMonitor];
        owner->documentKeyMonitor = nil;
        owner->documentKeyBindings = nil;
    }
    // A closed window can retain its first responder until disposal.
    // End this field session now so delayed history actions cannot publish edits.
    [moxi_canvas.nativeTextEditor abortEditing];
    moxi_window_opened = NO;
    moxi_wake_event_wait();
    moxi_custom_paint_cache_enabled = NO;
    moxi_custom_paint_cache_discard();
    moxi_native_timing_reset();
    moxi_native_timing_close_output();
    moxi_mouse_is_down = NO;
    moxi_mouse_dragging = NO;
    moxi_click_pending = NO;
}
@end

static BOOL moxi_multiline_edit_queued(int key, NSString *value);

@implementation MoxiCanvasView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        MoxiWindowState *owner = moxi_current_context();
        self.moxiOwner = owner;
    }
    return self;
}
- (BOOL)isFlipped {
    MOXI_CALLBACK_SCOPE(return 0);
    return YES;
}

- (BOOL)acceptsFirstResponder {
    MOXI_CALLBACK_SCOPE(return 0);
    return YES;
}

- (id)supplementalTargetForAction:(SEL)action sender:(id)sender {
    MOXI_CALLBACK_SCOPE(return [super supplementalTargetForAction:action sender:sender]);
    // Keep AppKit's native undo manager in charge while a text view or field
    // editor has focus, even though the canvas is in its responder chain.
    if (owner->historyEnabled && self.window.firstResponder == self &&
        (action == @selector(undo:) || action == @selector(redo:))) {
        return moxi_delegate;
    }
    return [super supplementalTargetForAction:action sender:sender];
}

- (void)updateTrackingAreas {
    MOXI_CALLBACK_SCOPE(return);
    [super updateTrackingAreas];
    if (self.moxiTrackingArea != nil) {
        [self removeTrackingArea:self.moxiTrackingArea];
    }
    NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited |
                                    NSTrackingActiveInKeyWindow |
                                    NSTrackingInVisibleRect;
    self.moxiTrackingArea = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:options
               owner:self
            userInfo:nil];
    [self addTrackingArea:self.moxiTrackingArea];
}

- (BOOL)isAccessibilityElement {
    MOXI_CALLBACK_SCOPE(return 0);
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    MOXI_CALLBACK_SCOPE(return 0);
    return NSAccessibilityGroupRole;
}

- (NSString *)accessibilityLabel {
    MOXI_CALLBACK_SCOPE(return 0);
    return @"Moxi content";
}

- (NSArray *)accessibilityChildren {
    MOXI_CALLBACK_SCOPE(return 0);
    return moxi_accessibility_root_children == nil
        ? @[]
        : moxi_accessibility_root_children;
}

- (NSArray *)accessibilityChildrenInNavigationOrder {
    MOXI_CALLBACK_SCOPE(return 0);
    return [self accessibilityChildren];
}

- (id)accessibilityFocusedUIElement {
    MOXI_CALLBACK_SCOPE(return 0);
    for (int i = 0; i < moxi_accessibility_count; i++) {
        if (moxi_accessibility_focused[i]) {
            return moxi_accessibility_elements[i];
        }
    }
    return nil;
}

- (id)accessibilityHitTest:(NSPoint)point {
    MOXI_CALLBACK_SCOPE(return 0);
    /* Children are emitted after their containers. Walk backwards so a
     * nested control wins over the larger parent frame. accessibilityFrame
     * is in screen coordinates, matching the point supplied by AppKit. */
    for (int i = moxi_accessibility_count - 1; i >= 0; i--) {
        if (NSPointInRect(point, [moxi_accessibility_elements[i] accessibilityFrame])) {
            return moxi_accessibility_elements[i];
        }
    }
    return self;
}

- (void)hideNativeTextEditor {
    MOXI_CALLBACK_SCOPE(return);
    self.nativeMultilineScroll.hidden = YES;
    if (self.nativeTextEditor == nil) {
        return;
    }
    [(MoxiFieldEditor *)self.singleLineEditor invalidateMarkedEdit];
    if (!self.nativeTextEditor.hidden) [self.singleLineEditor.undoManager removeAllActions];
    self.nativeTextEditor.hidden = YES;
}

- (BOOL)nativeTextEditorIsVisibleForIndex:(int)index {
    MOXI_CALLBACK_SCOPE(return 0);
    if (self.nativeMultilineScroll != nil && !self.nativeMultilineScroll.hidden &&
        index == moxi_active_text_input_index && index >= 0 && index < moxi_text_input_count && moxi_text_input_wraps[index]) return YES;
    return self.nativeTextEditor != nil &&
        !self.nativeTextEditor.hidden &&
        moxi_native_text_editor_seen &&
        index == moxi_active_text_input_index &&
        index >= 0 &&
        index < moxi_text_input_count &&
        !moxi_text_input_wraps[index];
}

- (void)showNativeTextEditorForIndex:(int)index {
    MOXI_CALLBACK_SCOPE(return);
    if (index < 0 || index >= moxi_text_input_count ||
        moxi_text_input_wraps[index]) {
        return;
    }
    self.nativeMultilineScroll.hidden = YES;
    if (self.nativeTextEditor == nil) {
        self.nativeTextEditor = [[NSTextField alloc] initWithFrame:NSZeroRect];
        self.nativeTextEditor.delegate = self;
        self.nativeTextEditor.editable = YES;
        self.nativeTextEditor.selectable = YES;
        self.nativeTextEditor.bordered = YES;
        self.nativeTextEditor.bezeled = YES;
        self.nativeTextEditor.focusRingType = NSFocusRingTypeExterior;
        self.nativeTextEditor.usesSingleLineMode = YES;
        self.nativeTextEditor.lineBreakMode = NSLineBreakByClipping;
        self.nativeTextEditor.alignment = NSTextAlignmentLeft;
        self.nativeTextEditor.accessibilityElement = YES;
        self.nativeTextEditor.accessibilityIdentifier = @"moxi-native-text-input";
        self.nativeTextEditorClip = [[MoxiEditorClipView alloc] initWithFrame:NSZeroRect];
        self.nativeTextEditorClip.wantsLayer = YES;
        self.nativeTextEditorClip.layer.masksToBounds = YES;
        [self.nativeTextEditorClip addSubview:self.nativeTextEditor];
        [self addSubview:self.nativeTextEditorClip];
    }

    BOOL wasHidden = self.nativeTextEditor.hidden;
    self.nativeTextEditor.hidden = NO;
    NSRect logicalFrame = moxi_text_input_frames[index];
    NSRect visibleFrame = logicalFrame;
    if (moxi_ordered_paint_enabled && moxi_text_input_clip_enabled[index]) {
        visibleFrame = NSIntersectionRect(logicalFrame, moxi_text_input_clip_frames[index]);
    }
    self.nativeTextEditorClip.frame = visibleFrame;
    /* Move the clip host, not the editor identity or its marked text. */
    self.nativeTextEditor.frame = NSOffsetRect(logicalFrame,
        -visibleFrame.origin.x, -visibleFrame.origin.y);
    self.nativeTextEditor.font = [NSFont systemFontOfSize:
        moxi_text_input_font_sizes[index]];
    self.nativeTextEditor.textColor = moxi_color(
        moxi_text_input_text_colors[index]
    );
    self.nativeTextEditor.backgroundColor = moxi_color(
        moxi_text_input_fill_colors[index]
    );
    self.nativeTextEditor.drawsBackground = YES;

    NSString *value = moxi_text_input_texts[index] == nil
        ? @""
        : moxi_text_input_texts[index];
    BOOL valueChanged = self.nativeTextEditorValue == nil ||
        ![self.nativeTextEditorValue isEqualToString:value];
    // As with the wrapped editor, accept model corrections once the latest
    // full-value edit has left this window's queue.
    if (valueChanged && self.nativeTextEditorValue &&
        moxi_multiline_edit_queued(moxi_retained_text_editor_key, self.nativeTextEditorValue)) {
        moxi_native_text_editor_seen = YES;
        return;
    }
    if (valueChanged) {
        [(MoxiFieldEditor *)self.singleLineEditor invalidateMarkedEdit];
        self.synchronizingNativeTextEditor = YES;
        [self.singleLineEditor.undoManager removeAllActions];
        self.nativeTextEditor.stringValue = value;
        self.nativeTextEditorValue = [value copy];
        self.synchronizingNativeTextEditor = NO;
    }

    if (self.window != nil) {
        NSText *fieldEditor = [self.window fieldEditor:NO
                                             forObject:self.nativeTextEditor];
        BOOL isFirstResponder = self.window.firstResponder == self.nativeTextEditor ||
            (fieldEditor != nil && self.window.firstResponder == fieldEditor);
        if (!isFirstResponder) {
            [self.window makeFirstResponder:self.nativeTextEditor];
            fieldEditor = [self.window fieldEditor:NO
                                         forObject:self.nativeTextEditor];
        }
        if ((wasHidden || valueChanged) && fieldEditor != nil) {
            NSUInteger start = moxi_utf16_index_for_codepoint(
                value,
                moxi_text_input_selection_starts[index]
            );
            NSUInteger end = moxi_utf16_index_for_codepoint(
                value,
                moxi_text_input_selection_ends[index]
            );
            if (end < start) {
                end = start;
            }
            [fieldEditor setSelectedRange:NSMakeRange(start, end - start)];
        }
    }
    moxi_native_text_editor_seen = YES;
}

- (void)finishMoxiFrame {
    MOXI_CALLBACK_SCOPE(return);
    BOOL shouldShow = moxi_native_text_editor_seen &&
        moxi_active_text_input_index >= 0 &&
        moxi_active_text_input_index < moxi_text_input_count &&
        moxi_text_input_focused[moxi_active_text_input_index];
    if (shouldShow) {
        if (moxi_text_input_wraps[moxi_active_text_input_index])
            [self showNativeMultilineEditorForIndex:moxi_active_text_input_index];
        else
            [self showNativeTextEditorForIndex:moxi_active_text_input_index];
        return;
    }
    if (self.window.firstResponder == self.nativeMultilineEditor)
        [self.window makeFirstResponder:self];
    self.nativeMultilineScroll.hidden = YES;
    if (self.nativeTextEditor != nil) {
        NSText *fieldEditor = self.window == nil
            ? nil
            : [self.window fieldEditor:NO forObject:self.nativeTextEditor];
        if (self.window != nil &&
            (self.window.firstResponder == self.nativeTextEditor ||
             (fieldEditor != nil && self.window.firstResponder == fieldEditor))) {
            [self.window makeFirstResponder:self];
        }
        [self hideNativeTextEditor];
    }
}

- (void)controlTextDidChange:(NSNotification *)notification {
    MOXI_CALLBACK_SCOPE(return);
    if (self.synchronizingNativeTextEditor ||
        [notification object] != self.nativeTextEditor ||
        self.nativeTextEditor == nil) {
        return;
    }
    NSString *value = self.nativeTextEditor.stringValue == nil
        ? @""
        : self.nativeTextEditor.stringValue;
    NSString *previous = self.nativeTextEditorValue == nil
        ? @""
        : self.nativeTextEditorValue;
    if ([value isEqualToString:previous]) {
        return;
    }
    MoxiFieldEditor *editor = (MoxiFieldEditor *)self.singleLineEditor;
    int index = moxi_event_queue_tail;
    BOOL room = moxi_event_queue_count < MOXI_EVENT_QUEUE_CAPACITY;
    moxi_queue_text_event_for_target(
        moxi_retained_text_editor_key, MOXI_EVENT_TEXT_INPUT,
        value, 0, moxi_codepoint_index_for_utf16(previous, previous.length));
    if (room && self.exactTextEditorKey &&
        self.exactTextEditorKey.intValue == moxi_retained_text_editor_key &&
        editor.capturingExactEdit && editor.exactKey == moxi_retained_text_editor_key &&
        (!editor.markedOperationActive ||
         ([editor isCurrentMarkedEdit:editor.markedEdit] &&
          editor.markedEdit.phase == MoxiMarkedEditCommit && editor.markedEdit.callbacks == 1)) &&
        self.nativeTextEditor.currentEditor == editor && editor.window == self.window &&
        !self.nativeTextEditor.hidden && !editor.hasMarkedText && !editor.beforeMark &&
        [editor.exactBefore isEqualToString:previous] &&
        [editor.exactAfter isEqualToString:value]) {
        MoxiQueuedEvent *queued = &moxi_event_queue[index];
        MoxiMarkedEdit *edit = editor.markedOperationActive ? editor.markedEdit : nil;
        if (edit.queued) [editor invalidateMarkedEdit];
        else {
            if (edit) {
                edit.queued = YES;
                queued->markedCommit = edit.commit;
            }
            queued->exactBefore = editor.exactBefore;
            queued->exactReplacement = editor.exactReplacement;
            queued->exactRange = editor.exactRange;
            queued->exactDropCount = moxi_event_dropped_count;
        }
    }
    [editor clearExactEdit];
    self.nativeTextEditorValue = [value copy];
}

- (BOOL)control:(NSControl *)control
        textView:(NSTextView *)textView
doCommandBySelector:(SEL)commandSelector {
    MOXI_CALLBACK_SCOPE(return 0);
    if (control != self.nativeTextEditor) {
        return NO;
    }
    if (commandSelector == @selector(cancelOperation:) && textView.hasMarkedText &&
        textView == self.singleLineEditor) {
        [(MoxiFieldEditor *)textView discardDraft];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:) ||
        commandSelector == @selector(insertLineBreak:) ||
        commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
        moxi_interpreting_modifiers = moxi_event_modifiers_for_flags(
            [NSApp currentEvent].modifierFlags
        );
        moxi_queue_key_event(MOXI_KEY_ENTER);
        moxi_interpreting_modifiers = 0;
        return YES;
    }
    if (commandSelector == @selector(insertTab:) ||
        commandSelector == @selector(insertBacktab:)) {
        moxi_interpreting_modifiers = moxi_event_modifiers_for_flags(
            [NSApp currentEvent].modifierFlags
        );
        if (commandSelector == @selector(insertBacktab:)) {
            moxi_interpreting_modifiers |= MOXI_MOD_SHIFT;
        }
        moxi_queue_key_event(MOXI_KEY_TAB);
        moxi_interpreting_modifiers = 0;
        return YES;
    }
    (void)textView;
    return NO;
}

static void moxi_draw_native_widget(MoxiNativeWidgetSlot slot) {
    if (slot.kind == 15 && !slot.expanded) {
        return;
    }
    moxi_begin_clip(slot.clipEnabled, slot.clipFrame);
    NSRect frame = slot.frame;
    float fill[4] = {
        slot.fill[0], slot.fill[1], slot.fill[2], slot.fill[3]
    };
    if (!slot.enabled) {
        fill[0] = 0.30;
        fill[1] = 0.33;
        fill[2] = 0.40;
    } else if (slot.selected) {
        fill[0] += (1.0 - fill[0]) * 0.14;
        fill[1] += (1.0 - fill[1]) * 0.14;
        fill[2] += (1.0 - fill[2]) * 0.14;
    }
    float text_color[4] = {
        slot.textColor[0], slot.textColor[1], slot.textColor[2], slot.textColor[3]
    };
    if (!slot.enabled) {
        text_color[0] = 0.62;
        text_color[1] = 0.64;
        text_color[2] = 0.70;
    }
    NSColor *nativeTextColor = moxi_color(text_color);
    if (slot.kind != 17) {
        [moxi_color(fill) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:frame
                                          xRadius:slot.radius
                                          yRadius:slot.radius] fill];
    }

    if (slot.kind == 17) {
        [nativeTextColor setStroke];
        NSBezierPath *separator = [NSBezierPath bezierPath];
        [separator moveToPoint:NSMakePoint(NSMinX(frame), NSMidY(frame))];
        [separator lineToPoint:NSMakePoint(NSMaxX(frame), NSMidY(frame))];
        [separator setLineWidth:1.0];
        [separator stroke];
    } else if (slot.kind == 10) {
        NSDictionary *attributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:slot.fontSize],
            NSForegroundColorAttributeName: nativeTextColor,
        };
        [slot.text drawInRect:NSMakeRect(
            NSMinX(frame) + 10.0,
            NSMinY(frame),
            MAX(0.0, frame.size.width - 30.0),
            frame.size.height
        ) withAttributes:attributes];
        [nativeTextColor setFill];
        NSBezierPath *arrow = [NSBezierPath bezierPath];
        if (slot.expanded) {
            [arrow moveToPoint:NSMakePoint(NSMaxX(frame) - 18.0, NSMidY(frame) + 4.0)];
            [arrow lineToPoint:NSMakePoint(NSMaxX(frame) - 8.0, NSMidY(frame) + 4.0)];
            [arrow lineToPoint:NSMakePoint(NSMaxX(frame) - 13.0, NSMidY(frame) - 3.0)];
        } else {
            [arrow moveToPoint:NSMakePoint(NSMaxX(frame) - 18.0, NSMidY(frame) - 3.0)];
            [arrow lineToPoint:NSMakePoint(NSMaxX(frame) - 8.0, NSMidY(frame) - 3.0)];
            [arrow lineToPoint:NSMakePoint(NSMaxX(frame) - 13.0, NSMidY(frame) + 4.0)];
        }
        [arrow closePath];
        [arrow fill];
    } else if (slot.kind == 15) {
        NSRect titleBar = NSMakeRect(
            NSMinX(frame),
            NSMinY(frame),
            frame.size.width,
            MIN(28.0, frame.size.height)
        );
        [[NSColor colorWithCalibratedWhite:1.0 alpha:0.10] setFill];
        NSRectFill(titleBar);
        NSDictionary *titleAttributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:slot.fontSize
                                                       weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: nativeTextColor,
        };
        [slot.text drawInRect:NSInsetRect(titleBar, 10.0, 2.0)
                  withAttributes:titleAttributes];
        [[NSColor colorWithCalibratedWhite:1.0 alpha:0.35] setStroke];
        NSBezierPath *titleRule = [NSBezierPath bezierPath];
        [titleRule moveToPoint:NSMakePoint(NSMinX(frame), NSMaxY(titleBar))];
        [titleRule lineToPoint:NSMakePoint(NSMaxX(frame), NSMaxY(titleBar))];
        [titleRule setLineWidth:1.0];
        [titleRule stroke];
        [[NSColor colorWithCalibratedWhite:1.0 alpha:0.55] setStroke];
        NSBezierPath *close = [NSBezierPath bezierPath];
        [close moveToPoint:NSMakePoint(NSMaxX(frame) - 18.0, NSMinY(frame) + 9.0)];
        [close lineToPoint:NSMakePoint(NSMaxX(frame) - 10.0, NSMinY(frame) + 17.0)];
        [close moveToPoint:NSMakePoint(NSMaxX(frame) - 10.0, NSMinY(frame) + 9.0)];
        [close lineToPoint:NSMakePoint(NSMaxX(frame) - 18.0, NSMinY(frame) + 17.0)];
        [close setLineWidth:1.5];
        [close stroke];
    } else {
        NSDictionary *attributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:slot.fontSize],
            NSForegroundColorAttributeName: nativeTextColor,
        };
        if (slot.kind == 11) {
            CGFloat rowHeight = MAX(20.0, frame.size.height / 4.0);
            if (slot.selected) {
                [[NSColor selectedContentBackgroundColor] setFill];
                NSRectFill(NSMakeRect(
                    NSMinX(frame), NSMinY(frame), frame.size.width,
                    MIN(rowHeight, frame.size.height)
                ));
            }
            [slot.text drawInRect:NSMakeRect(
                NSMinX(frame) + 10.0, NSMinY(frame) + 2.0,
                MAX(0.0, frame.size.width - 20.0), MAX(0.0, rowHeight - 4.0)
            ) withAttributes:attributes];
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.12] setStroke];
            NSBezierPath *rows = [NSBezierPath bezierPath];
            for (int rowIndex = 1; rowIndex < 4; rowIndex++) {
                CGFloat y = NSMinY(frame) + rowHeight * rowIndex;
                [rows moveToPoint:NSMakePoint(NSMinX(frame) + 6.0, y)];
                [rows lineToPoint:NSMakePoint(NSMaxX(frame) - 6.0, y)];
            }
            [rows setLineWidth:1.0];
            [rows stroke];
        } else if (slot.kind == 12) {
            CGFloat headerHeight = MIN(24.0, frame.size.height);
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.10] setFill];
            NSRectFill(NSMakeRect(NSMinX(frame), NSMinY(frame), frame.size.width, headerHeight));
            if (slot.selected && frame.size.height > headerHeight) {
                [[NSColor selectedContentBackgroundColor] setFill];
                NSRectFill(NSMakeRect(
                    NSMinX(frame), NSMinY(frame) + headerHeight,
                    frame.size.width, MIN(22.0, frame.size.height - headerHeight)
                ));
            }
            [slot.text drawInRect:NSMakeRect(
                NSMinX(frame) + 8.0, NSMinY(frame) + 2.0,
                MAX(0.0, frame.size.width - 16.0), MAX(0.0, headerHeight - 4.0)
            ) withAttributes:attributes];
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.12] setStroke];
            NSBezierPath *grid = [NSBezierPath bezierPath];
            CGFloat rowHeight = MAX(18.0, (frame.size.height - headerHeight) / 3.0);
            for (int rowIndex = 0; rowIndex < 3; rowIndex++) {
                CGFloat y = NSMinY(frame) + headerHeight + rowHeight * rowIndex;
                [grid moveToPoint:NSMakePoint(NSMinX(frame) + 6.0, y)];
                [grid lineToPoint:NSMakePoint(NSMaxX(frame) - 6.0, y)];
            }
            CGFloat columnWidth = frame.size.width / 3.0;
            for (int column = 1; column < 3; column++) {
                CGFloat x = NSMinX(frame) + columnWidth * column;
                [grid moveToPoint:NSMakePoint(x, NSMinY(frame) + 4.0)];
                [grid lineToPoint:NSMakePoint(x, NSMaxY(frame) - 4.0)];
            }
            [grid setLineWidth:1.0];
            [grid stroke];
        } else if (slot.kind == 13) {
            CGFloat rowHeight = MAX(22.0, frame.size.height / 3.0);
            if (slot.selected) {
                [[NSColor selectedContentBackgroundColor] setFill];
                NSRectFill(NSMakeRect(
                    NSMinX(frame), NSMinY(frame), frame.size.width,
                    MIN(rowHeight, frame.size.height)
                ));
            }
            [nativeTextColor setStroke];
            NSBezierPath *disclosure = [NSBezierPath bezierPath];
            if (slot.expanded) {
                [disclosure moveToPoint:NSMakePoint(NSMinX(frame) + 8.0, NSMinY(frame) + 9.0)];
                [disclosure lineToPoint:NSMakePoint(NSMinX(frame) + 20.0, NSMinY(frame) + 9.0)];
                [disclosure lineToPoint:NSMakePoint(NSMinX(frame) + 14.0, NSMinY(frame) + 16.0)];
                [disclosure closePath];
                [disclosure fill];
                [[NSColor colorWithCalibratedWhite:1.0 alpha:0.30] setStroke];
                NSBezierPath *branch = [NSBezierPath bezierPath];
                [branch moveToPoint:NSMakePoint(NSMinX(frame) + 14.0, NSMinY(frame) + 18.0)];
                [branch lineToPoint:NSMakePoint(NSMinX(frame) + 14.0, NSMaxY(frame) - 8.0)];
                [branch setLineWidth:1.0];
                [branch stroke];
            } else {
                [disclosure moveToPoint:NSMakePoint(NSMinX(frame) + 9.0, NSMinY(frame) + 7.0)];
                [disclosure lineToPoint:NSMakePoint(NSMinX(frame) + 9.0, NSMinY(frame) + 19.0)];
                [disclosure lineToPoint:NSMakePoint(NSMinX(frame) + 17.0, NSMinY(frame) + 13.0)];
                [disclosure closePath];
                [disclosure fill];
            }
            [slot.text drawInRect:NSMakeRect(
                NSMinX(frame) + 26.0, NSMinY(frame) + 2.0,
                MAX(0.0, frame.size.width - 34.0), MAX(0.0, rowHeight - 4.0)
            ) withAttributes:attributes];
        } else if (slot.kind == 16) {
            [slot.text drawInRect:NSInsetRect(frame, 12.0, 3.0)
                      withAttributes:attributes];
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.18] setStroke];
            NSBezierPath *tabLine = [NSBezierPath bezierPath];
            CGFloat baseline = MIN(NSMaxY(frame) - 3.0, NSMinY(frame) + 26.0);
            [tabLine moveToPoint:NSMakePoint(NSMinX(frame), baseline)];
            [tabLine lineToPoint:NSMakePoint(NSMaxX(frame), baseline)];
            [tabLine setLineWidth:1.0];
            [tabLine stroke];
            [nativeTextColor setStroke];
            NSBezierPath *selectedTab = [NSBezierPath bezierPath];
            [selectedTab moveToPoint:NSMakePoint(NSMinX(frame), baseline)];
            [selectedTab lineToPoint:NSMakePoint(
                slot.selected ? NSMaxX(frame) : NSMinX(frame) + MIN(36.0, frame.size.width),
                baseline
            )];
            [selectedTab setLineWidth:2.0];
            [selectedTab stroke];
        } else if (slot.kind == 14) {
            if (slot.selected) {
                [[NSColor selectedContentBackgroundColor] setFill];
                NSRectFill(NSInsetRect(frame, 2.0, 2.0));
            }
            [slot.text drawInRect:NSMakeRect(
                NSMinX(frame) + 28.0, NSMinY(frame) + 2.0,
                MAX(0.0, frame.size.width - 36.0), MAX(0.0, frame.size.height - 4.0)
            ) withAttributes:attributes];
            if (slot.selected) {
                [nativeTextColor setStroke];
                NSBezierPath *check = [NSBezierPath bezierPath];
                [check moveToPoint:NSMakePoint(NSMinX(frame) + 10.0, NSMidY(frame))];
                [check lineToPoint:NSMakePoint(NSMinX(frame) + 14.0, NSMidY(frame) + 4.0)];
                [check lineToPoint:NSMakePoint(NSMinX(frame) + 21.0, NSMidY(frame) - 5.0)];
                [check setLineWidth:1.5];
                [check stroke];
            }
        } else if (slot.kind == 18) {
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.08] setStroke];
            NSBezierPath *grid = [NSBezierPath bezierPath];
            CGFloat gridSize = 16.0;
            for (CGFloat x = NSMinX(frame) + gridSize; x < NSMaxX(frame); x += gridSize) {
                [grid moveToPoint:NSMakePoint(x, NSMinY(frame))];
                [grid lineToPoint:NSMakePoint(x, NSMaxY(frame))];
            }
            for (CGFloat y = NSMinY(frame) + gridSize; y < NSMaxY(frame); y += gridSize) {
                [grid moveToPoint:NSMakePoint(NSMinX(frame), y)];
                [grid lineToPoint:NSMakePoint(NSMaxX(frame), y)];
            }
            [grid setLineWidth:1.0];
            [grid stroke];
            [slot.text drawInRect:NSInsetRect(frame, 10.0, 3.0)
                      withAttributes:attributes];
        } else {
            [slot.text drawInRect:NSInsetRect(frame, 8.0, 3.0)
                      withAttributes:attributes];
        }
    }
    if (slot.focused) {
        [[NSColor keyboardFocusIndicatorColor] setStroke];
        NSBezierPath *focus = [NSBezierPath bezierPathWithRoundedRect:
            NSInsetRect(frame, 1.0, 1.0)
            xRadius:slot.radius
            yRadius:slot.radius];
        [focus setLineWidth:1.5];
        [focus stroke];
    }
    moxi_end_clip(slot.clipEnabled);
}

// Portable scenes carry the same sRGB components as the SVG renderer.
static NSColor *moxi_scene_color(const float color[4]) {
    if (moxi_current_context()->sceneSRGB) {
        return [NSColor colorWithSRGBRed:color[0] green:color[1] blue:color[2] alpha:color[3]];
    }
    return moxi_color(color);
}

static void moxi_draw_custom_rectangles(int start, int end) {
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(context);
    // Match NSBezierPath's rasterization defaults. Core Graphics' default
    // flatness differs, producing visible edge changes on small rounded marks.
    CGContextSetFlatness(context, NSBezierPath.defaultFlatness);
    CGContextSetLineJoin(context, (CGLineJoin)NSBezierPath.defaultLineJoinStyle);
    CGContextSetLineCap(context, (CGLineCap)NSBezierPath.defaultLineCapStyle);
    CGContextSetMiterLimit(context, NSBezierPath.defaultMiterLimit);
    CGContextSetLineDash(context, 0, NULL, 0);
    for (int i = start; i < end; i++) {
        if (i == start || memcmp(moxi_custom_rect_fills[i], moxi_custom_rect_fills[i - 1],
                                 sizeof(moxi_custom_rect_fills[i])) != 0) {
            [moxi_scene_color(moxi_custom_rect_fills[i]) setFill];
        }
        NSRect frame = moxi_custom_rect_frames[i];
        CGFloat radius = moxi_custom_rect_radii[i];
        // AppKit's radius clamping has slightly different edge rounding.
        // Retain its exact path for oversized radii and degenerate rectangles.
        if (frame.size.width <= 0 || frame.size.height <= 0 ||
            radius > MIN(frame.size.width, frame.size.height) * 0.5) {
            NSBezierPath *legacy = [NSBezierPath bezierPathWithRoundedRect:frame xRadius:radius yRadius:radius];
            [legacy fill];
            if (moxi_custom_rect_stroke_widths[i] > 0 && moxi_custom_rect_strokes[i][3] > 0) {
                [moxi_scene_color(moxi_custom_rect_strokes[i]) setStroke];
                legacy.lineWidth = moxi_custom_rect_stroke_widths[i];
                [legacy stroke];
            }
            continue;
        }
        CGPathRef path = CGPathCreateWithRoundedRect(NSRectToCGRect(frame), radius, radius, NULL);
        CGContextAddPath(context, path);
        CGContextFillPath(context);
        if (moxi_custom_rect_stroke_widths[i] > 0.0 &&
            moxi_custom_rect_strokes[i][3] > 0.0) {
            [moxi_scene_color(moxi_custom_rect_strokes[i]) setStroke];
            CGContextSetLineWidth(context, moxi_custom_rect_stroke_widths[i]);
            // Separate operations preserve translucent fill/stroke overlap;
            // batching or a combined fill-and-stroke changes compositing.
            CGContextAddPath(context, path);
            CGContextStrokePath(context);
        }
        CGPathRelease(path);
    }
    CGContextRestoreGState(context);
}

static void moxi_draw_custom_slice(MoxiCustomSlice slice) {
    moxi_begin_clip(slice.clipEnabled, slice.clip);
    moxi_draw_custom_rectangles(slice.rectStart, slice.rectEnd);

    /* Raster curves follow their background and precede guide/handle geometry. */
    for (int i = slice.bitmapStart; i < slice.bitmapEnd; i++) {
        moxi_begin_clip(moxi_custom_bitmap_clip_enabled[i], moxi_custom_bitmap_clip_frames[i]);
        [moxi_custom_bitmaps[i] drawInRect:moxi_custom_bitmap_frames[i]
                                fromRect:NSZeroRect
                               operation:NSCompositingOperationSourceOver
                                fraction:moxi_custom_bitmap_opacities[i]
                          respectFlipped:YES
                                   hints:nil];
        moxi_end_clip(moxi_custom_bitmap_clip_enabled[i]);
    }

    int line_index = slice.lineStart;
    while (line_index < slice.lineEnd) {
        int batch_end = line_index + 1;
        BOOL can_batch = moxi_custom_line_colors[line_index][3] >= 1.0;
        while (can_batch && batch_end < slice.lineEnd &&
               moxi_custom_line_colors[batch_end][3] >= 1.0 &&
               moxi_custom_line_style_equal(line_index, batch_end)) {
            batch_end += 1;
        }

        [moxi_scene_color(moxi_custom_line_colors[line_index]) setStroke];
        NSBezierPath *path = [NSBezierPath bezierPath];
        [path setLineWidth:moxi_custom_line_widths[line_index]];
        for (int i = line_index; i < batch_end; i++) {
            [path moveToPoint:moxi_custom_line_starts[i]];
            [path lineToPoint:moxi_custom_line_ends[i]];
        }
        [path stroke];
        line_index = batch_end;
    }

    for (int i = slice.circleStart; i < slice.circleEnd; i++) {
        CGFloat radius = moxi_custom_circle_radii[i];
        NSPoint center = moxi_custom_circle_centers[i];
        NSRect frame = NSMakeRect(
            center.x - radius,
            center.y - radius,
            radius * 2.0,
            radius * 2.0
        );
        if (moxi_custom_circle_fills[i][3] > 0.0) {
            [moxi_scene_color(moxi_custom_circle_fills[i]) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:frame] fill];
        }
        if (moxi_custom_circle_stroke_widths[i] > 0.0 &&
            moxi_custom_circle_strokes[i][3] > 0.0) {
            [moxi_scene_color(moxi_custom_circle_strokes[i]) setStroke];
            NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:frame];
            [path setLineWidth:moxi_custom_circle_stroke_widths[i]];
            [path stroke];
        }
    }

    for (int i = slice.textStart; i < slice.textEnd; i++) {
        NSAttributedString *anchored = moxi_current_context()->anchoredText[i];
        if (anchored) {
            // Align the text origin in the view's flipped coordinates before rasterizing.
            NSPoint origin = moxi_custom_text_frames[i].origin;
            NSPoint backing = [moxi_canvas convertPointToBacking:origin];
            backing.x = round(backing.x);
            backing.y = round(backing.y);
            [anchored drawAtPoint:[moxi_canvas convertPointFromBacking:backing]];
            continue;
        }
        NSDictionary *attributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:moxi_custom_text_font_sizes[i]
                                                       weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: moxi_scene_color(moxi_custom_text_colors[i]),
        };
        [moxi_custom_texts[i] drawInRect:moxi_custom_text_frames[i]
                          withAttributes:attributes];
    }
    moxi_end_clip(slice.clipEnabled);
}

static void moxi_draw_custom_commands_uncached(void) {
    MoxiWindowState *owner = moxi_current_context();
    if (owner->scopedCustomPaint) {
        const MoxiCustomSlice *slices = owner->scopedCustomSlices.bytes;
        NSUInteger count = owner->scopedCustomSlices.length / sizeof(MoxiCustomSlice);
        for (NSUInteger i = 0; i < count; i++) moxi_draw_custom_slice(slices[i]);
        return;
    }
    MoxiCustomSlice slice = {0, moxi_custom_rect_count, 0, moxi_custom_line_count,
        0, moxi_custom_circle_count, 0, moxi_custom_text_count,
        0, moxi_custom_bitmap_count,
        moxi_custom_clip_enabled, moxi_custom_clip_frame};
    moxi_draw_custom_slice(slice);
}

static CGFloat moxi_custom_paint_backing_scale(void) {
    if (moxi_canvas == nil || moxi_canvas.window == nil) {
        return 1.0;
    }
    CGFloat scale = moxi_canvas.window.backingScaleFactor;
    return scale > 0.0 ? scale : 1.0;
}

static NSInteger moxi_custom_paint_pixel_extent(CGFloat points, CGFloat scale) {
    CGFloat pixels = ceil(points * scale);
    if (pixels < 1.0) {
        pixels = 1.0;
    }
    return (NSInteger)pixels;
}

static BOOL moxi_custom_paint_cache_key_matches(NSRect bounds, CGFloat scale) {
    if (!moxi_custom_paint_cache_valid || moxi_custom_paint_cache_bitmap == nil) {
        return NO;
    }
    if (!NSEqualRects(bounds, moxi_custom_paint_cache_bounds) ||
        fabs(scale - moxi_custom_paint_cache_scale) > 0.0001) {
        return NO;
    }
    NSInteger expectedWidth = moxi_custom_paint_pixel_extent(NSWidth(bounds), scale);
    NSInteger expectedHeight = moxi_custom_paint_pixel_extent(NSHeight(bounds), scale);
    return moxi_custom_paint_cache_bitmap.pixelsWide == expectedWidth &&
        moxi_custom_paint_cache_bitmap.pixelsHigh == expectedHeight;
}

static BOOL moxi_custom_paint_cache_build(void) {
    if (!moxi_custom_paint_cache_enabled || moxi_canvas == nil) {
        return NO;
    }

    NSRect bounds = moxi_canvas.bounds;
    CGFloat scale = moxi_custom_paint_backing_scale();
    NSInteger pixelsWide = moxi_custom_paint_pixel_extent(NSWidth(bounds), scale);
    NSInteger pixelsHigh = moxi_custom_paint_pixel_extent(NSHeight(bounds), scale);
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:pixelsWide
                      pixelsHigh:pixelsHigh
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSDeviceRGBColorSpace
                     bitmapFormat:0
                      bytesPerRow:0
                     bitsPerPixel:0];
    if (bitmap == nil || bitmap.bitmapData == NULL) {
        return NO;
    }
    memset(bitmap.bitmapData, 0, bitmap.bytesPerRow * bitmap.pixelsHigh);
    [bitmap setSize:bounds.size];

    NSGraphicsContext *bitmapContext = [NSGraphicsContext
        graphicsContextWithBitmapImageRep:bitmap];
    if (bitmapContext == nil) {
        return NO;
    }

    [NSGraphicsContext saveGraphicsState];
    // The bitmap's point size already supplies the backing-scale transform.
    // Match the flipped view in both Quartz coordinates and AppKit text layout.
    CGContextRef cgContext = bitmapContext.CGContext;
    CGContextTranslateCTM(cgContext, 0.0, NSHeight(bounds));
    CGContextScaleCTM(cgContext, 1.0, -1.0);
    CGContextTranslateCTM(cgContext, -NSMinX(bounds), -NSMinY(bounds));
    NSGraphicsContext *context = [NSGraphicsContext
        graphicsContextWithCGContext:cgContext flipped:YES];
    [NSGraphicsContext setCurrentContext:context];
    moxi_draw_custom_commands_uncached();
    [context flushGraphics];
    [NSGraphicsContext restoreGraphicsState];

    moxi_custom_paint_cache_bitmap = bitmap;
    moxi_custom_paint_cache_bounds = bounds;
    moxi_custom_paint_cache_scale = scale;
    moxi_custom_paint_cache_valid = YES;
    moxi_custom_paint_cache_build_count += 1;
    return YES;
}

static BOOL moxi_draw_custom_paint_cache(void) {
    if (!moxi_custom_paint_cache_enabled || moxi_canvas == nil) {
        return NO;
    }
    NSRect bounds = moxi_canvas.bounds;
    CGFloat scale = moxi_custom_paint_backing_scale();
    if (!moxi_custom_paint_cache_key_matches(bounds, scale)) {
        moxi_custom_paint_cache_valid = NO;
        return NO;
    }
    [moxi_custom_paint_cache_bitmap drawInRect:bounds
                                      fromRect:NSZeroRect
                                     operation:NSCompositingOperationSourceOver
                                      fraction:1.0
                                respectFlipped:YES
                                         hints:nil];
    moxi_custom_paint_cache_hit_count += 1;
    return YES;
}

static void moxi_draw_custom_commands(void) {
    if (!moxi_custom_paint_cache_enabled || moxi_canvas == nil) {
        moxi_draw_custom_commands_uncached();
        return;
    }
    if (moxi_draw_custom_paint_cache()) {
        return;
    }
    if (moxi_custom_paint_cache_build()) {
        (void)moxi_draw_custom_paint_cache();
        return;
    }
    moxi_draw_custom_commands_uncached();
}

double moxi_window_benchmark_custom_paint_size(int iterations, int width, int height) {
    if (iterations <= 0 || width <= 0 || height <= 0) {
        return 0.0;
    }
    @autoreleasepool {
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL
                          pixelsWide:width
                          pixelsHigh:height
                       bitsPerSample:8
                     samplesPerPixel:4
                            hasAlpha:YES
                            isPlanar:NO
                      colorSpaceName:NSDeviceRGBColorSpace
                         bitmapFormat:0
                          bytesPerRow:0
                         bitsPerPixel:0];
        if (bitmap == nil) {
            return 0.0;
        }
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
        if (context == nil) {
            return 0.0;
        }
        CFTimeInterval start = CFAbsoluteTimeGetCurrent();
        for (int iteration = 0; iteration < iterations; iteration++) {
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:context];
            moxi_draw_custom_commands();
            [context flushGraphics];
            [NSGraphicsContext restoreGraphicsState];
        }
        return (CFAbsoluteTimeGetCurrent() - start) * 1000.0;
    }
}

double moxi_window_benchmark_custom_paint(int iterations) {
    return moxi_window_benchmark_custom_paint_size(iterations, 920, 620);
}

- (void)drawOrderedSlot:(int)i kind:(int)kind {
    MOXI_CALLBACK_SCOPE(return);
    if (kind == 3) {
        moxi_begin_clip(moxi_panel_clip_enabled[i], moxi_panel_clip_frames[i]);
        [moxi_color(moxi_panel_fills[i]) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:moxi_panel_frames[i]
                                          xRadius:moxi_panel_radii[i]
                                          yRadius:moxi_panel_radii[i]] fill];
        moxi_end_clip(moxi_panel_clip_enabled[i]);
        return;
    }
    if (kind == 1) {
        moxi_begin_clip(moxi_label_clip_enabled[i], moxi_label_clip_frames[i]);
        if (moxi_label_fills[i][3] > 0.0f) {
            [moxi_color(moxi_label_fills[i]) setFill];
            CGFloat radius = moxi_label_radii[i];
            if (moxi_label_badges[i]) {
                radius = MIN(radius, MIN(moxi_label_frames[i].size.width,
                    moxi_label_frames[i].size.height) * 0.5);
            }
            [[NSBezierPath bezierPathWithRoundedRect:moxi_label_frames[i]
                xRadius:radius yRadius:radius] fill];
        }
        if (moxi_label_paragraphs[i] != nil) {
            [NSGraphicsContext saveGraphicsState];
            NSRectClip(moxi_label_frames[i]);
            [moxi_label_paragraphs[i] drawAt:moxi_label_frames[i].origin
                                     color:moxi_color(moxi_label_text_colors[i])];
            [NSGraphicsContext restoreGraphicsState];
            moxi_end_clip(moxi_label_clip_enabled[i]);
            return;
        }
        NSMutableParagraphStyle *labelParagraph = [[NSMutableParagraphStyle alloc] init];
        labelParagraph.lineBreakMode = moxi_label_wraps[i]
            ? NSLineBreakByCharWrapping
            : NSLineBreakByClipping;
        NSDictionary *attributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:moxi_label_font_sizes[i]],
            NSForegroundColorAttributeName: moxi_color(moxi_label_text_colors[i]),
            NSParagraphStyleAttributeName: labelParagraph,
        };
        if (moxi_label_badges[i]) {
            NSRect textFrame = moxi_label_frames[i];
            textFrame.origin.x += moxi_label_padding[i];
            textFrame.size.width = MAX(0.0, textFrame.size.width - moxi_label_padding[i] * 2.0);
            moxi_draw_control_text(moxi_label_texts[i], textFrame, attributes, NSTextAlignmentCenter);
        } else {
            [moxi_label_texts[i] drawInRect:moxi_label_frames[i]
                              withAttributes:attributes];
        }
        moxi_end_clip(moxi_label_clip_enabled[i]);

        return;
    }
    if (kind == 2) {
        moxi_begin_clip(moxi_button_clip_enabled[i], moxi_button_clip_frames[i]);
        const float *base = moxi_button_fill_colors[i];
        const float *ink = moxi_button_text_colors[i];
        MoxiButtonColor fill = moxi_button_state_fill(
            (MoxiButtonColor){base[0], base[1], base[2], base[3]},
            (MoxiButtonColor){ink[0], ink[1], ink[2], ink[3]},
            moxi_button_enabled[i], moxi_button_hovered[i], moxi_button_pressed[i]);
        [moxi_color((float[]){fill.r, fill.g, fill.b, fill.a}) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:moxi_button_frames[i]
                                          xRadius:moxi_button_radii[i]
                                          yRadius:moxi_button_radii[i]] fill];
        CGFloat border = moxi_button_border_widths[i];
        if (border > 0) {
            [moxi_color(moxi_button_borders[i]) setStroke];
            NSRect bounds = NSInsetRect(moxi_button_frames[i], border / 2, border / 2);
            CGFloat radius = MAX(0, moxi_button_radii[i] - border / 2);
            NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:bounds
                xRadius:radius yRadius:radius];
            [path setLineWidth:border];
            [path stroke];
        }
        if (moxi_button_focused[i]) {
            [[NSColor keyboardFocusIndicatorColor] setStroke];
            NSBezierPath *focusPath = [NSBezierPath bezierPathWithRoundedRect:
                NSInsetRect(moxi_button_frames[i], 1.0, 1.0)
                xRadius:moxi_button_radii[i]
                yRadius:moxi_button_radii[i]];
            [focusPath setLineWidth:2.0];
            [focusPath stroke];
        }
        float textColor[4] = {
            moxi_button_text_colors[i][0],
            moxi_button_text_colors[i][1],
            moxi_button_text_colors[i][2],
            moxi_button_text_colors[i][3],
        };
        if (!moxi_button_enabled[i]) textColor[3] *= 0.55f;
        NSMutableParagraphStyle *buttonParagraph = [[NSMutableParagraphStyle alloc] init];
        buttonParagraph.lineBreakMode = moxi_button_wraps[i]
            ? NSLineBreakByCharWrapping
            : NSLineBreakByClipping;
        NSDictionary *buttonAttributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:moxi_button_font_sizes[i]
                                                       weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: moxi_color(textColor),
            NSParagraphStyleAttributeName: buttonParagraph,
        };
        moxi_draw_control_text(moxi_button_texts[i], moxi_button_frames[i],
            buttonAttributes, NSTextAlignmentCenter);
        moxi_end_clip(moxi_button_clip_enabled[i]);

        return;
    }
    if (kind == 5) {
        if ([self nativeTextEditorIsVisibleForIndex:i]) {
            return;
        }
        moxi_begin_clip(
            moxi_text_input_clip_enabled[i],
            moxi_text_input_clip_frames[i]
        );
        NSRect frame = moxi_text_input_frames[i];
        [moxi_color(moxi_text_input_fill_colors[i]) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:frame
                                          xRadius:moxi_text_input_radii[i]
                                          yRadius:moxi_text_input_radii[i]] fill];

        NSMutableParagraphStyle *textParagraph = [[NSMutableParagraphStyle alloc] init];
        textParagraph.lineBreakMode = moxi_text_input_wraps[i]
            ? NSLineBreakByCharWrapping
            : NSLineBreakByClipping;
        NSDictionary *textAttributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:moxi_text_input_font_sizes[i]],
            NSForegroundColorAttributeName: moxi_color(moxi_text_input_text_colors[i]),
            NSParagraphStyleAttributeName: textParagraph,
        };
        NSRect textFrame = NSInsetRect(frame, 10.0, 0.0);

        NSString *text = moxi_text_input_texts[i];
        NSUInteger selectionStart = moxi_utf16_index_for_codepoint(
            text,
            moxi_text_input_selection_starts[i]
        );
        NSUInteger selectionEnd = moxi_utf16_index_for_codepoint(
            text,
            moxi_text_input_selection_ends[i]
        );
        if (selectionEnd > selectionStart) {
            NSString *prefix = [text substringToIndex:selectionStart];
            NSString *selected = [text substringWithRange:NSMakeRange(
                selectionStart,
                selectionEnd - selectionStart
            )];
            CGFloat startX = textFrame.origin.x + [prefix sizeWithAttributes:textAttributes].width;
            CGFloat selectionWidth = [selected sizeWithAttributes:textAttributes].width;
            NSRect selectionFrame = NSMakeRect(
                startX,
                frame.origin.y + 5.0,
                selectionWidth,
                frame.size.height - 10.0
            );
            [[NSColor selectedTextBackgroundColor] setFill];
            NSRectFill(selectionFrame);
        }
        [moxi_text_input_texts[i] drawInRect:textFrame withAttributes:textAttributes];

        NSString *composition = moxi_text_input_compositions[i];
        if (composition != nil && [composition length] > 0) {
            NSUInteger cursor = moxi_utf16_index_for_codepoint(
                text,
                moxi_text_input_cursors[i]
            );
            NSString *prefix = [text substringToIndex:cursor];
            CGFloat compositionX = textFrame.origin.x +
                [prefix sizeWithAttributes:textAttributes].width;
            NSUInteger compositionStart = moxi_utf16_index_for_codepoint(
                composition,
                moxi_text_input_composition_selection_starts[i]
            );
            NSUInteger compositionEnd = moxi_utf16_index_for_codepoint(
                composition,
                moxi_text_input_composition_selection_ends[i]
            );
            NSDictionary *compositionAttributes = @{
                NSFontAttributeName: [NSFont systemFontOfSize:moxi_text_input_font_sizes[i]],
                NSForegroundColorAttributeName: moxi_color(moxi_text_input_text_colors[i]),
                NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle),
                NSUnderlineColorAttributeName: [NSColor systemOrangeColor],
            };
            if (compositionEnd > compositionStart) {
                NSString *selected = [composition substringWithRange:NSMakeRange(
                    compositionStart,
                    compositionEnd - compositionStart
                )];
                NSString *markedPrefix = [composition substringToIndex:compositionStart];
                CGFloat selectedX = compositionX +
                    [markedPrefix sizeWithAttributes:compositionAttributes].width;
                CGFloat selectedWidth = [selected sizeWithAttributes:compositionAttributes].width;
                NSRect selectedFrame = NSMakeRect(
                    selectedX,
                    frame.origin.y + 5.0,
                    selectedWidth,
                    frame.size.height - 10.0
                );
                [[NSColor selectedTextBackgroundColor] setFill];
                NSRectFill(selectedFrame);
            }
            [composition drawAtPoint:NSMakePoint(compositionX, textFrame.origin.y)
                       withAttributes:compositionAttributes];
            if (moxi_text_input_focused[i] && selectionEnd == selectionStart) {
                NSUInteger markedCursor = compositionEnd;
                NSString *markedPrefix = [composition substringToIndex:markedCursor];
                CGFloat caretX = compositionX +
                    [markedPrefix sizeWithAttributes:compositionAttributes].width;
                [[NSColor whiteColor] setStroke];
                NSBezierPath *caret = [NSBezierPath bezierPath];
                [caret moveToPoint:NSMakePoint(caretX, frame.origin.y + 8.0)];
                [caret lineToPoint:NSMakePoint(caretX, NSMaxY(frame) - 8.0)];
                [caret setLineWidth:1.5];
                [caret stroke];
            }
        }

        if (selectionEnd > selectionStart) {
            NSString *prefix = [text substringToIndex:selectionStart];
            NSString *selected = [text substringWithRange:NSMakeRange(
                selectionStart,
                selectionEnd - selectionStart
            )];
            CGFloat startX = textFrame.origin.x + [prefix sizeWithAttributes:textAttributes].width;
            NSDictionary *selectedAttributes = @{
                NSFontAttributeName: [NSFont systemFontOfSize:moxi_text_input_font_sizes[i]],
                NSForegroundColorAttributeName: [NSColor selectedTextColor],
            };
            [selected drawAtPoint:NSMakePoint(startX, textFrame.origin.y)
                    withAttributes:selectedAttributes];
        }

        if (moxi_text_input_focused[i] &&
            selectionEnd == selectionStart &&
            (composition == nil || [composition length] == 0)) {
            [[NSColor keyboardFocusIndicatorColor] setStroke];
            NSBezierPath *focusPath = [NSBezierPath bezierPathWithRoundedRect:
                NSInsetRect(frame, 1.0, 1.0)
                xRadius:moxi_text_input_radii[i]
                yRadius:moxi_text_input_radii[i]];
            [focusPath setLineWidth:2.0];
            [focusPath stroke];

            NSUInteger cursor = moxi_utf16_index_for_codepoint(
                text,
                moxi_text_input_cursors[i]
            );
            NSString *prefix = [text substringToIndex:cursor];
            CGFloat advance = [prefix sizeWithAttributes:textAttributes].width;
            CGFloat caretX = textFrame.origin.x + advance;
            CGFloat caretTop = frame.origin.y + 8.0;
            CGFloat caretBottom = NSMaxY(frame) - 8.0;
            [[NSColor whiteColor] setStroke];
            NSBezierPath *caret = [NSBezierPath bezierPath];
            [caret moveToPoint:NSMakePoint(caretX, caretTop)];
            [caret lineToPoint:NSMakePoint(caretX, caretBottom)];
            [caret setLineWidth:1.5];
            [caret stroke];
        }
        moxi_end_clip(moxi_text_input_clip_enabled[i]);

        return;
    }
    if (kind == 22) { moxi_draw_native_widget(moxi_native_widget_slots[i]); }
}

- (void)drawRect:(NSRect)dirtyRect {
    MOXI_CALLBACK_SCOPE(return);
    (void)dirtyRect;
    moxi_native_timing_draw_started();
    [moxi_color(moxi_surface_fill) setFill];
    NSRectFill(self.bounds);

    if (moxi_ordered_paint_enabled) {
        for (int entry = 0; entry < moxi_ordered_paint_count; entry++) {
            int kind = moxi_ordered_paint_kinds[entry];
            if (kind == 100) { moxi_draw_custom_commands(); }
            else if (kind == MoxiOrderedCustomSlice) {
                moxi_draw_custom_slice(moxi_current_context()->customSlices[moxi_ordered_paint_slots[entry]]);
            }
            else { [self drawOrderedSlot:moxi_ordered_paint_slots[entry] kind:kind]; }
        }
        moxi_native_timing_draw_completed();
        return;
    }

    for (int i = 0; i < moxi_panel_count; i++) {
        moxi_begin_clip(moxi_panel_clip_enabled[i], moxi_panel_clip_frames[i]);
        [moxi_color(moxi_panel_fills[i]) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:moxi_panel_frames[i]
                                          xRadius:moxi_panel_radii[i]
                                          yRadius:moxi_panel_radii[i]] fill];
        moxi_end_clip(moxi_panel_clip_enabled[i]);
    }

    for (int i = 0; i < moxi_image_count; i++) {
        moxi_begin_clip(moxi_image_clip_enabled[i], moxi_image_clip_frames[i]);
        NSRect frame = moxi_image_frames[i];
        [moxi_color(moxi_image_fill_colors[i]) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:frame
                                          xRadius:moxi_image_radii[i]
                                          yRadius:moxi_image_radii[i]] fill];
        NSImage *image = moxi_image_resources[i];
        if (image != nil) {
            [image drawInRect:frame
                     fromRect:NSZeroRect
                    operation:NSCompositingOperationSourceOver
                     fraction:1.0
               respectFlipped:YES
                        hints:moxi_image_nearest[i]
                            ? @{NSImageHintInterpolation: @(NSImageInterpolationNone)} : nil];
        } else {
            NSDictionary *imageAttributes = @{
                NSFontAttributeName: [NSFont systemFontOfSize:14.0],
                NSForegroundColorAttributeName: moxi_color(moxi_image_text_colors[i]),
            };
            [moxi_image_alt_texts[i] drawInRect:frame withAttributes:imageAttributes];
        }
        moxi_end_clip(moxi_image_clip_enabled[i]);
    }

    for (int i = 0; i < moxi_label_count; i++) {
        [self drawOrderedSlot:i kind:1];
    }

    for (int i = 0; i < moxi_button_count; i++) {
        [self drawOrderedSlot:i kind:2];
    }

    for (int i = 0; i < moxi_checkbox_count; i++) {
        moxi_begin_clip(
            moxi_checkbox_clip_enabled[i],
            moxi_checkbox_clip_frames[i]
        );
        NSRect frame = moxi_checkbox_frames[i];
        CGFloat boxSize = MIN(18.0, MAX(12.0, frame.size.height - 8.0));
        NSRect box = NSMakeRect(
            frame.origin.x,
            frame.origin.y + (frame.size.height - boxSize) * 0.5,
            boxSize,
            boxSize
        );
        float fill[4] = {
            moxi_checkbox_fill_colors[i][0],
            moxi_checkbox_fill_colors[i][1],
            moxi_checkbox_fill_colors[i][2],
            moxi_checkbox_fill_colors[i][3],
        };
        if (!moxi_checkbox_enabled[i]) {
            fill[0] = 0.30;
            fill[1] = 0.33;
            fill[2] = 0.40;
        } else if (moxi_checkbox_checked[i]) {
            fill[0] = 0.18;
            fill[1] = 0.48;
            fill[2] = 0.92;
        } else if (moxi_checkbox_pressed[i]) {
            fill[0] *= 0.78;
            fill[1] *= 0.78;
            fill[2] *= 0.78;
        } else if (moxi_checkbox_hovered[i]) {
            fill[0] += (1.0 - fill[0]) * 0.12;
            fill[1] += (1.0 - fill[1]) * 0.12;
            fill[2] += (1.0 - fill[2]) * 0.12;
        }
        [moxi_color(fill) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:box
                                          xRadius:moxi_checkbox_radii[i]
                                          yRadius:moxi_checkbox_radii[i]] fill];
        if (moxi_checkbox_checked[i]) {
            [[NSColor whiteColor] setStroke];
            NSBezierPath *check = [NSBezierPath bezierPath];
            [check moveToPoint:NSMakePoint(
                NSMinX(box) + box.size.width * 0.22,
                NSMidY(box)
            )];
            [check lineToPoint:NSMakePoint(
                NSMinX(box) + box.size.width * 0.44,
                NSMinY(box) + box.size.height * 0.76
            )];
            [check lineToPoint:NSMakePoint(
                NSMaxX(box) - box.size.width * 0.18,
                NSMinY(box) + box.size.height * 0.24
            )];
            [check setLineWidth:2.0];
            [check stroke];
        }
        if (moxi_checkbox_focused[i]) {
            [[NSColor keyboardFocusIndicatorColor] setStroke];
            NSBezierPath *focusPath = [NSBezierPath bezierPathWithRoundedRect:
                NSInsetRect(box, -2.0, -2.0)
                xRadius:moxi_checkbox_radii[i]
                yRadius:moxi_checkbox_radii[i]];
            [focusPath setLineWidth:1.5];
            [focusPath stroke];
        }
        float textColor[4] = {
            moxi_checkbox_text_colors[i][0],
            moxi_checkbox_text_colors[i][1],
            moxi_checkbox_text_colors[i][2],
            moxi_checkbox_text_colors[i][3],
        };
        if (!moxi_checkbox_enabled[i]) {
            textColor[0] = 0.70;
            textColor[1] = 0.72;
            textColor[2] = 0.78;
        }
        NSDictionary *checkboxAttributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:moxi_checkbox_font_sizes[i]],
            NSForegroundColorAttributeName: moxi_color(textColor),
        };
        NSRect textFrame = NSMakeRect(
            frame.origin.x + boxSize + 10.0,
            frame.origin.y,
            MAX(0.0, frame.size.width - boxSize - 10.0),
            frame.size.height
        );
        moxi_draw_control_text(moxi_checkbox_texts[i], textFrame,
            checkboxAttributes, NSTextAlignmentNatural);
        moxi_end_clip(moxi_checkbox_clip_enabled[i]);
    }

    for (int i = 0; i < moxi_progress_count; i++) {
        moxi_begin_clip(
            moxi_progress_clip_enabled[i],
            moxi_progress_clip_frames[i]
        );
        NSRect frame = moxi_progress_frames[i];
        CGFloat trackHeight = MIN(18.0, MAX(10.0, frame.size.height - 8.0));
        NSRect track = NSMakeRect(
            frame.origin.x,
            frame.origin.y + (frame.size.height - trackHeight) * 0.5,
            frame.size.width,
            trackHeight
        );
        [moxi_color(moxi_progress_fill_colors[i]) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:track
                                          xRadius:moxi_progress_radii[i]
                                          yRadius:moxi_progress_radii[i]] fill];
        CGFloat progress = MIN(1.0, MAX(0.0, moxi_progress_values[i]));
        NSRect fill = NSMakeRect(
            track.origin.x,
            track.origin.y,
            track.size.width * progress,
            track.size.height
        );
        if (fill.size.width > 0.0) {
            [[NSColor colorWithCalibratedRed:0.18
                                       green:0.48
                                        blue:0.92
                                       alpha:1.0] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:fill
                                              xRadius:moxi_progress_radii[i]
                                              yRadius:moxi_progress_radii[i]] fill];
        }
        NSDictionary *progressAttributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:moxi_progress_font_sizes[i]
                                                       weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: moxi_color(moxi_progress_text_colors[i]),
        };
        [moxi_progress_texts[i] drawInRect:track
                            withAttributes:progressAttributes];
        moxi_end_clip(moxi_progress_clip_enabled[i]);
    }

    for (int i = 0; i < moxi_slider_count; i++) {
        MoxiSliderSlot slot = moxi_slider_slots[i];
        moxi_begin_clip(slot.clipEnabled, slot.clipFrame);
        NSRect frame = slot.frame;
        CGFloat labelWidth = MIN(80.0, MAX(0.0, frame.size.width * 0.25));
        CGFloat trackWidth = MAX(0.0, frame.size.width - labelWidth - 12.0);
        CGFloat trackHeight = MIN(10.0, MAX(6.0, frame.size.height - 12.0));
        NSRect track = NSMakeRect(
            frame.origin.x + labelWidth + 12.0,
            frame.origin.y + (frame.size.height - trackHeight) * 0.5,
            trackWidth,
            trackHeight
        );
        float trackColor[4] = {
            slot.fill[0], slot.fill[1], slot.fill[2], slot.fill[3]
        };
        if (!slot.enabled) {
            trackColor[0] = 0.30;
            trackColor[1] = 0.33;
            trackColor[2] = 0.40;
        }
        [moxi_color(trackColor) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:track
                                          xRadius:trackHeight * 0.5
                                          yRadius:trackHeight * 0.5] fill];
        CGFloat progress = MIN(1.0, MAX(0.0, slot.value));
        NSRect fill = NSMakeRect(
            track.origin.x,
            track.origin.y,
            track.size.width * progress,
            track.size.height
        );
        if (fill.size.width > 0.0) {
            [moxi_color(slot.textColor) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:fill
                                              xRadius:trackHeight * 0.5
                                              yRadius:trackHeight * 0.5] fill];
        }
        CGFloat knobX = track.origin.x + track.size.width * progress;
        CGFloat knobSize = MAX(14.0, trackHeight + 6.0);
        NSRect knob = NSMakeRect(
            knobX - knobSize * 0.5,
            frame.origin.y + (frame.size.height - knobSize) * 0.5,
            knobSize,
            knobSize
        );
        [moxi_color(slot.textColor) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:knob] fill];
        NSDictionary *sliderAttributes = @{
            NSFontAttributeName: [NSFont systemFontOfSize:slot.fontSize],
            NSForegroundColorAttributeName: moxi_color(slot.textColor),
        };
        moxi_draw_control_text(slot.text, NSMakeRect(
            frame.origin.x,
            frame.origin.y,
            labelWidth,
            frame.size.height
        ), sliderAttributes, NSTextAlignmentNatural);
        if (slot.focused) {
            [[NSColor keyboardFocusIndicatorColor] setStroke];
            NSBezierPath *focusPath = [NSBezierPath bezierPathWithRoundedRect:
                NSInsetRect(frame, 1.0, 1.0)
                xRadius:slot.radius
                yRadius:slot.radius];
            [focusPath setLineWidth:1.5];
            [focusPath stroke];
        }
        moxi_end_clip(slot.clipEnabled);
    }

    for (int i = 0; i < moxi_toggle_count; i++) {
        MoxiToggleSlot slot = moxi_toggle_slots[i];
        if (NSIsEmptyRect(slot.frame)) continue;
        moxi_begin_clip(slot.clipEnabled, slot.clipFrame);
        NSRect frame = slot.frame;
        float textColor[4] = {
            slot.textColor[0], slot.textColor[1], slot.textColor[2], slot.textColor[3]
        };
        if (!slot.enabled) {
            textColor[0] = 0.70;
            textColor[1] = 0.72;
            textColor[2] = 0.78;
        }
        if (slot.radio) {
            CGFloat size = MIN(18.0, MAX(12.0, frame.size.height - 8.0));
            NSRect circle = NSMakeRect(
                frame.origin.x,
                frame.origin.y + (frame.size.height - size) * 0.5,
                size,
                size
            );
            [moxi_color(slot.fill) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
            [moxi_color(textColor) setStroke];
            NSBezierPath *outline = [NSBezierPath bezierPathWithOvalInRect:
                NSInsetRect(circle, 1.0, 1.0)];
            [outline setLineWidth:1.5];
            [outline stroke];
            if (slot.checked) {
                NSRect dot = NSInsetRect(circle, size * 0.30, size * 0.30);
                [moxi_color(textColor) setFill];
                [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
            }
            NSDictionary *radioAttributes = @{
                NSFontAttributeName: [NSFont systemFontOfSize:slot.fontSize],
                NSForegroundColorAttributeName: moxi_color(textColor),
            };
            moxi_draw_control_text(slot.text, NSMakeRect(
                frame.origin.x + size + 10.0,
                frame.origin.y,
                MAX(0.0, frame.size.width - size - 10.0),
                frame.size.height
            ), radioAttributes, NSTextAlignmentNatural);
        } else {
            CGFloat width = MIN(42.0, MAX(30.0, frame.size.height * 1.55));
            CGFloat height = MIN(22.0, MAX(16.0, frame.size.height - 6.0));
            NSRect track = NSMakeRect(
                frame.origin.x,
                frame.origin.y + (frame.size.height - height) * 0.5,
                width,
                height
            );
            float trackColor[4] = {
                slot.fill[0], slot.fill[1], slot.fill[2], slot.fill[3]
            };
            if (slot.checked) {
                trackColor[0] = slot.textColor[0];
                trackColor[1] = slot.textColor[1];
                trackColor[2] = slot.textColor[2];
            }
            if (!slot.enabled) {
                trackColor[0] = 0.30;
                trackColor[1] = 0.33;
                trackColor[2] = 0.40;
            }
            [moxi_color(trackColor) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:track
                                              xRadius:height * 0.5
                                              yRadius:height * 0.5] fill];
            CGFloat inset = 3.0;
            CGFloat knobSize = height - inset * 2.0;
            CGFloat knobX = slot.checked
                ? NSMaxX(track) - inset - knobSize
                : NSMinX(track) + inset;
            NSRect knob = NSMakeRect(
                knobX,
                NSMinY(track) + inset,
                knobSize,
                knobSize
            );
            [moxi_switch_knob_color(trackColor) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:knob] fill];
            NSDictionary *switchAttributes = @{
                NSFontAttributeName: [NSFont systemFontOfSize:slot.fontSize],
                NSForegroundColorAttributeName: moxi_color(textColor),
            };
            moxi_draw_control_text(slot.text, NSMakeRect(
                frame.origin.x + width + 10.0,
                frame.origin.y,
                MAX(0.0, frame.size.width - width - 10.0),
                frame.size.height
            ), switchAttributes, NSTextAlignmentNatural);
        }
        if (slot.focused) {
            [[NSColor keyboardFocusIndicatorColor] setStroke];
            NSBezierPath *focusPath = [NSBezierPath bezierPathWithRoundedRect:
                NSInsetRect(frame, 1.0, 1.0)
                xRadius:slot.radius
                yRadius:slot.radius];
            [focusPath setLineWidth:1.5];
            [focusPath stroke];
        }
        moxi_end_clip(slot.clipEnabled);
    }

    for (int i = 0; i < moxi_text_input_count; i++) {
        [self drawOrderedSlot:i kind:5];
    }

    for (int i = 0; i < moxi_native_widget_count; i++) {
        moxi_draw_native_widget(moxi_native_widget_slots[i]);
    }

    moxi_draw_custom_commands();
    /* Keep the scroll affordance above component-owned canvas content. */
    moxi_draw_scrollbars();
    moxi_native_timing_draw_completed();
}

- (void)mouseDown:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    moxi_event_modifiers = moxi_event_modifiers_for_flags([event modifierFlags]);
    moxi_last_click_x = point.x;
    moxi_last_click_y = point.y;
    moxi_click_pending = YES;
    moxi_event_x = point.x;
    moxi_event_y = point.y;
    moxi_last_pointer_x = point.x;
    moxi_last_pointer_y = point.y;
    moxi_mouse_is_down = YES;
    moxi_mouse_dragging = NO;
    moxi_event_click_count = (int)event.clickCount;
    moxi_queue_event(MOXI_EVENT_POINTER_DOWN);
}

- (void)mouseUp:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    if (!moxi_mouse_is_down) {
        return;
    }
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    moxi_event_modifiers = moxi_event_modifiers_for_flags([event modifierFlags]);
    moxi_event_x = point.x;
    moxi_event_y = point.y;
    if (moxi_mouse_dragging) {
        moxi_queue_event(MOXI_EVENT_DROP);
    } else {
        moxi_event_click_count = (int)event.clickCount;
        moxi_queue_event(MOXI_EVENT_POINTER_UP);
    }
    moxi_mouse_is_down = NO;
    moxi_mouse_dragging = NO;
}

- (void)mouseDragged:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    if (!moxi_mouse_is_down) {
        return;
    }
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    moxi_event_modifiers = moxi_event_modifiers_for_flags([event modifierFlags]);
    moxi_event_x = point.x;
    moxi_event_y = point.y;
    if (!moxi_mouse_dragging) {
        CGFloat delta_x = point.x - moxi_last_pointer_x;
        CGFloat delta_y = point.y - moxi_last_pointer_y;
        if (
            delta_x * delta_x + delta_y * delta_y
            < MOXI_POINTER_DRAG_THRESHOLD * MOXI_POINTER_DRAG_THRESHOLD
        ) {
            return;
        }
        moxi_mouse_dragging = YES;
        moxi_queue_event(MOXI_EVENT_DRAG_BEGIN);
    }
    moxi_queue_event(MOXI_EVENT_DRAG_UPDATE);
    moxi_last_pointer_x = point.x;
    moxi_last_pointer_y = point.y;
}

- (void)mouseExited:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    moxi_click_pending = NO;
    // AppKit keeps delivering the pressed view's drag and up events outside
    // its bounds. Only an idle exit should clear the hover stream.
    if (moxi_mouse_is_down) return;
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    moxi_event_modifiers = moxi_event_modifiers_for_flags([event modifierFlags]);
    moxi_event_x = point.x;
    moxi_event_y = point.y;
    moxi_queue_event(MOXI_EVENT_POINTER_CANCEL);
}

- (void)mouseEntered:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    // The captured drag stream supplies movement until mouseUp.
    if (moxi_mouse_is_down) return;
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    moxi_event_modifiers = moxi_event_modifiers_for_flags([event modifierFlags]);
    moxi_event_x = point.x;
    moxi_event_y = point.y;
    moxi_queue_event(MOXI_EVENT_POINTER_MOVE);
}

- (void)mouseMoved:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    moxi_event_modifiers = moxi_event_modifiers_for_flags([event modifierFlags]);
    moxi_event_x = point.x;
    moxi_event_y = point.y;
    moxi_queue_event(MOXI_EVENT_POINTER_MOVE);
}

- (void)scrollWheel:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    moxi_event_modifiers = moxi_event_modifiers_for_flags([event modifierFlags]);
    moxi_enqueue_event(
        MOXI_EVENT_SCROLL,
        0,
        moxi_event_modifiers,
        -1,
        nil,
        -1,
        -1,
        point.x,
        point.y,
        (float)[event scrollingDeltaX],
        (float)[event scrollingDeltaY]
    );
}

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
    MOXI_CALLBACK_SCOPE(return);
    NSString *value = moxi_input_string(string);
    moxi_clear_marked_text();
    if ([value length] > 0) {
        int replacementStart = -1;
        int replacementEnd = -1;
        if (replacementRange.location != NSNotFound) {
            NSString *current = moxi_active_text_input_text();
            NSUInteger start = MIN(replacementRange.location, [current length]);
            NSUInteger maxEnd = [current length];
            NSUInteger requestedEnd = NSMaxRange(replacementRange);
            NSUInteger end = MIN(requestedEnd, maxEnd);
            replacementStart = moxi_codepoint_index_for_utf16(current, start);
            replacementEnd = moxi_codepoint_index_for_utf16(current, end);
        }
        moxi_queue_text_event(
            MOXI_EVENT_TEXT_INPUT,
            value,
            replacementStart,
            replacementEnd
        );
    }
}

- (void)setMarkedText:(id)string
       selectedRange:(NSRange)selectedRange
    replacementRange:(NSRange)replacementRange {
    MOXI_CALLBACK_SCOPE(return);
    NSString *value = moxi_input_string(string);
    NSUInteger selectedLocation = selectedRange.location == NSNotFound
        ? 0
        : selectedRange.location;
    NSUInteger selectedEnd = selectedLocation;
    if (selectedRange.location != NSNotFound) {
        selectedEnd = MIN([value length], NSMaxRange(selectedRange));
    }
    int selectionStart = moxi_codepoint_index_for_utf16(value, selectedLocation);
    int selectionEnd = moxi_codepoint_index_for_utf16(value, selectedEnd);
    moxi_marked_text = [value copy];
    moxi_marked_selection_start = selectionStart;
    moxi_marked_selection_end = selectionEnd;
    moxi_queue_text_event(
        MOXI_EVENT_COMPOSITION_UPDATE,
        value,
        selectionStart,
        selectionEnd
    );
}

- (void)unmarkText {
    MOXI_CALLBACK_SCOPE(return);
    if (moxi_marked_text == nil) {
        return;
    }
    moxi_clear_marked_text();
    moxi_queue_text_event(MOXI_EVENT_COMPOSITION_END, @"", 0, 0);
}

- (BOOL)hasMarkedText {
    MOXI_CALLBACK_SCOPE(return 0);
    return moxi_marked_text != nil && [moxi_marked_text length] > 0;
}

- (NSRange)markedRange {
    MOXI_CALLBACK_SCOPE(return NSMakeRange(NSNotFound, 0));
    if (![self hasMarkedText]) {
        return NSMakeRange(NSNotFound, 0);
    }
    NSRange selected = [self selectedRange];
    NSString *text = moxi_active_text_input_text();
    NSUInteger start = selected.location;
    if (start == NSNotFound) {
        start = [text length];
    }
    return NSMakeRange(start, [moxi_marked_text length]);
}

- (NSRange)selectedRange {
    MOXI_CALLBACK_SCOPE(return NSMakeRange(NSNotFound, 0));
    return moxi_active_selected_range();
}

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range
                                                actualRange:(NSRangePointer)actualRange {
    MOXI_CALLBACK_SCOPE(return 0);
    NSString *text = moxi_active_text_input_text();
    if (range.location == NSNotFound) {
        range = NSMakeRange(0, 0);
    }
    NSUInteger start = MIN(range.location, [text length]);
    NSUInteger end = MIN([text length], NSMaxRange(range));
    if (end < start) {
        end = start;
    }
    NSRange actual = NSMakeRange(start, end - start);
    if (actualRange != NULL) {
        *actualRange = actual;
    }
    return [[NSAttributedString alloc] initWithString:[text substringWithRange:actual]];
}

- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText {
    MOXI_CALLBACK_SCOPE(return 0);
    return @[];
}

- (NSRect)firstRectForCharacterRange:(NSRange)range
                          actualRange:(NSRangePointer)actualRange {
    MOXI_CALLBACK_SCOPE(return NSZeroRect);
    if (self.composedCharacterRect)
        return self.composedCharacterRect(range, actualRange);
    NSString *text = moxi_active_text_input_text();
    NSUInteger start = range.location == NSNotFound
        ? [text length]
        : MIN(range.location, [text length]);
    NSUInteger end = range.location == NSNotFound
        ? start
        : MIN(NSMaxRange(range), [text length]);
    if (actualRange != NULL) {
        *actualRange = NSMakeRange(start, end >= start ? end - start : 0);
    }
    return moxi_active_caret_rect_at_utf16(start);
}

- (NSUInteger)characterIndexForPoint:(NSPoint)point {
    MOXI_CALLBACK_SCOPE(return 0);
    if (moxi_active_text_input_index < 0 ||
        moxi_active_text_input_index >= moxi_text_input_count) {
        return 0;
    }
    NSPoint localPoint = [self convertPoint:point fromView:nil];
    NSRect frame = moxi_text_input_frames[moxi_active_text_input_index];
    NSString *text = moxi_active_text_input_text();
    NSDictionary *attributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:
            moxi_text_input_font_sizes[moxi_active_text_input_index]],
    };
    CGFloat target = localPoint.x - frame.origin.x - 10.0;
    if (target <= 0.0) {
        return 0;
    }
    int bestCodepoint = 0;
    CGFloat bestDistance = CGFLOAT_MAX;
    NSUInteger utf16 = 0;
    int codepoint = 0;
    while (utf16 <= [text length]) {
        CGFloat width = [[text substringToIndex:utf16] sizeWithAttributes:attributes].width;
        CGFloat distance = width - target;
        if (distance < 0.0) {
            distance = -distance;
        }
        if (distance < bestDistance) {
            bestDistance = distance;
            bestCodepoint = codepoint;
        }
        if (utf16 == [text length]) {
            break;
        }
        utf16 = moxi_advance_codepoint(text, utf16);
        codepoint += 1;
    }
    return moxi_utf16_index_for_codepoint(text, bestCodepoint);
}

- (void)doCommandBySelector:(SEL)selector {
    MOXI_CALLBACK_SCOPE(return);
    if (selector == @selector(moveLeft:) ||
        selector == @selector(moveLeftAndModifySelection:)) {
        moxi_queue_key_event(MOXI_KEY_LEFT);
    } else if (selector == @selector(moveRight:) ||
               selector == @selector(moveRightAndModifySelection:)) {
        moxi_queue_key_event(MOXI_KEY_RIGHT);
    } else if (selector == @selector(moveUp:) ||
               selector == @selector(moveUpAndModifySelection:)) {
        moxi_queue_key_event(MOXI_KEY_UP);
    } else if (selector == @selector(moveDown:) ||
               selector == @selector(moveDownAndModifySelection:)) {
        moxi_queue_key_event(MOXI_KEY_DOWN);
    } else if (selector == @selector(moveToBeginningOfLine:) ||
               selector == @selector(moveToBeginningOfParagraph:) ||
               selector == @selector(moveToLeftEndOfLine:) ||
               selector == @selector(moveToLeftEndOfParagraph:)) {
        moxi_queue_key_event(MOXI_KEY_HOME);
    } else if (selector == @selector(moveToEndOfLine:) ||
               selector == @selector(moveToEndOfParagraph:) ||
               selector == @selector(moveToRightEndOfLine:) ||
               selector == @selector(moveToRightEndOfParagraph:)) {
        moxi_queue_key_event(MOXI_KEY_END);
    } else if (selector == @selector(deleteBackward:)) {
        moxi_queue_key_event(MOXI_KEY_BACKSPACE);
    } else if (selector == @selector(deleteForward:)) {
        moxi_queue_key_event(MOXI_KEY_DELETE);
    } else if (selector == @selector(insertNewline:) ||
               selector == @selector(insertLineBreak:)) {
        moxi_queue_key_event(MOXI_KEY_ENTER);
    } else if (selector == @selector(insertTab:)) {
        moxi_queue_key_event(MOXI_KEY_TAB);
    } else if (selector == @selector(insertBacktab:)) {
        moxi_interpreting_modifiers |= MOXI_MOD_SHIFT;
        moxi_queue_key_event(MOXI_KEY_TAB);
    } else if (selector == @selector(cancelOperation:)) {
        moxi_queue_key_event(MOXI_KEY_ESCAPE);
    } else if (selector == @selector(selectAll:)) {
        moxi_queue_key_event('a');
    } else if (selector == @selector(copy:)) {
        moxi_queue_key_event(MOXI_KEY_C);
    } else if (selector == @selector(cut:)) {
        moxi_queue_key_event(MOXI_KEY_X);
    } else if (selector == @selector(paste:)) {
        moxi_queue_key_event(MOXI_KEY_V);
    }
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return NO);
    // Canvases with their own history received this chord as a regular key
    // event before the native Redo equivalent was registered correctly.
    int modifiers = moxi_event_modifiers_for_flags(event.modifierFlags);
    if (!owner->historyEnabled && self.window.firstResponder == self &&
        moxi_active_text_input_index < 0 &&
        modifiers == (MOXI_MOD_COMMAND | MOXI_MOD_SHIFT) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"z"]) {
        moxi_interpreting_modifiers = modifiers;
        moxi_queue_key_event(MOXI_KEY_Z);
        moxi_interpreting_modifiers = 0;
        return YES;
    }
    // AppKit field editors consume Command-Return before doCommandBySelector:.
    // Route the browser's Run chord even while the search field owns focus.
    return moxi_queue_modified_enter(event) || [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    MOXI_CALLBACK_SCOPE(return);
    int modifiers = moxi_event_modifiers_for_flags(event.modifierFlags);
#if defined(MOXI_SINGLE_PRESS_SHORTCUTS) && MOXI_SINGLE_PRESS_SHORTCUTS
    // A shortcut-only canvas treats committed text as a button press.
    // Filter before interpretKeyEvents loses repeat and Option metadata.
    // Leave editors and the normal Command/Control accelerator path alone.
    if (moxi_active_text_input_index < 0 &&
        !(modifiers & (MOXI_MOD_COMMAND | MOXI_MOD_CONTROL)) &&
        (event.isARepeat || (modifiers & MOXI_MOD_OPTION))) return;
#endif
    moxi_interpreting_modifiers = modifiers;
    // Logical application accelerators must survive AppKit's text key bindings.
    // A native editor/composition retains its existing responder path.
    NSString *logical = event.charactersIgnoringModifiers;
    if (moxi_active_text_input_index < 0 && logical.length == 1) {
        unichar ch = [logical characterAtIndex:0];
        int key = moxi_portable_key_for_character(ch);
        // Option-letter dead keys still belong to the input method. Only the
        // declared Option+Enter application chord bypasses text interpretation.
        if (key != ch || ch == MOXI_KEY_SPACE ||
                (ch == MOXI_KEY_ENTER && (moxi_interpreting_modifiers & MOXI_MOD_OPTION)) ||
                (moxi_interpreting_modifiers & (MOXI_MOD_COMMAND | MOXI_MOD_CONTROL))) {
            if (key >= 'A' && key <= 'Z') key += 'a' - 'A';
            moxi_queue_key_event(key);
            moxi_interpreting_modifiers = 0;
            return;
        }
    }
    [self interpretKeyEvents:@[event]];
    moxi_interpreting_modifiers = 0;
}

/* Standard Edit menu actions also serve a focused canvas control. Native
 * field editors handle these selectors earlier in the responder chain. */
- (void)selectAll:(id)sender {
    MOXI_CALLBACK_SCOPE(return);
    (void)sender;
    moxi_interpreting_modifiers = MOXI_MOD_COMMAND;
    moxi_queue_key_event('a');
    moxi_interpreting_modifiers = 0;
}

- (void)copy:(id)sender {
    MOXI_CALLBACK_SCOPE(return);
    (void)sender;
    moxi_interpreting_modifiers = MOXI_MOD_COMMAND;
    moxi_queue_key_event(MOXI_KEY_C);
    moxi_interpreting_modifiers = 0;
}

- (void)cut:(id)sender {
    MOXI_CALLBACK_SCOPE(return);
    (void)sender;
    moxi_interpreting_modifiers = MOXI_MOD_COMMAND;
    moxi_queue_key_event(MOXI_KEY_X);
    moxi_interpreting_modifiers = 0;
}

- (void)paste:(id)sender {
    MOXI_CALLBACK_SCOPE(return);
    (void)sender;
    moxi_interpreting_modifiers = MOXI_MOD_COMMAND;
    moxi_queue_key_event(MOXI_KEY_V);
    moxi_interpreting_modifiers = 0;
}
@end

void moxi_window_open(
    const char *title,
    float width,
    float height,
    float min_width,
    float min_height,
    float max_width,
    float max_height,
    int resizable,
    int fullscreen
) {
    @autoreleasepool {
        // The compatibility ABI has one implicit session. A second live open
        // must never silently steal it; explicit sessions use unique handles.
        if (moxi_window != nil) {
            if (moxi_window_opened || moxi_current_context() != moxi_legacy_context) {
                [NSException raise:NSInternalInconsistencyException
                    format:@"A native session already owns a window; create a new instance"];
            }
            moxi_legacy_context->retired = YES;
            moxi_legacy_context = [MoxiWindowState new];
            moxi_active_context = moxi_legacy_context;
        }
        moxi_native_timing_active = moxi_native_timing_from_environment();
        moxi_native_timing_reset();
        moxi_native_timing_configure_output();
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        if ([NSApp mainMenu] == nil) {
            NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@""];
            NSMenuItem *applicationItem = [[NSMenuItem alloc] initWithTitle:@""
                action:nil keyEquivalent:@""];
            NSMenu *applicationMenu = [[NSMenu alloc] initWithTitle:@"Application"];
            NSMenuItem *quitItem = [applicationMenu addItemWithTitle:@"Quit"
                action:@selector(terminate:) keyEquivalent:@"q"];
            quitItem.target = NSApp;
            applicationItem.submenu = applicationMenu;
            [mainMenu addItem:applicationItem];
            NSMenuItem *editItem = [[NSMenuItem alloc] initWithTitle:@"Edit"
                action:nil keyEquivalent:@""];
            NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
            [editMenu addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
            // AppKit matches the shifted character for the Redo equivalent.
            NSMenuItem *redoItem = [editMenu addItemWithTitle:@"Redo"
                action:@selector(redo:) keyEquivalent:@"Z"];
            redoItem.keyEquivalentModifierMask = NSEventModifierFlagCommand |
                NSEventModifierFlagShift;
            [editMenu addItem:[NSMenuItem separatorItem]];
            [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
            [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
            [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
            [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
            editItem.submenu = editMenu;
            [mainMenu addItem:editItem];
            [NSApp setMainMenu:mainMenu];
        }
        [NSApp finishLaunching];

        NSRect frame = NSMakeRect(0, 0, width, height);
        NSWindowStyleMask style = NSWindowStyleMaskTitled |
                                  NSWindowStyleMaskClosable |
                                  NSWindowStyleMaskMiniaturizable;
        if (resizable != 0) {
            style |= NSWindowStyleMaskResizable;
        }
        moxi_window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:style
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
        moxi_delegate = [[MoxiWindowDelegate alloc] init];
        [moxi_window setReleasedWhenClosed:NO];
        [moxi_window setDelegate:moxi_delegate];

        NSString *windowTitle = title == NULL
            ? @"Moxi"
            : [NSString stringWithUTF8String:title];
        [moxi_window setTitle:windowTitle];
        [moxi_window setAcceptsMouseMovedEvents:YES];
        if (min_width > 0.0f || min_height > 0.0f) {
            float effectiveMinWidth = min_width > 0.0f ? min_width : 0.0f;
            float effectiveMinHeight = min_height > 0.0f ? min_height : 0.0f;
            [moxi_window setContentMinSize:NSMakeSize(
                effectiveMinWidth,
                effectiveMinHeight
            )];
        }
        if (max_width > 0.0f || max_height > 0.0f) {
            float effectiveMaxWidth = max_width > 0.0f ? max_width : CGFLOAT_MAX;
            float effectiveMaxHeight = max_height > 0.0f ? max_height : CGFLOAT_MAX;
            [moxi_window setContentMaxSize:NSMakeSize(
                effectiveMaxWidth,
                effectiveMaxHeight
            )];
        }

        moxi_canvas = [[MoxiCanvasView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
        [moxi_canvas setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        moxi_custom_paint_cache_enabled = NO;
        moxi_custom_paint_cache_discard();
        moxi_reset_commands();
        moxi_accessibility_reset_storage();
        moxi_reset_event_queue();
        moxi_click_pending = NO;
        moxi_mouse_is_down = NO;
        moxi_mouse_dragging = NO;
        moxi_event_modifiers = 0;
        moxi_last_canvas_width = width;
        moxi_last_canvas_height = height;
        moxi_last_canvas_scale = moxi_window.backingScaleFactor;
        [moxi_window setContentView:moxi_canvas];
        [moxi_window center];
        [moxi_window makeKeyAndOrderFront:nil];
        [moxi_window makeFirstResponder:moxi_canvas];
        [NSApp activateIgnoringOtherApps:YES];
        if (fullscreen != 0) {
            [moxi_window toggleFullScreen:nil];
        }
        int allocatedCapacity = moxi_current_context()->tableCapacity;
        for (int i = 0; i < allocatedCapacity; i++) {
            moxi_registered_image_ids[i] = -1;
            moxi_registered_images[i] = nil;
        }
        moxi_window_opened = YES;
    }
}

void moxi_window_begin_frame(void) {
    moxi_reset_commands();
    if (moxi_canvas != nil) {
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_set_history(int can_undo, int can_redo) {
    MoxiWindowState *owner = moxi_current_context();
    owner->historyEnabled = can_undo >= 0 && can_redo >= 0;
    owner->canUndo = can_undo > 0;
    owner->canRedo = can_redo > 0;
}

void moxi_window_ordered_paint_begin(void) {
    moxi_ordered_paint_enabled = YES;
    moxi_ordered_paint_count = 0;
    moxi_current_context()->customSliceCount = 0;
}

void moxi_window_ordered_paint(int kind, int slot) {
    if (!moxi_ordered_paint_enabled ||
        (kind != 1 && kind != 2 && kind != 3 && kind != 5 && kind != 22 && kind != 100) ||
        slot < 0 || slot >= MOXI_MAX_DRAW_COMMANDS ||
        moxi_ordered_paint_count >= MOXI_MAX_DRAW_COMMANDS + MoxiCustomSliceCapacity) {
        moxi_command_overflow_count++;
        return;
    }
    moxi_ensure_table_capacity(MAX(slot + 1,
        moxi_ordered_paint_count + 1 - MoxiCustomSliceCapacity));
    moxi_ordered_paint_kinds[moxi_ordered_paint_count] = kind;
    moxi_ordered_paint_slots[moxi_ordered_paint_count++] = slot;
}

/* Seal only commands added since the previous slice. Storage and clip belong
 * to this window; legacy whole-scene cache submissions remain unchanged. */
int moxi_window_ordered_custom_slice(void) {
    MoxiWindowState *owner = moxi_current_context();
    int index = owner->customSliceCount;
    if (!moxi_ordered_paint_enabled || index >= MoxiCustomSliceCapacity ||
        moxi_ordered_paint_count >= MOXI_MAX_DRAW_COMMANDS + MoxiCustomSliceCapacity) {
        moxi_command_overflow_count++;
        return 0;
    }
    MoxiCustomSlice previous = index ? owner->customSlices[index - 1] : (MoxiCustomSlice){0};
    MoxiCustomSlice slice = {previous.rectEnd, moxi_custom_rect_count,
        previous.lineEnd, moxi_custom_line_count, previous.circleEnd, moxi_custom_circle_count,
        previous.textEnd, moxi_custom_text_count, previous.bitmapEnd, moxi_custom_bitmap_count,
        moxi_custom_clip_enabled, moxi_custom_clip_frame};
    if (slice.rectStart > slice.rectEnd || slice.lineStart > slice.lineEnd ||
        slice.circleStart > slice.circleEnd || slice.textStart > slice.textEnd ||
        slice.bitmapStart > slice.bitmapEnd) {
        moxi_command_overflow_count++;
        return 0;
    }
    moxi_ensure_table_capacity(moxi_ordered_paint_count + 1 - MoxiCustomSliceCapacity);
    owner->customSlices[index] = slice;
    owner->customSliceCount++;
    moxi_ordered_paint_kinds[moxi_ordered_paint_count] = MoxiOrderedCustomSlice;
    moxi_ordered_paint_slots[moxi_ordered_paint_count++] = index;
    return 1;
}

void moxi_window_set_custom_paint_cache_enabled(int enabled) {
    BOOL next = enabled != 0;
    if (next == moxi_custom_paint_cache_enabled) {
        return;
    }
    moxi_custom_paint_cache_enabled = next;
    moxi_custom_paint_cache_discard();
}

/* Optional GPU canvas hosts use this opaque handle to attach a CAMetalLayer
 * without making the AppKit-only window object depend on Metal symbols. */
void *moxi_window_canvas_view(void) {
    return (__bridge void *)moxi_canvas;
}

void moxi_window_begin_custom_paint(void) {
    moxi_reset_custom_commands();
    moxi_custom_paint_cache_invalidate();
    if (moxi_canvas != nil) {
        [moxi_canvas setNeedsDisplay:YES];
    }
}

/* Separate from retained ordered-paint slots: ordinary controls keep their
 * existing submission path, while one custom scene may have many local clips. */
void moxi_window_begin_scoped_custom_paint(void) {
    moxi_window_begin_custom_paint();
    MoxiWindowState *owner = moxi_current_context();
    owner->scopedCustomPaint = YES;
    if (owner->scopedCustomSlices == nil) owner->scopedCustomSlices = [NSMutableData data];
}

void moxi_window_begin_scene_paint(void) {
    moxi_window_begin_scoped_custom_paint();
    moxi_current_context()->sceneSRGB = YES;
}

static int moxi_custom_slice_primitive(MoxiCustomSlice slice) {
    int kind = 0;
    if (slice.rectEnd > slice.rectStart) kind |= 1;
    if (slice.lineEnd > slice.lineStart) kind |= 2;
    if (slice.circleEnd > slice.circleStart) kind |= 4;
    if (slice.textEnd > slice.textStart) kind |= 8;
    if (slice.bitmapEnd > slice.bitmapStart) kind |= 16;
    return kind;
}

void moxi_window_seal_custom_paint(void) {
    MoxiWindowState *owner = moxi_current_context();
    if (!owner->scopedCustomPaint) return;
    NSUInteger size = owner->scopedCustomSlices.length;
    MoxiCustomSlice *slices = owner->scopedCustomSlices.mutableBytes;
    MoxiCustomSlice previous = size ? slices[size / sizeof(MoxiCustomSlice) - 1] : (MoxiCustomSlice){0};
    MoxiCustomSlice next = {previous.rectEnd, moxi_custom_rect_count,
        previous.lineEnd, moxi_custom_line_count, previous.circleEnd, moxi_custom_circle_count,
        previous.textEnd, moxi_custom_text_count, previous.bitmapEnd, moxi_custom_bitmap_count,
        moxi_custom_clip_enabled, moxi_custom_clip_frame};
    int kind = moxi_custom_slice_primitive(next);
    if (!kind) return;
    /* Consecutive primitives of one kind and clip can retain native batching.
     * A kind change seals the run, preserving line/rect/text compositing order. */
    if (size && (kind & (kind - 1)) == 0 &&
        kind == moxi_custom_slice_primitive(previous) &&
        previous.clipEnabled == next.clipEnabled && NSEqualRects(previous.clip, next.clip)) {
        next.rectStart = previous.rectStart;
        next.lineStart = previous.lineStart;
        next.circleStart = previous.circleStart;
        next.textStart = previous.textStart;
        next.bitmapStart = previous.bitmapStart;
        slices[size / sizeof(MoxiCustomSlice) - 1] = next;
    } else {
        [owner->scopedCustomSlices appendBytes:&next length:sizeof(next)];
    }
}

void moxi_window_set_custom_clip(
    float x,
    float y,
    float width,
    float height
) {
    moxi_custom_clip_enabled = width > 0.0 && height > 0.0;
    moxi_custom_clip_frame = NSMakeRect(x, y, width, height);
    moxi_custom_paint_cache_invalidate();
}

int moxi_window_add_custom_bitmap(
    const uint8_t *pixels,
    size_t byte_count,
    int pixel_width,
    int pixel_height,
    float x,
    float y,
    float width,
    float height,
    float opacity
) {
    if (pixels == NULL || pixel_width < 1 || pixel_height < 1 ||
        pixel_width > MOXI_MAX_BITMAP_DIMENSION || pixel_height > MOXI_MAX_BITMAP_DIMENSION ||
        width <= 0.0f || height <= 0.0f ||
        !isfinite(x) || !isfinite(y) || !isfinite(width) || !isfinite(height) ||
        !isfinite(opacity) ||
        byte_count < (size_t)pixel_width * (size_t)pixel_height * 4) {
        return 0;
    }
    if (moxi_custom_bitmap_count >= MOXI_MAX_CUSTOM_BITMAPS) {
        moxi_command_overflow_count++;
        return 0;
    }
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:pixel_width
                      pixelsHigh:pixel_height
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSDeviceRGBColorSpace
                    bitmapFormat:NSBitmapFormatAlphaNonpremultiplied
                     bytesPerRow:(NSInteger)pixel_width * 4
                    bitsPerPixel:32];
    if (bitmap == nil || bitmap.bitmapData == NULL) return 0;
    /* The caller may immediately reuse or release its surface after this copy. */
    memcpy(bitmap.bitmapData, pixels, (size_t)pixel_width * (size_t)pixel_height * 4);
    int index = moxi_custom_bitmap_count++;
    moxi_custom_bitmaps[index] = bitmap;
    moxi_custom_bitmap_frames[index] = NSMakeRect(x, y, width, height);
    moxi_custom_bitmap_opacities[index] = fminf(1.0f, fmaxf(0.0f, opacity));
    moxi_custom_bitmap_clip_enabled[index] = moxi_custom_clip_enabled;
    moxi_custom_bitmap_clip_frames[index] = moxi_custom_clip_frame;
    moxi_custom_paint_cache_invalidate();
    return 1;
}

void moxi_window_add_custom_rect(
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float stroke_red,
    float stroke_green,
    float stroke_blue,
    float stroke_alpha,
    float stroke_width
) {
    if (moxi_custom_rect_count >= MOXI_MAX_CUSTOM_RECTS) {
        moxi_command_overflow_count += 1;
        return;
    }
    int index = moxi_custom_rect_count;
    moxi_custom_rect_frames[index] = NSMakeRect(x, y, width, height);
    moxi_copy_color(
        moxi_custom_rect_fills[index],
        fill_red,
        fill_green,
        fill_blue,
        fill_alpha
    );
    moxi_copy_color(
        moxi_custom_rect_strokes[index],
        stroke_red,
        stroke_green,
        stroke_blue,
        stroke_alpha
    );
    moxi_custom_rect_stroke_widths[index] = stroke_width;
    moxi_custom_rect_radii[index] = 0.0;
    moxi_custom_rect_count += 1;
    moxi_custom_paint_cache_invalidate();
}

void moxi_window_add_custom_rounded_rect(
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float stroke_red,
    float stroke_green,
    float stroke_blue,
    float stroke_alpha,
    float stroke_width,
    float radius
) {
    int previous_count = moxi_custom_rect_count;
    moxi_window_add_custom_rect(
        x,
        y,
        width,
        height,
        fill_red,
        fill_green,
        fill_blue,
        fill_alpha,
        stroke_red,
        stroke_green,
        stroke_blue,
        stroke_alpha,
        stroke_width
    );
    if (moxi_custom_rect_count > previous_count) {
        moxi_custom_rect_radii[previous_count] = radius > 0.0 ? radius : 0.0;
    }
}

void moxi_window_add_custom_line(
    float start_x,
    float start_y,
    float end_x,
    float end_y,
    float red,
    float green,
    float blue,
    float alpha,
    float width
) {
    if (moxi_custom_line_count >= MOXI_MAX_CUSTOM_LINES) {
        moxi_command_overflow_count += 1;
        return;
    }
    int index = moxi_custom_line_count;
    moxi_custom_line_starts[index] = NSMakePoint(start_x, start_y);
    moxi_custom_line_ends[index] = NSMakePoint(end_x, end_y);
    moxi_copy_color(moxi_custom_line_colors[index], red, green, blue, alpha);
    moxi_custom_line_widths[index] = width > 0.0 ? width : 1.0;
    moxi_custom_line_count += 1;
    moxi_custom_paint_cache_invalidate();
}

void moxi_window_add_custom_circle(
    float center_x,
    float center_y,
    float radius,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float stroke_red,
    float stroke_green,
    float stroke_blue,
    float stroke_alpha,
    float stroke_width
) {
    if (moxi_custom_circle_count >= MOXI_MAX_CUSTOM_CIRCLES) {
        moxi_command_overflow_count += 1;
        return;
    }
    int index = moxi_custom_circle_count;
    moxi_custom_circle_centers[index] = NSMakePoint(center_x, center_y);
    moxi_custom_circle_radii[index] = radius > 0.0 ? radius : 0.0;
    moxi_copy_color(
        moxi_custom_circle_fills[index],
        fill_red,
        fill_green,
        fill_blue,
        fill_alpha
    );
    moxi_copy_color(
        moxi_custom_circle_strokes[index],
        stroke_red,
        stroke_green,
        stroke_blue,
        stroke_alpha
    );
    moxi_custom_circle_stroke_widths[index] = stroke_width;
    moxi_custom_circle_count += 1;
    moxi_custom_paint_cache_invalidate();
}

void moxi_window_add_custom_text(
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float red,
    float green,
    float blue,
    float alpha,
    float font_size
) {
    if (moxi_custom_text_count >= MOXI_MAX_CUSTOM_TEXT || text == NULL) {
        if (moxi_custom_text_count >= MOXI_MAX_CUSTOM_TEXT) {
            moxi_command_overflow_count += 1;
        }
        return;
    }
    int index = moxi_custom_text_count;
    moxi_custom_texts[index] = [[NSString alloc] initWithUTF8String:text];
    if (moxi_custom_texts[index] == nil) {
        return;
    }
    moxi_custom_text_frames[index] = NSMakeRect(x, y, width, height);
    moxi_copy_color(
        moxi_custom_text_colors[index],
        red,
        green,
        blue,
        alpha
    );
    moxi_custom_text_font_sizes[index] = font_size > 0.0 ? font_size : 14.0;
    moxi_custom_text_count += 1;
    moxi_custom_paint_cache_invalidate();
}

// These FFI values correspond to the constants in moxi.scene_text.
typedef NS_ENUM(int, MoxiTextAlign) { MoxiAlignStart = 1, MoxiAlignCenter, MoxiAlignEnd };
typedef NS_ENUM(int, MoxiTextBaseline) { MoxiAlphabetic = 1, MoxiMiddle, MoxiHanging };
typedef NS_ENUM(int, MoxiTextDirection) { MoxiAuto = 1, MoxiLtr, MoxiRtl };

// A styled scene label uses a typographic anchor. Legacy text uses a layout box.
static NSFont *moxi_scene_font(NSString *family, CGFloat size, NSInteger weight, BOOL italic) {
    if ([family isEqualToString:@"sans-serif"]) family = @"Arial";
    if ([family isEqualToString:@"serif"]) family = @"Times New Roman";
    if ([family isEqualToString:@"monospace"]) family = @"Menlo";
    NSFontManager *manager = NSFontManager.sharedFontManager;
    if ([family isEqualToString:@"system-ui"]) {
        NSFont *font = [NSFont systemFontOfSize:size weight:weight >= 600 ? NSFontWeightBold : NSFontWeightRegular];
        return italic ? [manager convertFont:font toHaveTrait:NSItalicFontMask] : font;
    }
    NSFontTraitMask traits = (weight >= 600 ? NSBoldFontMask : 0) | (italic ? NSItalicFontMask : 0);
    return [manager fontWithFamily:family traits:traits weight:weight >= 600 ? 9 : 5 size:size];
}

static NSFont *moxi_resolved_scene_font(const char *family, const char *fallback,
                                        float size, int weight, int italic) {
    return moxi_scene_font(@(family), size, weight, italic)
        ?: moxi_scene_font(@(fallback), size, weight, italic)
        ?: [NSFont systemFontOfSize:size];
}

// Optional ABI discovered by the portable plot layout when the AppKit host is linked.
__attribute__((used, visibility("default")))
void moxi_window_measure_axis_line(const char *text, const char *family, const char *fallback,
                                   float size, int weight, int italic, float *result) {
    @autoreleasepool {
        NSFont *font = moxi_resolved_scene_font(family, fallback, size, weight, italic);
        NSAttributedString *string = [[NSAttributedString alloc] initWithString:@(text)
            attributes:@{NSFontAttributeName:font}];
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
        CGFloat descent;
        result[0] = CTLineGetTypographicBounds(line, NULL, &descent, NULL);
        CGRect ink = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
        if (CGRectIsEmpty(ink)) ink = CGRectZero;
        // Reserve a baseline for capital letters and numerals. Individual ink
        // bounds also account for ascenders, accents, and fallback glyphs.
        result[1] = ceil(font.capHeight);
        result[2] = round(descent);
        result[3] = CGRectGetMinX(ink);
        result[4] = CGRectGetMaxX(ink);
        result[5] = CGRectGetMaxY(ink);
        result[6] = -CGRectGetMinY(ink);
        CFRelease(line);
    }
}

void moxi_window_add_anchored_text(const char *text, float x, float y,
        float red, float green, float blue, float alpha, float size,
        const char *family, const char *fallback, int weight, int italic,
        MoxiTextAlign align, MoxiTextBaseline baseline, MoxiTextDirection direction) {
    int index = moxi_custom_text_count;
    moxi_window_add_custom_text(text, x, y, 0, 0, red, green, blue, alpha, size);
    if (index == moxi_custom_text_count) return;
    NSFont *font = moxi_resolved_scene_font(family, fallback, size, weight, italic);
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    // SceneTextStyle direction and alignment use logical start/end.
    paragraph.baseWritingDirection = direction == MoxiRtl ? NSWritingDirectionRightToLeft
        : direction == MoxiLtr ? NSWritingDirectionLeftToRight : NSWritingDirectionNatural;
    NSAttributedString *line = [[NSAttributedString alloc] initWithString:moxi_custom_texts[index]
        attributes:@{NSFontAttributeName: font,
                     NSForegroundColorAttributeName: moxi_scene_color(moxi_custom_text_colors[index]),
                     NSParagraphStyleAttributeName: paragraph}];
    CTLineRef shaped = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)line);
    CGFloat width = CTLineGetTypographicBounds(shaped, NULL, NULL, NULL);
    CFRelease(shaped);
    if (align == MoxiAlignCenter) x -= width * 0.5;
    else if (direction == MoxiRtl ? align == MoxiAlignStart : align == MoxiAlignEnd) x -= width;
    CGFloat ascent = font.ascender;
    if (baseline == MoxiMiddle) y += font.xHeight * 0.5;
    else if (baseline == MoxiHanging) y += ascent * 0.8;
    // drawAtPoint uses the text layout baseline, which AppKit rounds for
    // each font. The continuous ascender differs even at ordinary sizes.
    static NSLayoutManager *metrics;
    if (!metrics) metrics = [NSLayoutManager new];
    CGFloat textBaseline = [metrics defaultBaselineOffsetForFont:font];
    moxi_custom_text_frames[index].origin = NSMakePoint(x, y - textBaseline);
    moxi_current_context()->anchoredText[index] = line;
}

void moxi_window_end_frame(void) {
    if (moxi_canvas != nil) {
        [moxi_canvas finishMoxiFrame];
        // The caller may block indefinitely after publication. Flush the live
        // window now rather than requiring another event to trigger AppKit's
        // usual end-of-loop display pass. Bitmap-only renderers have no window.
        if (moxi_canvas.window != nil) {
            [NSApp updateWindows];
            [moxi_canvas displayIfNeeded];
            [CATransaction flush];
        }
    }
}

void moxi_window_begin_accessibility(void) {
    moxi_accessibility_capture_previous();
    moxi_accessibility_reset_storage();
}

void moxi_window_set_accessibility_at(
    int index,
    int id,
    int parent_id,
    int role,
    const char *label,
    const char *value,
    const char *hint,
    float x,
    float y,
    float width,
    float height,
    int enabled,
    int focused,
    int selected,
    int checked,
    int expanded,
    int has_value_range,
    float value_min,
    float value_max,
    float value_now,
    int actions
) {
    @autoreleasepool {
        if (index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        moxi_accessibility_ids[index] = id;
        moxi_accessibility_parent_ids[index] = parent_id;
        moxi_accessibility_roles[index] = role;
        moxi_accessibility_labels[index] = label == NULL
            ? @""
            : [NSString stringWithUTF8String:label];
        if (moxi_accessibility_labels[index] == nil) {
            moxi_accessibility_labels[index] = @"";
        }
        moxi_accessibility_values[index] = value == NULL
            ? @""
            : [NSString stringWithUTF8String:value];
        if (moxi_accessibility_values[index] == nil) {
            moxi_accessibility_values[index] = @"";
        }
        moxi_accessibility_hints[index] = hint == NULL
            ? @""
            : [NSString stringWithUTF8String:hint];
        if (moxi_accessibility_hints[index] == nil) {
            moxi_accessibility_hints[index] = @"";
        }
        moxi_accessibility_frames[index] = NSMakeRect(x, y, width, height);
        moxi_accessibility_enabled[index] = enabled != 0;
        moxi_accessibility_focused[index] = focused != 0;
        moxi_accessibility_selected[index] = selected != 0;
        moxi_accessibility_checked[index] = checked != 0;
        moxi_accessibility_expanded[index] = expanded != 0;
        moxi_accessibility_has_value_range[index] = has_value_range != 0;
        moxi_accessibility_value_min[index] = value_min;
        moxi_accessibility_value_max[index] = value_max;
        moxi_accessibility_value_now[index] = value_now;
        moxi_accessibility_actions[index] = actions;
        if (focused != 0 && role == MOXI_ROLE_TEXT_INPUT) {
            moxi_accessibility_focused_text_input = YES;
        }
        if (index + 1 > moxi_accessibility_count) {
            moxi_accessibility_count = index + 1;
        }
    }
}

void moxi_window_end_accessibility(void) {
    if (!moxi_accessibility_focused_text_input) {
        moxi_clear_marked_text();
    }
    moxi_accessibility_build_elements();
}

void moxi_window_set_clip(
    int enabled,
    float x,
    float y,
    float width,
    float height
) {
    moxi_current_clip_enabled = enabled != 0;
    moxi_current_clip_frame = NSMakeRect(x, y, width, height);
}

void moxi_window_set_surface(
    float red,
    float green,
    float blue,
    float alpha
) {
    moxi_copy_color(moxi_surface_fill, red, green, blue, alpha);
    if (moxi_canvas != nil) {
        [moxi_canvas setNeedsDisplay:YES];
    }
}

static void moxi_window_set_panel_impl(
    int slot,
    float x,
    float y,
    float width,
    float height,
    float red,
    float green,
    float blue,
    float alpha,
    float radius,
    int clip_enabled,
    float clip_x,
    float clip_y,
    float clip_width,
    float clip_height
) {
    if (slot < 0 || slot >= MOXI_MAX_DRAW_COMMANDS) {
        if (slot >= MOXI_MAX_DRAW_COMMANDS) {
            moxi_command_overflow_count += 1;
        }
        return;
    }
    moxi_ensure_table_capacity(slot + 1);
    moxi_panel_frames[slot] = NSMakeRect(x, y, width, height);
    moxi_copy_color(moxi_panel_fills[slot], red, green, blue, alpha);
    moxi_panel_radii[slot] = radius;
    moxi_panel_clip_enabled[slot] = clip_enabled != 0;
    moxi_panel_clip_frames[slot] = NSMakeRect(
        clip_x,
        clip_y,
        clip_width,
        clip_height
    );
    if (slot + 1 > moxi_panel_count) {
        moxi_panel_count = slot + 1;
    }
    if (moxi_canvas != nil) {
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_set_panel_at(
    int slot,
    float x,
    float y,
    float width,
    float height,
    float red,
    float green,
    float blue,
    float alpha,
    float radius,
    int clip_enabled,
    float clip_x,
    float clip_y,
    float clip_width,
    float clip_height
) {
    moxi_window_set_panel_impl(
        slot,
        x,
        y,
        width,
        height,
        red,
        green,
        blue,
        alpha,
        radius,
        clip_enabled,
        clip_x,
        clip_y,
        clip_width,
        clip_height
    );
}

void moxi_window_set_panel(
    float x,
    float y,
    float width,
    float height,
    float red,
    float green,
    float blue,
    float alpha,
    float radius
) {
    moxi_window_set_panel_impl(
        0,
        x,
        y,
        width,
        height,
        red,
        green,
        blue,
        alpha,
        radius,
        moxi_current_clip_enabled ? 1 : 0,
        moxi_current_clip_frame.origin.x,
        moxi_current_clip_frame.origin.y,
        moxi_current_clip_frame.size.width,
        moxi_current_clip_frame.size.height
    );
}

void moxi_window_set_native_widget_at(
    int index,
    int kind,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    int focused,
    int enabled,
    int selected,
    int expanded
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        MoxiNativeWidgetSlot *slot = &moxi_native_widget_slots[index];
        slot->text = text == NULL ? @"" : [NSString stringWithUTF8String:text];
        if (slot->text == nil) {
            slot->text = @"";
        }
        slot->frame = NSMakeRect(x, y, width, height);
        moxi_copy_color(slot->fill, fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(slot->textColor, text_red, text_green, text_blue, text_alpha);
        slot->radius = radius;
        slot->fontSize = font_size;
        slot->kind = kind;
        slot->focused = focused != 0;
        slot->enabled = enabled != 0;
        slot->selected = selected != 0;
        slot->expanded = expanded != 0;
        slot->clipEnabled = moxi_current_clip_enabled;
        slot->clipFrame = moxi_current_clip_frame;
        if (index + 1 > moxi_native_widget_count) {
            moxi_native_widget_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_set_scrollbar_at(
    int index,
    float track_x,
    float track_y,
    float track_width,
    float track_height,
    float thumb_x,
    float thumb_y,
    float thumb_width,
    float thumb_height,
    float track_red,
    float track_green,
    float track_blue,
    float track_alpha,
    float thumb_red,
    float thumb_green,
    float thumb_blue,
    float thumb_alpha,
    float radius,
    int visible
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        MoxiScrollbarSlot *slot = &moxi_scrollbar_slots[index];
        slot->track = NSMakeRect(track_x, track_y, track_width, track_height);
        slot->thumb = NSMakeRect(thumb_x, thumb_y, thumb_width, thumb_height);
        moxi_copy_color(slot->trackColor, track_red, track_green, track_blue, track_alpha);
        moxi_copy_color(slot->thumbColor, thumb_red, thumb_green, thumb_blue, thumb_alpha);
        slot->radius = radius > 0.0 ? radius : 0.0;
        slot->visible = visible != 0;
        slot->clipEnabled = moxi_current_clip_enabled;
        slot->clipFrame = moxi_current_clip_frame;
        if (index + 1 > moxi_scrollbar_count) {
            moxi_scrollbar_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

// Internal bridge for backend-native images. The selected window owns the registration.
void moxi_window_bind_native_image(int resource_id, void *native_image) {
    if (resource_id < 0) return;
    int slot = -1;
    int allocatedCapacity = moxi_current_context()->tableCapacity;
    for (int i = 0; i < allocatedCapacity; i++) {
        if (moxi_registered_image_ids[i] == resource_id) {
            slot = i;
            break;
        }
        if (slot < 0 && moxi_registered_image_ids[i] < 0) {
            slot = i;
        }
    }
    if (slot < 0 && allocatedCapacity < MOXI_MAX_DRAW_COMMANDS) {
        slot = allocatedCapacity;
        moxi_ensure_table_capacity(slot + 1);
    }
    if (slot < 0) {
        return;
    }
    moxi_registered_image_ids[slot] = resource_id;
    moxi_registered_images[slot] = (__bridge NSImage *)native_image;
}

void moxi_window_register_image(int resource_id, const char *source) {
    @autoreleasepool {
        if (resource_id < 0 || source == NULL) {
            return;
        }
        NSString *path = [NSString stringWithUTF8String:source];
        if (path == nil) {
            path = @"";
        }
        NSImage *image = [[NSImage alloc] initWithContentsOfFile:path];
        if (image == nil && [path length] > 0) {
            image = [NSImage imageNamed:path];
        }
        moxi_window_bind_native_image(resource_id, (__bridge void *)image);
    }
}

void moxi_window_set_image_at(
    int index,
    int resource_id,
    const char *alt_text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        moxi_image_resource_ids[index] = resource_id;
        moxi_image_resources[index] = nil;
        moxi_image_nearest[index] = NO;
        int allocatedCapacity = moxi_current_context()->tableCapacity;
        for (int i = 0; i < allocatedCapacity; i++) {
            if (moxi_registered_image_ids[i] == resource_id) {
                moxi_image_resources[index] = moxi_registered_images[i];
                break;
            }
        }
        moxi_image_alt_texts[index] = alt_text == NULL
            ? @""
            : [NSString stringWithUTF8String:alt_text];
        if (moxi_image_alt_texts[index] == nil) {
            moxi_image_alt_texts[index] = @"";
        }
        moxi_image_frames[index] = NSMakeRect(x, y, width, height);
        moxi_copy_color(moxi_image_fill_colors[index], fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(moxi_image_text_colors[index], text_red, text_green, text_blue, text_alpha);
        moxi_image_radii[index] = radius;
        moxi_image_clip_enabled[index] = moxi_current_clip_enabled;
        moxi_image_clip_frames[index] = moxi_current_clip_frame;
        if (index + 1 > moxi_image_count) {
            moxi_image_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}


void moxi_window_set_label_background(int index, float r, float g, float b, float a, float radius) {
    if (index < 0 || index >= moxi_label_count) return;
    moxi_copy_color(moxi_label_fills[index], r, g, b, a);
    moxi_label_radii[index] = radius;
}

void moxi_window_set_label_badge(int index, int enabled, float horizontal_padding) {
    if (index < 0 || index >= moxi_label_count) return;
    moxi_label_badges[index] = enabled != 0;
    moxi_label_padding[index] = MAX(0.0, horizontal_padding);
}

void moxi_window_set_button_border(int index, float r, float g, float b, float a, float width) {
    if (index < 0 || index >= moxi_button_count) return;
    moxi_copy_color(moxi_button_borders[index], r, g, b, a);
    moxi_button_border_widths[index] = width;
}

void moxi_window_set_label_at(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float font_size,
    int wrap_text
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);

        NSString *label = text == NULL
            ? @""
            : [NSString stringWithUTF8String:text];
        moxi_label_fills[index][3] = 0;
        moxi_label_badges[index] = NO;
        moxi_label_padding[index] = 0.0;
        moxi_label_texts[index] = label;
        moxi_label_paragraphs[index] = nil;
        moxi_label_frames[index] = NSMakeRect(x, y, width, height);
        moxi_copy_color(moxi_label_text_colors[index], text_red, text_green, text_blue, text_alpha);
        moxi_label_font_sizes[index] = font_size;
        moxi_label_wraps[index] = wrap_text != 0;
        moxi_label_clip_enabled[index] = moxi_current_clip_enabled;
        moxi_label_clip_frames[index] = moxi_current_clip_frame;
        if (index + 1 > moxi_label_count) {
            moxi_label_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_hide(void) {
    [moxi_window orderOut:nil];
}

// Called by the retained adapter before submitting its focused editor slot.
// Slot movement preserves composition; a different semantic key starts a new edit.
void moxi_window_text_editor_key(int key) {
    if (moxi_retained_text_editor_key == key) return;
    if (moxi_canvas != nil) {
        [(MoxiFieldEditor *)moxi_canvas.singleLineEditor invalidateMarkedEdit];
        moxi_canvas.synchronizingNativeTextEditor = YES;
        NSText *fieldEditor = [moxi_canvas.window fieldEditor:NO forObject:moxi_canvas.nativeTextEditor];
        if ([fieldEditor respondsToSelector:@selector(unmarkText)])
            [(NSTextView *)fieldEditor unmarkText];
        moxi_canvas.nativeTextEditorValue = nil;
        moxi_canvas.synchronizingNativeTextEditor = NO;
    }
    moxi_retained_text_editor_key = key;
}

// Private FormulaApp bridge. Call immediately before polling this instance,
// with the actual committed model text. Normal queue users never invoke this.
void moxi_window_text_editor_exact_key(int key) {
    if (moxi_canvas.exactTextEditorKey.intValue != key)
        [(MoxiFieldEditor *)moxi_canvas.singleLineEditor invalidateMarkedEdit];
    moxi_canvas.exactTextEditorKey = @(key);
}
int moxi_window_prepare_text_edit(int expected_key, const char *expected_text) {
    if (![NSThread isMainThread] || !expected_text || !moxi_canvas ||
        !moxi_canvas.exactTextEditorKey ||
        moxi_canvas.exactTextEditorKey.intValue != expected_key ||
        !moxi_has_pending_events()) return 0;
    MoxiQueuedEvent *queued = &moxi_event_queue[moxi_event_queue_head];
    NSString *before = queued->exactBefore;
    NSString *replacement = queued->exactReplacement;
    MoxiMarkedCommit *markedCommit = queued->markedCommit;
    NSRange range = queued->exactRange;
    // One attempt per owning entry. Failure preserves the full payload.
    int drops = queued->exactDropCount;
    moxi_clear_queued_text_edit(queued);
    if (!before || !replacement || (markedCommit && !markedCommit.valid)) return 0;
    NSString *expected = [NSString stringWithUTF8String:expected_text];
    if (queued->kind != MOXI_EVENT_TEXT_INPUT || queued->target != expected_key ||
        ![before isEqualToString:expected] ||
        drops != moxi_event_dropped_count ||
        range.location > before.length || range.length > before.length-range.location ||
        ![[before stringByReplacingCharactersInRange:range withString:replacement]
            isEqualToString:queued->text]) return 0;
    queued->selectionStart = moxi_codepoint_index_for_utf16(before,range.location);
    queued->selectionEnd = moxi_codepoint_index_for_utf16(before,NSMaxRange(range));
    queued->text = replacement;
    queued->codepoint = moxi_first_codepoint(replacement);
    return 1;
}

// Read the selected window's committed single-line selection without changing
// focus or creating a field editor. Callers select a live instance first.
enum {
    MOXI_TEXT_SELECTION_UNAVAILABLE = 0,
    MOXI_TEXT_SELECTION_COMMITTED = 1,
    MOXI_TEXT_SELECTION_MARKED = 2,
    MOXI_TEXT_SELECTION_OUT_OF_SYNC = 3,
};
int moxi_window_text_editor_selection(int expected_key, const char *expected_text,
                                    int *start, int *end) {
    if (![NSThread isMainThread] || !expected_text || !start || !end)
        return MOXI_TEXT_SELECTION_UNAVAILABLE;
    NSTextField *field = moxi_canvas.nativeTextEditor;
    if (!moxi_window || !moxi_canvas || !field || field.hidden ||
        moxi_canvas.window != moxi_window || field.window != moxi_window ||
        moxi_retained_text_editor_key != expected_key)
        return MOXI_TEXT_SELECTION_UNAVAILABLE;
    NSTextView *editor = (NSTextView *)field.currentEditor;
    if (!editor || editor != moxi_canvas.singleLineEditor ||
        editor != moxi_window.firstResponder || ![editor isKindOfClass:NSTextView.class])
        return MOXI_TEXT_SELECTION_UNAVAILABLE;
    if (editor.hasMarkedText) return MOXI_TEXT_SELECTION_MARKED;
    NSString *expected = [NSString stringWithUTF8String:expected_text];
    NSString *actual = editor.string;
    if (!expected || ![actual isEqualToString:expected])
        return MOXI_TEXT_SELECTION_OUT_OF_SYNC;
    if (editor.selectedRanges.count != 1) return MOXI_TEXT_SELECTION_UNAVAILABLE;
    NSRange range = editor.selectedRange;
    if (range.location == NSNotFound || range.location > actual.length ||
        range.length > actual.length - range.location)
        return MOXI_TEXT_SELECTION_UNAVAILABLE;
    int first = moxi_codepoint_index_for_utf16(actual, range.location);
    int last = moxi_codepoint_index_for_utf16(actual, NSMaxRange(range));
    if (moxi_utf16_index_for_codepoint(actual, first) != range.location ||
        moxi_utf16_index_for_codepoint(actual, last) != NSMaxRange(range))
        return MOXI_TEXT_SELECTION_UNAVAILABLE;
    *start = first;
    *end = last;
    return MOXI_TEXT_SELECTION_COMMITTED;
}

// Install after set_label_at: the ordinary slot owns bounds, color and clipping.
// ARC keeps the immutable paragraph alive through deferred drawRect calls.
void moxi_window_set_paragraph_at(int index, uintptr_t handle) {
    if (index < 0 || index >= moxi_label_count) return;
    moxi_label_paragraphs[index] = (__bridge id<MoxiParagraphDrawing>)(void *)handle;
}

void moxi_window_set_label(
    const char *text,
    float x,
    float y,
    float width,
    float height
) {
    moxi_window_set_label_at(0, text, x, y, width, height, 1.0, 1.0, 1.0, 1.0, 24.0, 0);
}

void moxi_window_set_button_at(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    int wrap_text,
    int focused,
    int hovered,
    int pressed,
    int enabled
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);

        NSString *button = text == NULL
            ? @""
            : [NSString stringWithUTF8String:text];
        moxi_button_texts[index] = button;
        moxi_button_frames[index] = NSMakeRect(x, y, width, height);
        moxi_copy_color(moxi_button_fill_colors[index], fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(moxi_button_text_colors[index], text_red, text_green, text_blue, text_alpha);
        moxi_button_border_widths[index] = 0;
        moxi_button_radii[index] = radius;
        moxi_button_font_sizes[index] = font_size;
        moxi_button_wraps[index] = wrap_text != 0;
        moxi_button_clip_enabled[index] = moxi_current_clip_enabled;
        moxi_button_clip_frames[index] = moxi_current_clip_frame;
        moxi_button_focused[index] = focused != 0;
        moxi_button_hovered[index] = hovered != 0;
        moxi_button_pressed[index] = pressed != 0;
        moxi_button_enabled[index] = enabled != 0;
        if (index + 1 > moxi_button_count) {
            moxi_button_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_set_button(
    const char *text,
    float x,
    float y,
    float width,
    float height
) {
    moxi_window_set_button_at(
        0, text, x, y, width, height,
        0.18, 0.48, 0.92, 1.0,
        1.0, 1.0, 1.0, 1.0,
        10.0, 16.0, 0, 0, 0, 0, 1
    );
}

void moxi_window_set_checkbox_at(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    int focused,
    int hovered,
    int pressed,
    int enabled,
    int checked
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        moxi_checkbox_texts[index] = text == NULL
            ? @""
            : [NSString stringWithUTF8String:text];
        moxi_checkbox_frames[index] = NSMakeRect(x, y, width, height);
        moxi_copy_color(moxi_checkbox_fill_colors[index], fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(moxi_checkbox_text_colors[index], text_red, text_green, text_blue, text_alpha);
        moxi_checkbox_radii[index] = radius;
        moxi_checkbox_font_sizes[index] = font_size;
        moxi_checkbox_clip_enabled[index] = moxi_current_clip_enabled;
        moxi_checkbox_clip_frames[index] = moxi_current_clip_frame;
        moxi_checkbox_focused[index] = focused != 0;
        moxi_checkbox_hovered[index] = hovered != 0;
        moxi_checkbox_pressed[index] = pressed != 0;
        moxi_checkbox_enabled[index] = enabled != 0;
        moxi_checkbox_checked[index] = checked != 0;
        if (index + 1 > moxi_checkbox_count) {
            moxi_checkbox_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_set_progress_at(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    float progress
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        moxi_progress_texts[index] = text == NULL
            ? @""
            : [NSString stringWithUTF8String:text];
        moxi_progress_frames[index] = NSMakeRect(x, y, width, height);
        moxi_copy_color(moxi_progress_fill_colors[index], fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(moxi_progress_text_colors[index], text_red, text_green, text_blue, text_alpha);
        moxi_progress_radii[index] = radius;
        moxi_progress_font_sizes[index] = font_size;
        moxi_progress_values[index] = MIN(1.0, MAX(0.0, progress));
        moxi_progress_clip_enabled[index] = moxi_current_clip_enabled;
        moxi_progress_clip_frames[index] = moxi_current_clip_frame;
        if (index + 1 > moxi_progress_count) {
            moxi_progress_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_set_slider_at(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    float value,
    int focused,
    int hovered,
    int pressed,
    int enabled
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        MoxiSliderSlot *slot = &moxi_slider_slots[index];
        slot->text = text == NULL ? @"" : [NSString stringWithUTF8String:text];
        if (slot->text == nil) {
            slot->text = @"";
        }
        slot->frame = NSMakeRect(x, y, width, height);
        moxi_copy_color(slot->fill, fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(slot->textColor, text_red, text_green, text_blue, text_alpha);
        slot->radius = radius;
        slot->fontSize = font_size;
        slot->value = MIN(1.0, MAX(0.0, value));
        slot->focused = focused != 0;
        slot->hovered = hovered != 0;
        slot->pressed = pressed != 0;
        slot->enabled = enabled != 0;
        slot->clipEnabled = moxi_current_clip_enabled;
        slot->clipFrame = moxi_current_clip_frame;
        if (index + 1 > moxi_slider_count) {
            moxi_slider_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

static void moxi_window_set_toggle_at_impl(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    int focused,
    int hovered,
    int pressed,
    int enabled,
    int checked,
    int radio
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);
        MoxiToggleSlot *slot = &moxi_toggle_slots[index];
        slot->text = text == NULL ? @"" : [NSString stringWithUTF8String:text];
        if (slot->text == nil) {
            slot->text = @"";
        }
        slot->frame = NSMakeRect(x, y, width, height);
        moxi_copy_color(slot->fill, fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(slot->textColor, text_red, text_green, text_blue, text_alpha);
        slot->radius = radius;
        slot->fontSize = font_size;
        slot->focused = focused != 0;
        slot->hovered = hovered != 0;
        slot->pressed = pressed != 0;
        slot->enabled = enabled != 0;
        slot->checked = checked != 0;
        slot->radio = radio != 0;
        slot->clipEnabled = moxi_current_clip_enabled;
        slot->clipFrame = moxi_current_clip_frame;
        if (index + 1 > moxi_toggle_count) {
            moxi_toggle_count = index + 1;
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

void moxi_window_set_toggle_at(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    int focused,
    int hovered,
    int pressed,
    int enabled,
    int checked,
    int radio
) {
    moxi_window_set_toggle_at_impl(
        index,
        text,
        x,
        y,
        width,
        height,
        fill_red,
        fill_green,
        fill_blue,
        fill_alpha,
        text_red,
        text_green,
        text_blue,
        text_alpha,
        radius,
        font_size,
        focused,
        hovered,
        pressed,
        enabled,
        checked,
        radio
    );
}

void moxi_window_set_text_input_at(
    int index,
    const char *text,
    float x,
    float y,
    float width,
    float height,
    float fill_red,
    float fill_green,
    float fill_blue,
    float fill_alpha,
    float text_red,
    float text_green,
    float text_blue,
    float text_alpha,
    float radius,
    float font_size,
    int wrap_text,
    int focused,
    int cursor,
    int selection_start,
    int selection_end,
    const char *composition,
    int composition_selection_start,
    int composition_selection_end
) {
    @autoreleasepool {
        if (moxi_canvas == nil || index < 0 || index >= MOXI_MAX_DRAW_COMMANDS) {
            if (index >= MOXI_MAX_DRAW_COMMANDS) {
                moxi_command_overflow_count += 1;
            }
            return;
        }
        moxi_ensure_table_capacity(index + 1);

        NSString *input = text == NULL
            ? @""
            : [NSString stringWithUTF8String:text];
        moxi_text_input_texts[index] = input;
        moxi_text_input_frames[index] = NSMakeRect(x, y, width, height);
        moxi_copy_color(moxi_text_input_fill_colors[index], fill_red, fill_green, fill_blue, fill_alpha);
        moxi_copy_color(moxi_text_input_text_colors[index], text_red, text_green, text_blue, text_alpha);
        moxi_text_input_radii[index] = radius;
        moxi_text_input_font_sizes[index] = font_size;
        moxi_text_input_wraps[index] = wrap_text != 0;
        moxi_text_input_clip_enabled[index] = moxi_current_clip_enabled;
        moxi_text_input_clip_frames[index] = moxi_current_clip_frame;
        moxi_text_input_focused[index] = focused != 0;
        moxi_text_input_cursors[index] = cursor;
        moxi_text_input_selection_starts[index] = selection_start;
        moxi_text_input_selection_ends[index] = selection_end;
        moxi_text_input_compositions[index] = composition == NULL
            ? @""
            : [NSString stringWithUTF8String:composition];
        if (moxi_text_input_compositions[index] == nil) {
            moxi_text_input_compositions[index] = @"";
        }
        moxi_text_input_composition_selection_starts[index] = composition_selection_start;
        moxi_text_input_composition_selection_ends[index] = composition_selection_end;
        if (focused != 0) {
            moxi_active_text_input_index = index;
        }
        if (index + 1 > moxi_text_input_count) {
            moxi_text_input_count = index + 1;
        }
        if (focused != 0) {
            if (moxi_text_input_wraps[index]) [moxi_canvas showNativeMultilineEditorForIndex:index];
            else [moxi_canvas showNativeTextEditorForIndex:index];
        }
        [moxi_canvas setNeedsDisplay:YES];
    }
}

static void moxi_update_surface_metrics(void) {
    if (moxi_canvas == nil) return;
    CGFloat width = NSWidth(moxi_canvas.bounds);
    CGFloat height = NSHeight(moxi_canvas.bounds);
    CGFloat scale = moxi_window.backingScaleFactor;
    if (width != moxi_last_canvas_width || height != moxi_last_canvas_height ||
        scale != moxi_last_canvas_scale) {
        moxi_last_canvas_width = width;
        moxi_last_canvas_height = height;
        moxi_last_canvas_scale = scale;
        moxi_queue_event(MOXI_EVENT_WINDOW_RESIZED);
    }
}

void moxi_window_pump(void) {
    @autoreleasepool {
        while (moxi_window_opened && moxi_event_queue_count == 0) {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                untilDate:[NSDate distantPast] inMode:NSDefaultRunLoopMode dequeue:YES];
            if (event == nil) break;
            [NSApp sendEvent:event];
        }
        [NSApp updateWindows];
        moxi_update_surface_metrics();
    }
}

void moxi_window_wait(float timeout_seconds) {
    @autoreleasepool {
        moxi_update_surface_metrics();
        if (!moxi_window_opened || moxi_event_queue_count > 0 || timeout_seconds == 0) return;
        NSDate *deadline = timeout_seconds < 0 ? [NSDate distantFuture] :
            [NSDate dateWithTimeIntervalSinceNow:timeout_seconds];
        moxi_waiting_for_event = YES;
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
            untilDate:deadline inMode:NSDefaultRunLoopMode dequeue:YES];
        moxi_waiting_for_event = NO;
        if (event != nil) [NSApp sendEvent:event];
        [NSApp updateWindows];
        moxi_update_surface_metrics();
    }
}

float moxi_window_scale_factor(void) {
    CGFloat scale = moxi_window.backingScaleFactor;
    return scale > 0 ? (float)scale : 1.0f;
}

void moxi_window_close(void) {
    if (moxi_window_opened) [moxi_window close];
}

int moxi_window_timing_enabled(void) {
    return moxi_native_timing_active ? 1 : 0;
}

void moxi_window_timing_begin_dispatch(int event_kind) {
    if (!moxi_native_timing_active) {
        return;
    }
    uint64_t now = moxi_native_timing_now_ns();
    if (!moxi_native_timing.active) {
        moxi_native_timing_reset();
        moxi_native_timing.active = YES;
        moxi_native_timing.firstEventKind = event_kind;
        moxi_native_timing.lastEventKind = event_kind;
        moxi_native_timing.eventCount = 1;
        moxi_native_timing.queueDepthAtPoll = moxi_current_event_queue_depth;
        moxi_native_timing.receiptNs = moxi_current_event_receipt_ns;
        if (moxi_native_timing.receiptNs == 0) {
            moxi_native_timing.receiptNs = now;
        }
        moxi_native_timing.dispatchStartNs = now;
    } else {
        moxi_native_timing.lastEventKind = event_kind;
        moxi_native_timing.eventCount += 1;
    }
}

void moxi_window_timing_end_dispatch(void) {
    if (moxi_native_timing_active && moxi_native_timing.active) {
        moxi_native_timing.dispatchEndNs = moxi_native_timing_now_ns();
    }
}

void moxi_window_timing_begin_scene(void) {
    if (moxi_native_timing_active && moxi_native_timing.active) {
        moxi_native_timing.sceneStartNs = moxi_native_timing_now_ns();
    }
}

void moxi_window_timing_end_scene(void) {
    if (moxi_native_timing_active && moxi_native_timing.active) {
        moxi_native_timing.sceneEndNs = moxi_native_timing_now_ns();
    }
}

void moxi_window_timing_frame_ready(void) {
    if (moxi_native_timing_active && moxi_native_timing.active) {
        moxi_native_timing.frameReady = YES;
        moxi_native_timing.frameReadyNs = moxi_native_timing_now_ns();
    }
}

void moxi_window_timing_cancel(void) {
    if (moxi_native_timing_active) {
        moxi_native_timing_reset();
    }
}

int moxi_window_is_open(void) {
    return moxi_window_opened ? 1 : 0;
}

int moxi_window_poll_click(void) {
    BOOL hasClick = moxi_click_pending;
    moxi_click_pending = NO;
    return hasClick ? 1 : 0;
}

float moxi_window_click_x(void) {
    return moxi_last_click_x;
}

float moxi_window_click_y(void) {
    return moxi_last_click_y;
}

// Called on the UI thread between dispatches, before publishing a new root.
// Close is window state, not an input packet; resize packets remain ordered.
void moxi_window_reset_input(void) {
    moxi_event_kind = MOXI_EVENT_NONE;
    moxi_event_text_value = nil;
    moxi_event_target = -1;
    moxi_event_action = -1;
    moxi_click_pending = NO;
    moxi_mouse_is_down = NO;
    moxi_mouse_dragging = NO;
    moxi_interpreting_modifiers = 0;
    moxi_clear_marked_text();
    moxi_retained_text_editor_key = -1;
    if (moxi_canvas != nil) {
        moxi_canvas.synchronizingNativeTextEditor = YES;
        if (moxi_canvas.window != nil) {
            [moxi_canvas.inputContext discardMarkedText];
            [moxi_canvas.nativeTextEditor.inputContext discardMarkedText];
            NSText *editor = [moxi_canvas.window fieldEditor:NO forObject:moxi_canvas.nativeTextEditor];
            if ([editor respondsToSelector:@selector(unmarkText)]) {
                [(NSTextView *)editor unmarkText];
            }
        }
        moxi_canvas.nativeTextEditorValue = nil;
        moxi_canvas.nativeMultilineValue = nil;
        moxi_canvas.synchronizingNativeTextEditor = NO;
    }
    // AppKit's queue is process-wide. Remove only this window's pending input,
    // retaining sibling input and non-input events in their original order.
    NSEventMask input = NSEventMaskKeyDown | NSEventMaskKeyUp | NSEventMaskFlagsChanged |
        NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged |
        NSEventMaskRightMouseDown | NSEventMaskRightMouseUp | NSEventMaskRightMouseDragged |
        NSEventMaskOtherMouseDown | NSEventMaskOtherMouseUp | NSEventMaskOtherMouseDragged |
        NSEventMaskMouseMoved | NSEventMaskScrollWheel;
    NSMutableArray<NSEvent *> *retainedEvents = [NSMutableArray array];
    NSEvent *pending;
    while ((pending = [NSApp nextEventMatchingMask:NSEventMaskAny
        untilDate:[NSDate distantPast] inMode:NSDefaultRunLoopMode dequeue:YES]) != nil) {
        if (moxi_window == nil || pending.windowNumber != moxi_window.windowNumber ||
            (input & NSEventMaskFromType(pending.type)) == 0) {
            [retainedEvents addObject:pending];
        }
    }
    for (NSEvent *retainedEvent in retainedEvents.reverseObjectEnumerator) {
        [NSApp postEvent:retainedEvent atStart:YES];
    }
    // Native editor cleanup above may enqueue final composition callbacks.
    // Flush those too before the replacement model can receive input.
    int read = moxi_event_queue_head;
    int write = read;
    int retained = 0;
    const int count = moxi_event_queue_count;
    for (int i = 0; i < count; ++i) {
        if (moxi_event_queue[read].kind == MOXI_EVENT_WINDOW_RESIZED) {
            if (write != read) {
                moxi_event_queue[write] = moxi_event_queue[read];
            }
            write = (write + 1) % MOXI_EVENT_QUEUE_CAPACITY;
            ++retained;
        }
        read = (read + 1) % MOXI_EVENT_QUEUE_CAPACITY;
    }
    int clear = write;
    for (int i = retained; i < count; ++i) {
        moxi_event_queue[clear].text = nil;
        moxi_clear_queued_text_edit(&moxi_event_queue[clear]);
        moxi_event_queue[clear].kind = MOXI_EVENT_NONE;
        moxi_event_queue[clear].receivedAtNs = 0;
        clear = (clear + 1) % MOXI_EVENT_QUEUE_CAPACITY;
    }
    moxi_event_queue_tail = write;
    moxi_event_queue_count = retained;
}

int moxi_window_poll_event(void) {
    if (!moxi_has_pending_events()) {
        return MOXI_EVENT_NONE;
    }
    MoxiQueuedEvent *queued = &moxi_event_queue[moxi_event_queue_head];
    moxi_current_event_receipt_ns = queued->receivedAtNs;
    moxi_current_event_queue_depth = moxi_event_queue_count;
    moxi_event_kind = queued->kind;
    moxi_event_key = queued->key;
    moxi_event_click_count = queued->clickCount;
    moxi_event_modifiers = queued->modifiers;
    moxi_event_codepoint = queued->codepoint;
    moxi_event_selection_start = queued->selectionStart;
    moxi_event_selection_end = queued->selectionEnd;
    moxi_event_x = queued->x;
    moxi_event_y = queued->y;
    moxi_event_scroll_x = queued->scrollX;
    moxi_event_scroll_y = queued->scrollY;
    moxi_event_target = queued->target;
    moxi_event_action = queued->action;
    moxi_event_text_value = queued->text == nil ? nil : [queued->text copy];
    queued->text = nil;
    moxi_clear_queued_text_edit(queued);
    int kind = moxi_event_kind;
    queued->kind = MOXI_EVENT_NONE;
    moxi_event_queue_head =
        (moxi_event_queue_head + 1) % MOXI_EVENT_QUEUE_CAPACITY;
    moxi_event_queue_count -= 1;
    queued->receivedAtNs = 0;
    if (kind == MOXI_EVENT_POINTER_DOWN) {
        moxi_click_pending = NO;
    }
    return kind;
}

int moxi_window_event_queue_depth(void) {
    return moxi_event_queue_count;
}

int moxi_window_event_dropped_count(void) {
    return moxi_event_dropped_count;
}

int moxi_window_command_overflow_count(void) {
    return moxi_command_overflow_count;
}

int moxi_window_command_capacity(void) {
    return MOXI_MAX_DRAW_COMMANDS;
}

int moxi_window_event_key(void) {
    return moxi_event_key;
}

int moxi_window_event_click_count(void) {
    return moxi_event_click_count;
}

int moxi_window_event_modifiers(void) {
    return moxi_event_modifiers;
}

int moxi_window_event_codepoint(void) {
    return moxi_event_codepoint;
}

int moxi_window_event_codepoint_at(int target) {
    @autoreleasepool {
        if (target < 0 || moxi_event_text_value == nil) {
            return -1;
        }
        NSUInteger index = 0;
        int current = 0;
        while (index < [moxi_event_text_value length] && current < target) {
            index = moxi_advance_codepoint(moxi_event_text_value, index);
            current += 1;
        }
        if (current != target || index >= [moxi_event_text_value length]) {
            return -1;
        }
        unichar high = [moxi_event_text_value characterAtIndex:index];
        if (high >= 0xD800 && high <= 0xDBFF && index + 1 < [moxi_event_text_value length]) {
            unichar low = [moxi_event_text_value characterAtIndex:index + 1];
            if (low >= 0xDC00 && low <= 0xDFFF) {
                return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
            }
        }
        return (int)high;
    }
}

int moxi_window_event_selection_start(void) {
    return moxi_event_selection_start;
}

int moxi_window_event_selection_end(void) {
    return moxi_event_selection_end;
}

float moxi_window_event_x(void) {
    return moxi_event_x;
}

float moxi_window_event_y(void) {
    return moxi_event_y;
}

float moxi_window_event_scroll_x(void) {
    return moxi_event_scroll_x;
}

float moxi_window_event_scroll_y(void) {
    return moxi_event_scroll_y;
}

int moxi_window_event_target(void) {
    return moxi_event_target;
}

int moxi_window_event_action(void) {
    return moxi_event_action;
}

float moxi_window_width(void) {
    if (moxi_canvas == nil) {
        return 0.0;
    }
    return NSWidth(moxi_canvas.bounds);
}

float moxi_window_height(void) {
    if (moxi_canvas == nil) {
        return 0.0;
    }
    return NSHeight(moxi_canvas.bounds);
}

static BOOL moxi_demo_task_name_is_safe(NSString *task) {
    NSUInteger length = [task length];
    if (length == 0 || length > 64) {
        return NO;
    }
    for (NSUInteger index = 0; index < length; index++) {
        unichar value = [task characterAtIndex:index];
        BOOL lowercase = value >= 'a' && value <= 'z';
        BOOL digit = value >= '0' && value <= '9';
        if (!lowercase && !digit && value != '-' && value != '_') {
            return NO;
        }
    }
    return YES;
}

long long moxi_dev_source_mtime_ns(const char *path) {
    if (path == NULL) {
        return -1;
    }
    struct stat info;
    if (stat(path, &info) != 0) {
        return -1;
    }
    return (long long)info.st_mtimespec.tv_sec * 1000000000LL +
        (long long)info.st_mtimespec.tv_nsec;
}

int moxi_dev_build_live_script(const char *source, const char *output) {
    @autoreleasepool {
        if (source == NULL || output == NULL) {
            return 0;
        }
        NSString *sourcePath = [NSString stringWithUTF8String:source];
        NSString *outputPath = [NSString stringWithUTF8String:output];
        if (sourcePath == nil || outputPath == nil ||
            ![sourcePath hasSuffix:@".mojo"] ||
            ![[NSFileManager defaultManager] fileExistsAtPath:sourcePath]) {
            return 0;
        }

        NSTask *process = [[NSTask alloc] init];
        process.executableURL = [NSURL fileURLWithPath:@"/usr/bin/env"];
        process.arguments = @[
            @"mojo",
            @"build",
            @"--emit",
            @"shared-lib",
            @"-I",
            @"src",
            sourcePath,
            @"-Xlinker",
            @"-undefined",
            @"-Xlinker",
            @"dynamic_lookup",
            @"-o",
            outputPath,
        ];
        process.currentDirectoryURL = [NSURL fileURLWithPath:
            [[NSFileManager defaultManager] currentDirectoryPath]
            isDirectory:YES];
        process.standardOutput = [NSFileHandle fileHandleWithStandardOutput];
        process.standardError = [NSFileHandle fileHandleWithStandardError];

        NSError *error = nil;
        if (![process launchAndReturnError:&error]) {
            return 0;
        }
        [process waitUntilExit];
        if (process.terminationStatus != 0) {
            return 0;
        }
        return [[NSFileManager defaultManager] fileExistsAtPath:outputPath]
            ? 1
            : 0;
    }
}

int moxi_dev_load_live_script(const char *path) {
    @autoreleasepool {
        if (path == NULL) {
            return 0;
        }
        void *next_handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (next_handle == NULL) {
            return 0;
        }
        MoxiLiveFrameFunction next_frame =
            (MoxiLiveFrameFunction)dlsym(next_handle, "moxi_live_frame");
        if (next_frame == NULL) {
            dlclose(next_handle);
            return 0;
        }
        if (moxi_live_handle != NULL) {
            dlclose(moxi_live_handle);
        }
        moxi_live_handle = next_handle;
        moxi_live_frame = next_frame;
        return 1;
    }
}

int moxi_dev_render_live_script(
    float x,
    float y,
    float width,
    float height
) {
    if (moxi_live_frame == NULL) {
        return 0;
    }
    return moxi_live_frame(x, y, width, height);
}

void moxi_dev_clear_live_script(void) {
    if (moxi_live_handle != NULL) {
        dlclose(moxi_live_handle);
        moxi_live_handle = NULL;
        moxi_live_frame = NULL;
    }
}

#include "macos_live_editor.inc"

int moxi_demo_launch(const char *task) {
    @autoreleasepool {
        if (task == NULL) {
            return 0;
        }
        NSString *taskName = [NSString stringWithUTF8String:task];
        if (taskName == nil || !moxi_demo_task_name_is_safe(taskName)) {
            return 0;
        }
        if (moxi_demo_task != nil && [moxi_demo_task isRunning]) {
            return 0;
        }

        NSTask *process = [[NSTask alloc] init];
        process.executableURL = [NSURL fileURLWithPath:@"/bin/zsh"];
        process.arguments = @[
            @"-lc",
            [NSString stringWithFormat:@"exec pixi run %@", taskName],
        ];
        process.currentDirectoryURL = [NSURL fileURLWithPath:
            [[NSFileManager defaultManager] currentDirectoryPath]
            isDirectory:YES];
        process.standardOutput = [NSFileHandle fileHandleWithStandardOutput];
        process.standardError = [NSFileHandle fileHandleWithStandardError];

        NSError *error = nil;
        if (![process launchAndReturnError:&error]) {
            return 0;
        }
        moxi_demo_task = process;
        return 1;
    }
}

int moxi_demo_is_running(void) {
    @autoreleasepool {
        return moxi_demo_task != nil && [moxi_demo_task isRunning] ? 1 : 0;
    }
}

int moxi_demo_exit_status(void) {
    @autoreleasepool {
        if (moxi_demo_task == nil || [moxi_demo_task isRunning]) {
            return -1;
        }
        return (int)[moxi_demo_task terminationStatus];
    }
}

/* Dispose only this instance; other windows and the process event pump survive. */
int moxi_window_destroy_instance(uint64_t handle) {
    NSCAssert([NSThread isMainThread], @"Moxi AppKit requires the main thread");
    for (int i = 0; i < MoxiWindowCapacity; ++i) {
        if (handle == 0 || moxi_context_ids[i] != handle || moxi_contexts[i] == nil) continue;
        MoxiWindowState *state = moxi_contexts[i];
        __attribute__((cleanup(moxi_restore_context)))
        MoxiWindowState *previousContext = moxi_active_context == state ? nil : moxi_active_context;
        moxi_active_context = state;
        state->retired = YES;
        [moxi_delegate detachCommands];
        [state->menu cancelTracking];
        state->menu = nil;
        if (state->dialog != nil) {
            [moxi_window endSheet:state->dialog.window returnCode:NSModalResponseCancel];
            [state->dialog.window orderOut:nil];
            state->dialog = nil;
        }
        if (state->documentKeyMonitor) {
            [NSEvent removeMonitor:state->documentKeyMonitor];
            state->documentKeyMonitor = nil;
        }
        // Retirement suppresses callbacks; close housekeeping is explicit below.
        moxi_window_close();
        moxi_custom_paint_cache_discard();
        moxi_native_timing_close_output();
        state->retired = YES;
        [moxi_canvas.nativeTextEditor setDelegate:nil];
        [moxi_canvas.nativeMultilineEditor setDelegate:nil];
        [moxi_window setDelegate:nil];
        [moxi_window setContentView:nil];
        moxi_accessibility_reset_storage();
        moxi_reset_event_queue();
        moxi_reset_commands();
        moxi_reset_custom_commands();
        for (int resource = 0; resource < state->tableCapacity; ++resource) {
            moxi_registered_images[resource] = nil;
            moxi_image_resources[resource] = nil;
            moxi_label_paragraphs[resource] = nil;
        }
        moxi_canvas = nil;
        moxi_window = nil;
        moxi_delegate = nil;
        moxi_contexts[i] = nil;
        moxi_context_ids[i] = 0;
        return 1;
    }
    return 0;
}

void moxi_window_set_position(float x, float y) {
    [moxi_window setFrameTopLeftPoint:NSMakePoint(x, y)];
}

int moxi_window_add_command(const char *groupTitle, const char *label, int target) {
    if (!moxi_window_opened || target < 0 || [moxi_delegate commandForTarget:target]) return 0;
    NSString *title = @(groupTitle);
    NSMenuItem *group = nil;
    for (NSMenuItem *candidate in moxi_delegate.commandGroups) {
        if ([candidate.title isEqualToString:title]) {
            group = candidate;
            break;
        }
    }
    if (!group) {
        group = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        group.submenu = [[NSMenu alloc] initWithTitle:title];
        group.submenu.autoenablesItems = NO;
        if (!moxi_delegate.commandGroups) moxi_delegate.commandGroups = [NSMutableArray array];
        [moxi_delegate.commandGroups addObject:group];
        if (moxi_window.isKeyWindow) [NSApp.mainMenu addItem:group];
    }
    NSMenuItem *item = [group.submenu addItemWithTitle:@(label)
        action:@selector(moxiPerformCommand:) keyEquivalent:@""];
    item.target = moxi_delegate;
    item.tag = target;
    item.enabled = NO;
    return 1;
}

void moxi_window_enable_command(int target, int enabled) {
    [moxi_delegate commandForTarget:target].enabled = enabled != 0;
}

/* Portable MenuState/DialogState own policy. These are window-owned AppKit
 * surfaces only; their results return to the same application's event stream. */
void moxi_window_menu_begin(void) {
    MoxiWindowState *state = moxi_current_context();
    state->menu = [[NSMenu alloc] initWithTitle:@"Collection actions"];
    state->menu.autoenablesItems = NO;
    state->menuResult = -1;
}
void moxi_window_menu_add(const char *title, int result) {
    MoxiWindowState *state = moxi_current_context();
    NSMenuItem *item = [state->menu addItemWithTitle:[NSString stringWithUTF8String:title]
        action:@selector(moxiMenuSelected:) keyEquivalent:@""];
    item.tag = result;
    item.target = moxi_delegate;
}
int moxi_window_menu_show(float x, float y) {
    MoxiWindowState *state = moxi_current_context();
    [state->menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(x,y) inView:moxi_canvas];
    state->menu = nil;
    return (int)state->menuResult;
}
int moxi_window_dialog_show(int target, const char *title, const char *message) {
    MoxiWindowState *state = moxi_current_context();
    if (state->dialog != nil || !moxi_window_opened) return 0;
    state->dialog = [NSAlert new];
    state->dialog.messageText = [NSString stringWithUTF8String:title];
    state->dialog.informativeText = [NSString stringWithUTF8String:message];
    [state->dialog addButtonWithTitle:@"Apply"];
    [state->dialog addButtonWithTitle:@"Cancel"];
    __weak MoxiWindowState *weakOwner = state;
    [state->dialog beginSheetModalForWindow:moxi_window completionHandler:^(NSModalResponse response) {
        MoxiWindowState *owner = weakOwner;
        if (owner == nil || owner->retired) return;
        __attribute__((cleanup(moxi_restore_context)))
        MoxiWindowState *previousContext = moxi_active_context;
        moxi_active_context = owner;
        owner->dialog = nil;
        moxi_queue_semantic_action(target, response == NSAlertFirstButtonReturn ? 1 : 0);
    }];
    return 1;
}

/* Bounded owner-safe image composition (opt-in). */
#import "macos_composition.inc"
#import "macos_source_editor.inc"

int moxi_file_write_utf8_atomic(const char *path, const char *text) {
    NSError *error = nil;
    return [@(text) writeToFile:@(path) atomically:YES encoding:NSUTF8StringEncoding error:&error] ? 1 : 0;
}

// Measure with the same AppKit font as the normal text-input painter/editor.
float moxi_window_text_width(const char *text, float font_size) {
    return (float)[@(text) sizeWithAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:font_size]
    }].width;
}

// Match drawInRect:withAttributes: in the native label painter. In particular,
// do not request font leading: emoji/CJK fallback leading can shorten the
// measured rows, while drawInRect: uses the taller default line fragments.
float moxi_window_wrapped_text_height(const char *text, float font_size, float width) {
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.lineBreakMode = NSLineBreakByCharWrapping;
    NSRect measured = [@(text) boundingRectWithSize:NSMakeSize(width, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:font_size],
                     NSParagraphStyleAttributeName: paragraph}];
    return (float)ceil(measured.size.height) + 2;
}

// The shared single-line editor clips instead of scrolling long values. Use
// AppKit's scrolling field editor when a focused input requests it. Reconfigure only when entering/leaving these fields, preserving the
// selection and restoring other inputs' normal editor behavior.
void moxi_window_set_editor_scrollable(int enabled) {
    NSTextField *field = moxi_canvas.nativeTextEditor;
    if (field == nil || field.hidden) return;
    NSTextFieldCell *cell = (NSTextFieldCell *)field.cell;
    NSText *editor = field.currentEditor;
    if (cell.scrollable != (enabled != 0)) {
        NSRange selection = editor.selectedRange;
        cell.scrollable = enabled != 0;
        if (editor != nil && editor == moxi_window.firstResponder) {
            // The cell configures horizontal layout when editing begins.
            [field abortEditing];
            [moxi_window makeFirstResponder:field];
            editor = field.currentEditor;
            [editor setSelectedRange:selection];
        }
    }
    if (enabled && editor == moxi_window.firstResponder && [editor isKindOfClass:NSTextView.class]) {
        [(NSTextView *)editor scrollRangeToVisible:editor.selectedRange];
    }
}

#include "macos_host_controls.inc"

// Register a window-scoped command that remains available in native field editors.
static void moxi_register_document_key(int key, int modifiers, BOOL requireUnmarked) {
    MoxiWindowState *state = moxi_current_context();
    if (!state->documentKeyBindings) state->documentKeyBindings = [NSMutableDictionary new];
    state->documentKeyBindings[@(((uint64_t)(uint32_t)modifiers << 32) | (uint32_t)key)] = @(requireUnmarked);
    if (state->documentKeyMonitor) return;
    __weak MoxiWindowState *weakOwner = state;
    state->documentKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
        handler:^NSEvent *(NSEvent *event) {
            MoxiWindowState *owner = weakOwner;
            if (!owner || owner->retired) return event;
            __attribute__((cleanup(moxi_restore_context))) MoxiWindowState *previousContext = moxi_active_context;
            moxi_active_context = owner;
            NSString *text = event.charactersIgnoringModifiers.lowercaseString;
            if (event.window != moxi_window || text.length != 1) return event;
            int code = [text characterAtIndex:0];
            int flags = moxi_event_modifiers_for_flags(event.modifierFlags);
            uint64_t bindingFlags = (uint64_t)(uint32_t)flags << 32;
            NSNumber *unmarkedOnly = owner->documentKeyBindings[@(bindingFlags | (uint32_t)code)];
            if (!unmarkedOnly) {
                // Match the canvas' portable values without changing explicit
                // bindings to raw AppKit function characters. Never use keyCode.
                code = moxi_portable_key_for_character((unichar)code);
                unmarkedOnly = owner->documentKeyBindings[@(bindingFlags | (uint32_t)code)];
                if (!unmarkedOnly) return event;
            }
            // Multiline editors can publish the marked value before committing it.
            // Consume the shortcut without dispatching a document command or menu action.
            if (unmarkedOnly.boolValue && moxi_window.firstResponder == moxi_canvas.nativeMultilineEditor &&
                !moxi_canvas.nativeMultilineScroll.hidden && moxi_canvas.nativeMultilineEditor.hasMarkedText)
                return nil;
            moxi_enqueue_event(MOXI_EVENT_KEY_DOWN,code,flags,0,nil,0,0,0,0,0,0);
            return nil;
        }];
}

void moxi_window_bind_key(int key, int modifiers) {
    moxi_register_document_key(key, modifiers, NO);
}

void moxi_window_bind_unmarked_key(int key, int modifiers) {
    moxi_register_document_key(key, modifiers, YES);
}

void moxi_window_focus_canvas(void) {
    [moxi_canvas hideNativeTextEditor];
    moxi_active_text_input_index = -1;
    [moxi_window makeFirstResponder:moxi_canvas];
}

NSView *moxi_macos_current_content_view(void) {
    return moxi_window.contentView;
}
