// Timed path changes and resulting application state, shared by both measurement modes.
#include "native-filter-input.c"

static int path_phase;

void moxi_scenario_draw_complete(void) {
    if (!path_phase && next) next = moxi_metric_uptime() + 2;
}

int path_split_publication(void) {
    return getenv("MOXI_PATH_SPLIT_PUBLICATION") != NULL;
}

int path_step(void) {
    // Pointer motion and focus-driven cancellation are outside the scripted input.
    moxi_metric_filter_motion();
    if (!next) {
        next = moxi_metric_uptime() + 2;
    }
    return moxi_metric_uptime() >= next ? path_phase + 1 : 0;
}

int path_force_rebuild(void) {
    return getenv("MOXI_PATH_FORCE_REBUILD") != NULL;
}

void path_record_scenes(int count) { moxi_metric_scene_count(count); }
void path_submitted(int path, int threshold, int focus) {
    if (!path_phase) return;
    const char *file = (path_phase <= 10 && path_phase % 2) || path_phase == 12 ? "4.csv" : "3.csv";
    const char *limit = path_phase == 14 ? "0.0" : (path_phase == 11 || path_phase == 13 ? "4.50" : "3.50");
    moxi_metric_check_field(path, file);
    moxi_metric_check_field(threshold, limit);
    moxi_metric_submitted(focus);
    if (focus == path || focus == threshold) moxi_metric_check_editor(focus == path ? file : limit);
}
void path_observe(int step, double x, double y, double width, double height) {
    moxi_metric_observe(step);
    const char *dir = getenv("MOXI_PATH_CAPTURE");
    if (dir && (step <= 2 || step >= 11)) moxi_metric_capture(dir, "plot", step, x, y, width, height);
}
static void begin_replay_step(int step) {
    path_phase = step;
    moxi_metric_begin(step);
    next = moxi_metric_uptime() + 0.5;
}

void path_post(int step, int path, int threshold, int import_button) {
    begin_replay_step(step);
    if (step <= 10) {
        // Send the key to this window's field editor even if another app is active.
        send_digit_edit(edit % 2 ? "4.csv" : "3.csv", 0);
    } else if (step == 14) {
        moxi_metric_enqueue_press(import_button);
    } else {
        if (step == 13) moxi_metric_enqueue_text(path, "3.csv");
        moxi_metric_enqueue_text(threshold, step == 12 ? "3.50" : "4.50");
        if (step == 12) moxi_metric_enqueue_text(path, "4.csv");
    }
}
