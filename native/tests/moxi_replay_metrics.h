// C interface used by portable timed input scenarios.
#pragma once
double moxi_metric_uptime(void);
void moxi_metric_edit(int index, const char *before, const char *digit, int key, int post);
void moxi_metric_capture(const char *dir, const char *name, int step, double x, double y, double w, double h);
void moxi_metric_capture_window(const char *dir, const char *file);
int moxi_metric_idle(void);
int moxi_metric_visible(void);
void moxi_metric_begin(int step);
void moxi_metric_observe(int step);
void moxi_metric_submitted(int focus);
void moxi_metric_scene_count(int count);
void moxi_metric_check_field(int id, const char *value);
void moxi_metric_check_editor(const char *value);
void moxi_metric_pointer(int down, double x, double y);
void moxi_metric_press(int id);
void moxi_metric_enqueue_press(int id);
void moxi_metric_enqueue_text(int id, const char *value);
void moxi_metric_enqueue_enter(void);
void moxi_metric_filter_motion(void);
