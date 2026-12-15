// Capture settled threshold states in separate, untimed verification runs.
#define native_filter_step threshold_step
#include "native-filter-input.c"
#undef native_filter_step

int native_filter_step(void) {
    int step = threshold_step();
    const char *directory = getenv("MOXI_DRAW_CAPTURE");
    if (directory && (step == 2 || step == 3))
        moxi_metric_capture_window(directory, step == 2 ? "narrow.png" : "wide.png");
    return step;
}
