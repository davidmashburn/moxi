// Experiment-only access to the host queue and per-window raster counters.
#define MOXI_PATH_INPUT_PROBE
static int path_replay_active;
#include "path-window.m"
#define MOXI_METRIC_SELECTED_WINDOW
static NSWindow *moxi_metric_window(void) { return moxi_canvas.window; }
#import "macos_input_metrics.m"

static int path_phase, scene_builds;
static uint64_t prior_rasters, prior_draws;
static int prior_scenes;

static uint64_t draw_start, last_draw_end, draw_ns, ready, receipt;
static int kinds_first, kinds_last, event_count, queue_depth, callback_count;

static int callbacks_at_ready, callbacks_at_submit;
static uint64_t draw_ns_at_ready;

static void path_draw_begin(void) {
    draw_start = moxi_native_timing_now_ns();
}

static void path_draw_end(void) {
    last_draw_end = moxi_native_timing_now_ns();
    draw_ns += last_draw_end - draw_start;
    ++callback_count;
    // Wait for startup focus, resize and expose redraws to settle before edit 1.
    extern void moxi_scenario_draw_complete(void);
    moxi_scenario_draw_complete();
}

static void path_frame_ready(void) {
    callbacks_at_ready = callback_count;
    draw_ns_at_ready = draw_ns;
    ready = moxi_native_timing.frameReadyNs;
    receipt = moxi_native_timing.receiptNs;
    kinds_first = moxi_native_timing.firstEventKind;
    kinds_last = moxi_native_timing.lastEventKind;
    event_count = moxi_native_timing.eventCount;
    queue_depth = moxi_native_timing.queueDepthAtPoll;
}

void moxi_metric_scene_count(int count) {
    scene_builds += count;
}

void moxi_metric_check_field(int identifier, const char *value) {
    int index = moxi_accessibility_index_for_id(identifier);
    // The host supplies editable AX values through its attribute getter.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    id actual = index < 0 ? nil : [moxi_accessibility_elements[index]
        accessibilityAttributeValue:NSAccessibilityValueAttribute];
#pragma clang diagnostic pop
    if ([actual isEqual:@(value)]) return;
    fprintf(stderr, "Wrong AX value for field %d at step %d\n", identifier, path_phase);
    exit(3);
}

void moxi_metric_submitted(int focus) {
    callbacks_at_submit = callback_count;
    MoxiAccessibilityElement *focused = [moxi_canvas accessibilityFocusedUIElement];
    if (!focused || focused.moxiIdentifier != focus || ![focused isAccessibilityFocused]) {
        fprintf(stderr, "Wrong AX focus at step %d, expected %d\n", path_phase, focus);
        exit(3);
    }
}

void moxi_metric_check_editor(const char *value) {
    NSTextView *editor = (NSTextView *)moxi_canvas.window.firstResponder;
    if (![editor isKindOfClass:NSTextView.class] || !editor.isFieldEditor || ![editor.string isEqual:@(value)])
        exit(3);
}
void moxi_metric_capture(const char *directory, const char *name, int completed,
                         double x, double y, double width, double height) {
    NSView *view = moxi_canvas.window.contentView;
    NSRect rect = NSMakeRect(x, view.isFlipped ? y : NSHeight(view.bounds) - y - height,
                             width, height);
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:rect];
    [view cacheDisplayInRect:rect toBitmapImageRep:bitmap];
    NSString *file = [NSString stringWithFormat:@"%@/%@-%d.png", @(directory), @(name), completed];
    NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (!data || ![data writeToFile:file atomically:YES]) {
        fprintf(stderr, "Could not capture %s at step %d\n", name, completed);
        exit(3);
    }
}

void moxi_metric_observe(int completed) {
    if (completed) {
        fprintf(stderr, "PATH_FRAME step=%d scenes=%d rasters=%llu composites=%llu"
            " callbacks=%d draw_ns=%llu last_draw_ns=%llu ready_ns=%llu receipt_ns=%llu"
            " at_ready=%d draw_ns_at_ready=%llu before_wait=%d"
            " first=%d last=%d events=%d queue=%d\n",
            completed, scene_builds - prior_scenes,
            (unsigned long long)(moxi_custom_paint_cache_build_count - prior_rasters),
            (unsigned long long)(moxi_custom_paint_cache_hit_count - prior_draws),
            callback_count, (unsigned long long)draw_ns, (unsigned long long)last_draw_end,
            (unsigned long long)ready, (unsigned long long)receipt,
            callbacks_at_ready, (unsigned long long)draw_ns_at_ready, callbacks_at_submit,
            kinds_first, kinds_last, event_count, queue_depth);
    }
}
void moxi_metric_begin(int step) {
    prior_scenes = scene_builds;
    prior_rasters = moxi_custom_paint_cache_build_count;
    prior_draws = moxi_custom_paint_cache_hit_count;
    path_phase = step;
    ready = receipt = last_draw_end = draw_ns = 0;
    callback_count = event_count = queue_depth = 0;
    callbacks_at_ready = callbacks_at_submit = -1;
    draw_ns_at_ready = 0;
}

int moxi_metric_visible(void) {
    return moxi_canvas.window.keyWindow && (moxi_canvas.window.occlusionState & NSWindowOcclusionStateVisible);
}
int moxi_metric_idle(void) {
    return callback_count && moxi_metric_visible() && !moxi_event_queue_count;
}
void moxi_metric_pointer(int down, double x, double y) {
    NSPoint point = [moxi_canvas convertPoint:NSMakePoint(x, y) toView:nil];
    NSEvent *e = [NSEvent mouseEventWithType:down ? NSEventTypeLeftMouseDown : NSEventTypeLeftMouseUp
        location:point modifierFlags:0 timestamp:moxi_metric_uptime() windowNumber:moxi_canvas.window.windowNumber
        context:nil eventNumber:0 clickCount:1 pressure:1];
    [NSApp sendEvent:e];
}
void moxi_metric_press(int id) {
    int index = moxi_accessibility_index_for_id(id);
    if (index < 0 || ![moxi_accessibility_elements[index] accessibilityPerformPress]) exit(3);
}
void moxi_metric_enqueue_press(int id) { moxi_queue_semantic_action(id, MOXI_ACTION_PRESS); }
void moxi_metric_enqueue_text(int id, const char *text) {
    NSString *value = @(text);
    moxi_queue_text_event_for_target(id, MOXI_EVENT_TEXT_INPUT, value, 0, (int)value.length);
}
void moxi_metric_enqueue_enter(void) { moxi_queue_key_event(MOXI_KEY_ENTER); }
void moxi_metric_filter_motion(void) { path_replay_active = 1; }
