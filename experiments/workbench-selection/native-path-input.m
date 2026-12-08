// Experiment-only access to the host queue and per-window raster counters.
#define MOXI_PATH_INPUT_PROBE
static int path_replay_active;
#include "path-window.m"
#include "native-filter-input.m"

static int path_phase, scene_builds;
static uint64_t prior_rasters, prior_draws;
static int prior_scenes;

static uint64_t draw_start, last_draw_end, draw_ns, ready, receipt;
static int kinds_first, kinds_last, event_count, queue_depth, callback_count;

static int callbacks_at_ready, callbacks_at_submit;
static uint64_t draw_ns_at_ready;

int path_split_publication(void) {
    return getenv("MOXI_PATH_SPLIT_PUBLICATION") != NULL;
}

static void path_draw_begin(void) {
    draw_start = moxi_native_timing_now_ns();
}

static void path_draw_end(void) {
    last_draw_end = moxi_native_timing_now_ns();
    draw_ns += last_draw_end - draw_start;
    ++callback_count;
    // Wait for startup focus, resize and expose redraws to settle before edit 1.
    if (path_phase == 0 && next != 0) next = NSProcessInfo.processInfo.systemUptime + 2;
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

int path_step(void) {
    // Pointer motion and focus-driven cancellation are outside the scripted input.
    path_replay_active = 1;
    if (!next) {
        next = NSProcessInfo.processInfo.systemUptime + 2;
    }
    return NSProcessInfo.processInfo.systemUptime >= next ? path_phase + 1 : 0;
}

int path_force_rebuild(void) {
    return getenv("MOXI_PATH_FORCE_REBUILD") != NULL;
}

void path_record_scenes(int count) {
    scene_builds += count;
}

static void check_field(int identifier, NSString *value) {
    int index = moxi_accessibility_index_for_id(identifier);
    // The host supplies editable AX values through its attribute getter.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    id actual = index < 0 ? nil : [moxi_accessibility_elements[index]
        accessibilityAttributeValue:NSAccessibilityValueAttribute];
#pragma clang diagnostic pop
    if ([actual isEqual:value]) return;
    fprintf(stderr, "Wrong AX value for field %d at step %d\n", identifier, path_phase);
    exit(3);
}

void path_submitted(int path, int threshold, int focus) {
    if (!path_phase) return;
    callbacks_at_submit = callback_count;
    NSString *filename = (path_phase <= 10 && path_phase % 2) || path_phase == 12
        ? @"4.csv" : @"3.csv";
    NSString *limit = path_phase == 14 ? @"0.0"
        : (path_phase == 11 || path_phase == 13 ? @"4.50" : @"3.50");
    check_field(path, filename);
    check_field(threshold, limit);
    MoxiAccessibilityElement *focused = [moxi_canvas accessibilityFocusedUIElement];
    if (!focused || focused.moxiIdentifier != focus || ![focused isAccessibilityFocused]) {
        fprintf(stderr, "Wrong AX focus at step %d, expected %d\n", path_phase, focus);
        exit(3);
    }
    if (focus == path || focus == threshold) {
        NSTextView *editor = (NSTextView *)moxi_canvas.window.firstResponder;
        if (![editor isKindOfClass:NSTextView.class] || !editor.isFieldEditor ||
            ![editor.string isEqual:focus == path ? filename : limit]) {
            fprintf(stderr, "Wrong native field editor at step %d\n", path_phase);
            exit(3);
        }
    }
}

static void capture_view(const char *directory, NSString *name, int completed,
                         double x, double y, double width, double height) {
    NSView *view = moxi_canvas.window.contentView;
    NSRect rect = NSMakeRect(x, view.isFlipped ? y : NSHeight(view.bounds) - y - height,
                             width, height);
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:rect];
    [view cacheDisplayInRect:rect toBitmapImageRep:bitmap];
    NSString *file = [NSString stringWithFormat:@"%s/%@-%d.png", directory, name, completed];
    NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (!data || ![data writeToFile:file atomically:YES]) {
        fprintf(stderr, "Could not capture %s at step %d\n", name.UTF8String, completed);
        exit(3);
    }
}

void path_observe(int completed, double x, double y, double width, double height) {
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
    const char *directory = getenv("MOXI_PATH_CAPTURE");
    if (directory && (completed <= 2 || completed >= 11)) {
        capture_view(directory, @"plot", completed, x, y, width, height);
    }
}

static void begin_replay_step(int step) {
    prior_scenes = scene_builds;
    prior_rasters = moxi_custom_paint_cache_build_count;
    prior_draws = moxi_custom_paint_cache_hit_count;
    path_phase = step;
    ready = receipt = last_draw_end = draw_ns = 0;
    callback_count = event_count = queue_depth = 0;
    callbacks_at_ready = callbacks_at_submit = -1;
    draw_ns_at_ready = 0;
    next = NSProcessInfo.processInfo.systemUptime + 0.5;
}

void path_post(int step, int path, int threshold, int import_button) {
    begin_replay_step(step);
    if (step <= 10) {
        // Send the key to this window's field editor even if another app is active.
        send_digit_edit(moxi_canvas.window, edit % 2 ? @"4.csv" : @"3.csv", NO);
    } else if (step == 14) {
        moxi_queue_semantic_action(import_button, MOXI_ACTION_PRESS);
    } else {
        if (step == 13) moxi_queue_text_event_for_target(path, MOXI_EVENT_TEXT_INPUT, @"3.csv", 0, 5);
        moxi_queue_text_event_for_target(threshold, MOXI_EVENT_TEXT_INPUT,
                                         step == 12 ? @"3.50" : @"4.50", 0, 4);
        if (step == 12) moxi_queue_text_event_for_target(path, MOXI_EVENT_TEXT_INPUT, @"4.csv", 0, 5);
    }
}
