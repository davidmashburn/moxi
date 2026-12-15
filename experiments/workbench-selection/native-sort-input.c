#include "native-path-input.c"
#include <stdio.h>
int sort_step(void) {
    // Begin once the first frame is on a visible key window and startup input
    // is drained. Observe each subsequent frame immediately after presentation.
    if (path_phase) return path_phase + 1;
    static double deadline;
    double now = moxi_metric_uptime();
    if (!deadline) {
        deadline = now + 10;
    }
    if (moxi_metric_idle()) return 1;
    if (now > deadline) {
        fprintf(stderr, "Timed out waiting for a visible key window and an idle event queue\n");
        exit(3);
    }
    return 0;
}

void sort_post(int step, int sort, int threshold, double x, double y) {
    begin_replay_step(step);
    if (!moxi_metric_visible()) {
        fprintf(stderr, "Sort replay needs a key, visible window at step %d\n", step);
        exit(3);
    }
    if (step <= 10 || step == 13) moxi_metric_pointer(1, x, y);
    if (step <= 10 || step == 14) moxi_metric_pointer(0, x, y);
    if (step == 11 || step == 12) {
        if (step == 11) moxi_metric_press(sort);
        moxi_metric_enqueue_text(threshold, step == 11 ? "4.50" : "3.50");
        if (step == 12) moxi_metric_press(sort);
    }
    if (step == 15) moxi_metric_enqueue_enter();
    if (step == 16) moxi_metric_press(sort);
}

void sort_submitted(int id) { if (path_phase) moxi_metric_submitted(id); }

void sort_capture_table(int step, double x, double y, double width, double height) {
    const char *directory = getenv("MOXI_PATH_CAPTURE");
    if (directory && (step == 1 || step == 2 || step == 11 || step == 12)) {
        moxi_metric_capture(directory, "table", step, x, y, width, height < 110 ? height : 110);
    }
}
