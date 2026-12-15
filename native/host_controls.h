#ifndef MOXI_HOST_CONTROLS_H
#define MOXI_HOST_CONTROLS_H
#ifdef __cplusplus
extern "C" {
#endif

/* A group owns its mounted controls. IDs belong to the application. Callbacks
   run synchronously on the window thread and stop when the group is released.
 */
typedef void (*MoxiControlAction)(void *, int, double);
void *moxi_controls_create(MoxiControlAction action, void *context);
void moxi_controls_destroy(void *group);
void moxi_controls_button(void *group, int id, const char *title, float x,
                          float y, float width, const char *shortcut);
void moxi_controls_slider(void *group, int id, const char *label, float x,
                          float y, float width, float height);
void moxi_controls_document(void *group, int id, const char *label, float x,
                            float y, float width, float height, int scroll);
void moxi_controls_title(void *group, int id, const char *title);
void moxi_controls_enable(void *group, int id, int enabled);
void moxi_controls_range(void *group, int id, double maximum, double current,
                         int continuous);
void moxi_controls_show_text(void *group, int id, const char *value);
void moxi_controls_select(void *group, int id, int start, int end, int focus);
void moxi_controls_selection(void *group, int id, int *start, int *end);
void moxi_controls_scroll_line(void *group, int id, int line);
int moxi_controls_dark_appearance(void *group);
float moxi_controls_pixel_scale(void *group);
#ifdef __cplusplus
}
#endif
#endif
