#include "../../native/tests/moxi_replay_metrics.h"
#include <stdlib.h>
static double next;
static int edit;

int native_filter_step(void) {
    double now = moxi_metric_uptime();
    if (!next) next = now + 1;
    if (now < next) return 0;
    if (edit == 10) return -1;
    return edit + 1;
}

static void send_digit_edit(const char *before, int post) {
    moxi_metric_edit(edit, before, edit % 2 ? "3" : "4", edit % 2 ? 20 : 21, post);
    next = moxi_metric_uptime() + 0.5;
    ++edit;
}

void native_filter_post(void) {
    send_digit_edit(edit % 2 ? "4.50" : "3.50", 1);
}
