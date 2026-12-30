#ifndef MOXI_IOS_HOST_H
#define MOXI_IOS_HOST_H

#include "moxi_host.h"
#include "moxi_ink_input.h"

#ifdef __cplusplus
extern "C" {
#endif

void *moxi_ios_host_create(
    float width,
    float height,
    MoxiHostCallbacks callbacks,
    void *context
);

void moxi_ios_host_destroy(void *handle);
void moxi_ios_host_set_active(void *handle, int active);
void moxi_ios_host_set_animating(void *handle, int animating);
/* Opt-in: replaces legacy Pencil events only. Install before touch begins.
 * Replacing/disabling the callback cancels active rich contacts first.
 * Use the main thread; do not replace/destroy the host inside the callback. */
void moxi_ios_host_set_ink_callback(void *handle, MoxiInkSampleFn callback, void *context);
/* Request the screen's maximum cadence only during an active Pencil contact.
 * This is a request, not measured presentation latency. Default remains 60. */
void moxi_ios_host_set_ink_high_frame_rate(void *handle, int enabled);
/* Native app bridge, called in the current moxi_app_* context. The app must
 * enable canvas capture for raw input via moxi_host_set_canvas_captures_pan. */
void moxi_host_set_ink_input(MoxiInkSampleFn callback, void *context);
void moxi_ios_host_request_frame(void *handle);
void moxi_ios_host_resize(void *handle, float width, float height);
void moxi_ios_host_text(void *handle, const char *text, int start, int end);
void moxi_ios_host_composition(void *handle, const char *text, int start, int end);
void moxi_ios_host_begin_accessibility(void *handle);
void moxi_ios_host_set_accessibility_node(
    void *handle,
    int index,
    int id,
    int parent_id,
    int role,
    const char *label,
    const char *value,
    const char *hint,
    float x,
    float y,
    float width,
    float height,
    int enabled,
    int focused,
    int selected,
    int checked,
    int expanded,
    int has_value_range,
    float value_min,
    float value_max,
    float value_now,
    int actions
);
void moxi_ios_host_end_accessibility(void *handle);
int moxi_ios_bundle_resource_path(const char *filename, char *out, int capacity);

#ifdef __cplusplus
}
#endif

#endif
