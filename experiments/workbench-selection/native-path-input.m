// Experiment-only access to the host queue and per-window raster counters.
#include "path-window.m"
#include "native-filter-input.m"

static int path_phase, scene_builds;
static uint64_t prior_rasters, prior_draws;
static int prior_scenes;
static BOOL force_rebuild;

static uint64_t draw_start, last_draw_end, draw_ns, ready, receipt;
static int kinds_first, kinds_last, event_count, queue_depth, callback_count;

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
    ready = moxi_native_timing.frameReadyNs;
    receipt = moxi_native_timing.receiptNs;
    kinds_first = moxi_native_timing.firstEventKind;
    kinds_last = moxi_native_timing.lastEventKind;
    event_count = moxi_native_timing.eventCount;
    queue_depth = moxi_native_timing.queueDepthAtPoll;
}

int path_step(void) {
    if (!next) {
        next = NSProcessInfo.processInfo.systemUptime + 2;
        force_rebuild = getenv("MOXI_PATH_FORCE_REBUILD") != NULL;
    }
    return NSProcessInfo.processInfo.systemUptime >= next ? path_phase + 1 : 0;
}

int path_scene_decision(int reuse) {
    if (!reuse || force_rebuild) {
        ++scene_builds;
        return 0;
    }
    return 1;
}

void path_observe(int completed, double x, double y, double width, double height) {
    if (completed) {
        fprintf(stderr, "PATH_FRAME step=%d scenes=%d rasters=%llu composites=%llu"
            " callbacks=%d draw_ns=%llu last_draw_ns=%llu ready_ns=%llu receipt_ns=%llu"
            " first=%d last=%d events=%d queue=%d\n",
            completed, scene_builds - prior_scenes,
            (unsigned long long)(moxi_custom_paint_cache_build_count - prior_rasters),
            (unsigned long long)(moxi_custom_paint_cache_hit_count - prior_draws),
            callback_count, (unsigned long long)draw_ns, (unsigned long long)last_draw_end,
            (unsigned long long)ready, (unsigned long long)receipt,
            kinds_first, kinds_last, event_count, queue_depth);
    }
    const char *directory = getenv("MOXI_PATH_CAPTURE");
    if (directory && (completed <= 2 || completed >= 11)) {
        NSView *view = NSApp.keyWindow.contentView;
        NSRect rect = NSMakeRect(x, view.isFlipped ? y : NSHeight(view.bounds) - y - height,
                                 width, height);
        NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:rect];
        [view cacheDisplayInRect:rect toBitmapImageRep:bitmap];
        NSString *file = [NSString stringWithFormat:@"%s/plot-%d.png", directory, completed];
        NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (!data || ![data writeToFile:file atomically:YES]) exit(3);
    }
    prior_scenes = scene_builds;
    prior_rasters = moxi_custom_paint_cache_build_count;
    prior_draws = moxi_custom_paint_cache_hit_count;
}

void path_post(int step, int path, int threshold, int import_button) {
    path_phase = step;
    ready = receipt = last_draw_end = draw_ns = 0;
    callback_count = event_count = queue_depth = 0;
    next = NSProcessInfo.processInfo.systemUptime + 0.5;
    if (step <= 10) {
        post_digit_edit(edit % 2 ? @"4.csv" : @"3.csv");
    } else if (step == 14) {
        moxi_queue_semantic_action(import_button, MOXI_ACTION_PRESS);
    } else {
        if (step == 13) moxi_queue_text_event_for_target(path, MOXI_EVENT_TEXT_INPUT, @"3.csv", 0, 5);
        moxi_queue_text_event_for_target(threshold, MOXI_EVENT_TEXT_INPUT,
                                         step == 12 ? @"3.50" : @"4.50", 0, 4);
        if (step == 12) moxi_queue_text_event_for_target(path, MOXI_EVENT_TEXT_INPUT, @"4.csv", 0, 5);
    }
}
