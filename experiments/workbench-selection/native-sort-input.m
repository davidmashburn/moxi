// Use the path replay's scene, raster, draw and pixel probes in the same host.
#include "native-path-input.m"

static void send_mouse(NSEventType type, NSPoint point) {
    NSWindow *window = moxi_canvas.window;
    NSEvent *event = [NSEvent mouseEventWithType:type location:point modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
        context:nil eventNumber:0 clickCount:1 pressure:1];
    [NSApp sendEvent:event];
}

static void press_accessible_sort(int sort) {
    int index = moxi_accessibility_index_for_id(sort);
    if (index < 0 || ![moxi_accessibility_elements[index] accessibilityPerformPress]) {
        fprintf(stderr, "Sort button rejected AX press at step %d\n", path_phase);
        exit(3);
    }
}

int sort_step(void) {
    // Begin once the first frame is on a visible key window and startup input
    // is drained. Observe each subsequent frame immediately after presentation.
    if (path_phase) return path_phase + 1;
    static double deadline;
    double now = NSProcessInfo.processInfo.systemUptime;
    if (!deadline) {
        deadline = now + 10;
        force_rebuild = getenv("MOXI_PATH_FORCE_REBUILD") != NULL;
    }
    if (callback_count && moxi_canvas.window.keyWindow &&
        (moxi_canvas.window.occlusionState & NSWindowOcclusionStateVisible) &&
        !moxi_event_queue_count) return 1;
    if (now > deadline) {
        fprintf(stderr, "Timed out waiting for a visible key window and an idle event queue\n");
        exit(3);
    }
    return 0;
}

void sort_post(int step, int sort, int threshold, double x, double y) {
    begin_replay_step(step);
    if (!moxi_canvas.window.keyWindow ||
        !(moxi_canvas.window.occlusionState & NSWindowOcclusionStateVisible)) {
        fprintf(stderr, "Sort replay needs a key, visible window at step %d (key=%d visible=%d)\n",
            step, moxi_canvas.window.keyWindow,
            !!(moxi_canvas.window.occlusionState & NSWindowOcclusionStateVisible));
        exit(3);
    }
    NSPoint point = [moxi_canvas convertPoint:NSMakePoint(x, y) toView:nil];
    if (step <= 10 || step == 13) send_mouse(NSEventTypeLeftMouseDown, point);
    if (step <= 10 || step == 14) send_mouse(NSEventTypeLeftMouseUp, point);
    if (step == 11 || step == 12) {
        if (step == 11) press_accessible_sort(sort);
        moxi_queue_text_event_for_target(threshold, MOXI_EVENT_TEXT_INPUT,
            step == 11 ? @"4.50" : @"3.50", 0, 4);
        if (step == 12) press_accessible_sort(sort);
    }
    if (step == 15) moxi_queue_key_event(MOXI_KEY_ENTER);
    if (step == 16) press_accessible_sort(sort);
}

void sort_submitted(int sort) {
    if (!path_phase) return;
    callbacks_at_submit = callback_count;
    MoxiAccessibilityElement *focused = [moxi_canvas accessibilityFocusedUIElement];
    if (!focused || focused.moxiIdentifier != sort || ![focused isAccessibilityFocused]) {
        fprintf(stderr, "Sort button lost AX focus at step %d\n", path_phase);
        exit(3);
    }
}

void sort_capture_table(int step, double x, double y, double width, double height) {
    const char *directory = getenv("MOXI_PATH_CAPTURE");
    if (directory && (step == 1 || step == 2 || step == 11 || step == 12)) {
        capture_view(directory, @"table", step, x, y, width, MIN(110, height));
    }
}
