#ifndef MOXI_APP_H
#define MOXI_APP_H

#include <stdint.h>
#include "moxi_host.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Immediate app/host contract, independent of any platform toolkit.
 * Coordinates are logical points in the full frame. Insets identify its safe
 * top and bottom edges; all commands use the same coordinate space as input.
 * Commands, app entry points and state access run on one host UI thread. */
#define MOXI_APP_STATE_BYTES 16384
#define MOXI_APP_STATE_ALIGNMENT 16
#define MOXI_APP_ACTION 20
/* Semantic accessibility or overlay actions (SELECT, EXPAND, ...). id is the
 * stable control target; x carries the MOXI_HOST_ACTION_* bit mask. */
#define MOXI_APP_SEMANTIC_ACTION 22
#define MOXI_APP_SHORTCUT 23
#define MOXI_APP_MEMORY_PRESSURE 24

#define MOXI_APP_FONT_SYSTEM 0
#define MOXI_APP_FONT_SERIF 1
#define MOXI_APP_FONT_MONOSPACE 2
#define MOXI_APP_WEIGHT_REGULAR 0
#define MOXI_APP_WEIGHT_BOLD 1
#define MOXI_APP_ALIGN_LEFT 0
#define MOXI_APP_ALIGN_CENTER 1
#define MOXI_APP_ALIGN_RIGHT 2
#define MOXI_APP_CONTROL_BUTTON 1
#define MOXI_APP_CONTROL_SLIDER 2
#define MOXI_APP_CONTROL_SWITCH 3
#define MOXI_APP_STYLE_PRIMARY 1
#define MOXI_APP_STYLE_SECONDARY 2
#define MOXI_APP_STYLE_SWATCH 3
#define MOXI_APP_STYLE_TOOL 4
// An opaque sRGB well. ACTION.x carries the exact 24-bit RGB integer.
#define MOXI_APP_STYLE_COLOR_WELL 5

/* Link exactly one Mojo app object into a host. Select the window's state block before
 * every app call. Reset constructs the app, destroying its
 * previous value on repeated resets. Destroy releases managed app fields before
 * the host frees storage; it is safe to repeat and permits a later reset.
 * Frame/input ignore an uninitialized or destroyed state. Frame emits a
 * complete immediate scene. dt is elapsed seconds and is clamped by the app.
 * Input uses MOXI_HOST pointer/touch kinds. For MOXI_APP_ACTION, id is the
 * emitted control ID and x is its new value (ignored by buttons). */
void moxi_app_reset(void);
void moxi_app_destroy(void);
/* Return nonzero to request another animation frame. Input and layout always invalidate. */
int32_t moxi_app_frame(float width, float height, float top_inset,
                    float bottom_inset, float dt);
void moxi_app_input(int32_t kind, int32_t id, float x, float y);
/* An editor sends its entire NUL-terminated UTF-8 value, copied by the app
 * before returning. id is the stable ID used by moxi_host_text_field. */
void moxi_app_text_input(int32_t id, const char *value);

/* Host implementations. State is opaque, suitably aligned storage, zeroed once
 * before its first reset. Its lifetime header and app value must fit within
 * MOXI_APP_STATE_BYTES; hosts never inspect or zero a live value's layout.
 * Strings are NUL-terminated UTF-8 and valid
 * only for the duration of the call, so a retained presenter must copy them.
 * Colors are unpremultiplied 0xRRGGBBAA. begin/end bracket one complete scene.
 * Nonzero text/control IDs are stable accessibility identifiers; hosts expose
 * them as "moxi-<decimal ID>". Text is accessible static text. Controls use the
 * supplied label for their visible and accessibility labels. An optional UTF-8
 * glyph decorates the visible label only; radius is the button corner radius.
 * For sliders fill is the minimum track and foreground the maximum track.
 * For switches value is 0 or 1, fill is the on tint and foreground is the label.
 * Any control not emitted in the current frame is removed. */
void *moxi_host_app_state(void);

/* Replaceable app preferences. Read returns length, zero if absent, -1 on
 * access failure or short buffer. A full-capacity read may distinguish a
 * malformed stored value with MOXI_PREFERENCE_DAMAGED.
 * Write returns nonzero on acceptance. A zero size clears a key.
 * Hosts copy bytes during the call and may flush to disk asynchronously. */
#define MOXI_PREFERENCE_DAMAGED (-2)
#define MOXI_PREFERENCE_KEYS 32
#define MOXI_PREFERENCE_BYTES 256
#define MOXI_PRESET_BASE 64
#define MOXI_PRESET_KEYS 4
#define MOXI_PRESET_BYTES (64*1024)
static inline int32_t moxi_preference_capacity(int32_t key) {
    if (key >= 0 && key < MOXI_PREFERENCE_KEYS) return MOXI_PREFERENCE_BYTES;
    if (key >= MOXI_PRESET_BASE && key < MOXI_PRESET_BASE + MOXI_PRESET_KEYS) return MOXI_PRESET_BYTES;
    return 0;
}
int32_t moxi_host_preference_read(int32_t key, uint8_t *data, int32_t limit);
int32_t moxi_host_preference_write(int32_t key, const uint8_t *data, int32_t size);
int32_t moxi_host_needs_shortcuts(void);
void moxi_host_shortcut(int32_t id, int32_t key, int32_t modifiers, const char *title);
void moxi_host_enable_shortcuts(uint32_t enabled);
/* Uses the optional moxi_app_ink_input export; idempotent on each app frame. */
void moxi_host_enable_ink(int32_t enabled);

/* A negative result requests direct drawing without end. Otherwise draw
 * [result, count), call end and repaint all directly if it returns zero. */
int64_t moxi_host_begin_ink_layer(uint64_t epoch, uint64_t count);
int32_t moxi_host_end_ink_layer(uint64_t completed);
int64_t moxi_host_begin_split_ink_layer(uint64_t epoch, uint64_t count);
int32_t moxi_host_end_split_ink_layer(uint64_t completed);
int64_t moxi_host_begin_upper_ink_layer(uint64_t epoch, uint64_t count);
int32_t moxi_host_end_upper_ink_layer(uint64_t completed);
int32_t moxi_host_relabel_ink_layer(int32_t image, uint64_t epoch, uint64_t expected, uint64_t logical);
int64_t moxi_host_begin_active_ink_layer(uint64_t epoch, uint64_t count);
int32_t moxi_host_end_active_ink_layer(uint64_t completed);
// Isolated source, then opacity and blend against the destination.
// Stable mode values in moxi.compositing. Close with end_ink_opacity.
void moxi_host_begin_ink_group(int32_t percent, int32_t mode);
void moxi_host_begin_ink_opacity(int32_t percent);
void moxi_host_end_ink_opacity(void);
void moxi_host_set_ink_high_frame_rate(int enabled);
void moxi_host_open_library(int64_t file_limit, int32_t restore_selected, int32_t create_if_empty);
int32_t moxi_host_recovery_next(void);
int32_t moxi_host_recovery_read(void *bytes, int32_t size);
int32_t moxi_host_recovery_admit(int32_t size, int32_t header_bytes);
int64_t moxi_host_recovery_remaining(void);
int32_t moxi_host_recovery_write(const void *bytes, int32_t size);

void moxi_host_begin(uint32_t background);
void moxi_host_end(void);
/* Logical scrollable height for the current frame, at least the viewport. */
void moxi_host_set_content_extent(float width, float height);
/* When enabled, UIScrollView will not cancel touches in the paint canvas view. */
void moxi_host_set_canvas_captures_pan(int32_t enabled);
/* Clips apply to painted geometry and anonymous text (id=0), nest, and must be
 * balanced before end. Identified text and native controls are overlay views;
 * emit them outside clips. */
void moxi_host_clip(float x, float y, float width, float height, float radius);
/* Save and concatenate the affine mapping (ax+cy+tx, bx+dy+ty).
   Like clip, this pushes one entry on the graphics state stack. */
void moxi_host_push_transform(float a,float b,float c,float d,float tx,float ty);
void moxi_host_pop_clip(void);
void moxi_host_rect(float x, float y, float width, float height,
                    float radius, uint32_t color);
/* Interpolate from top to bottom inside the rectangle and current clip. */
void moxi_host_vertical_gradient(float x, float y, float width, float height,
                                  uint32_t top, uint32_t bottom);
void moxi_host_ellipse(float x, float y, float width, float height,
                       uint32_t color);
void moxi_host_stroke_ellipse(float x, float y, float width, float height,
                              float stroke_width, uint32_t color);
void moxi_host_line(float x1, float y1, float x2, float y2,
                    float width, uint32_t color);
void moxi_host_stroke_rounded_rect(float x, float y, float width, float height,
                                   float radius, float stroke_width, uint32_t color);
void moxi_host_linear_gradient(float x, float y, float width, float height,
                               float start_x, float start_y, float end_x, float end_y,
                               uint32_t start_color, uint32_t end_color, float opacity);
/* Typed path replay for scene ``SCENE_PATH`` commands. ``path_paint`` consumes the path. */
void moxi_host_path_begin(void);
/* Select parity for this path's fill and gradient clips. Begin resets to winding. */
void moxi_host_path_clip(void);
void moxi_host_path_even_odd(void);
void moxi_host_path_move(float x, float y);
void moxi_host_path_line(float x, float y);
void moxi_host_path_quad(float cx, float cy, float x, float y);
void moxi_host_path_cubic(float c1x, float c1y, float c2x, float c2y, float x, float y);
void moxi_host_path_close(void);
/* Fill using padded stops. Retain the path for a following path_paint stroke. */
void moxi_host_path_radial(float x, float y, float ux, float uy, float vx, float vy,
                           uint32_t start, uint32_t end);
/* Up to four ordered interior colors, reset on path_begin. */
void moxi_host_path_gradient_stop(float offset, uint32_t color);
void moxi_host_path_gradient(float x1, float y1, float x2, float y2,
                             uint32_t start_rgba, uint32_t end_rgba);
void moxi_host_path_paint(uint32_t fill, float fill_opacity, uint32_t stroke,
                          float stroke_width, float stroke_opacity);
/* RGBA8 rows, tightly packed. Draw inside the active clip and logical frame. */
// Adjacent straight RGBA8 tiles share edges. Cover each device sample
// once, including under magnification, fractional scale and rotation.
// With replace, overwrite the isolated destination even for transparent
// samples. This never applies to a composited stack or direct page drawing.
void moxi_host_bitmap_tile(const uint8_t *pixels, int32_t byte_count,
                           int32_t pixel_width, int32_t pixel_height,
                           float left, float top, float right, float bottom, int32_t replace);
void moxi_host_bitmap(const uint8_t *pixels, int32_t byte_count,
                      int32_t pixel_width, int32_t pixel_height,
                      float x, float y, float width, float height,
                      float opacity);
void moxi_host_text(int32_t id, float x, float y, float width, float height,
                    const char *text, float size, int32_t face, int32_t weight,
                    int32_t align, uint32_t color);
/* Single-line native editor. Retain it across frames by ID, including its
 * first-responder, selection and in-progress composition state. Synchronize
 * app text only when it differs and composition is inactive. label is the
 * accessibility name; placeholder is the visible empty-value hint. */
void moxi_host_text_field(int32_t id, float x, float y, float width, float height,
                          const char *value, const char *placeholder,
                          const char *label, float size, uint32_t fill,
                          uint32_t foreground, uint32_t border, float radius,
                          int32_t multiline);
void moxi_host_begin_accessibility(void);
void moxi_host_set_accessibility_node(
    int index,
    int identifier,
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
void moxi_host_end_accessibility(void);
/* Optional state for the preceding control. By default a new control is
 * enabled and unselected. A control using this call emits it every frame. */
void moxi_host_control_state(int32_t id, int32_t enabled, int32_t selected);
void moxi_host_control(int32_t kind, int32_t id, float x, float y,
                       float width, float height, const char *label,
                       const char *glyph, float radius,
                       float value, float minimum, float maximum,
                       int32_t style, uint32_t fill, uint32_t foreground);

#define MOXI_FILE_EXPORT_IDLE 0
#define MOXI_FILE_EXPORT_PENDING 1
#define MOXI_FILE_EXPORT_SAVED 2
#define MOXI_FILE_EXPORT_CANCELLED 3
#define MOXI_FILE_EXPORT_FAILED 4

/* Queue bytes for a user-directed export (iOS document picker, test sink).
 * filename is a suggested basename; content_type is a MIME type such as
 * image/svg+xml. Returns 0 when queued and nonzero when rejected. */
int32_t moxi_host_offer_file_export(const char *filename, const char *content_type,
                                    const char *bytes, int32_t byte_count);
// One window-local SVG producer. Finish requests publication or discards
// the staged file. Only the picker reports a confirmed save.
// The import worker is isolated from the displayed application. Its context
// owns an open file and an unpublished journal until validation succeeds.
enum { MOXI_IMPORT_REJECT, MOXI_IMPORT_EDITABLE, MOXI_IMPORT_PATHS, MOXI_IMPORT_TOO_LARGE, MOXI_IMPORT_IMAGE };
int32_t moxi_app_import_kind(const uint8_t *prefix, intptr_t length, intptr_t size);
int32_t moxi_app_import_drawing(intptr_t context);
// Query the originating window before decoding. Preparation needs only a
// borrowed transfer and may run on a worker. Consume each nonzero handle
// exactly once on the same window, or use apply=0 without a live window.
intptr_t moxi_app_image_budget(void);
intptr_t moxi_app_prepare_image(intptr_t context, intptr_t budget);
int32_t moxi_app_finish_image(intptr_t handle, int32_t apply);
int32_t moxi_app_import_image(intptr_t context);
// The stage and UTF-8 span stay inside this synchronous worker call.
int32_t moxi_app_import_paths(intptr_t context);
typedef int32_t (*MoxiSvgPage)(void *stage, double width, double height);
typedef int32_t (*MoxiSvgPath)(void *stage, const uint8_t *data, intptr_t length,
                               uint32_t color, int32_t filled, double width,
                               double a, double b, double c, double d, double e, double f);
int32_t moxi_host_svg_parse(intptr_t context, void *stage, MoxiSvgPage page, MoxiSvgPath path);
intptr_t moxi_host_drawing_read(intptr_t context, void *bytes, intptr_t capacity);
int32_t moxi_host_drawing_write(intptr_t context, const void *bytes, int32_t count);
enum { MOXI_DRAWINGS_LIST, MOXI_DRAWINGS_IMPORT, MOXI_DRAWINGS_COPY, MOXI_DRAWINGS_PLACE };
enum { MOXI_COPY_FAILED, MOXI_COPY_MORE, MOXI_COPY_DONE };
/* Window thread only. Use the single step for a one-record sink, or a
 * bounded slice when the sink accepts successive records. Both may return
 * MORE without writing. Pass first only once and yield between slices. */
int32_t moxi_app_drawing_copy(intptr_t context, int32_t first);
int32_t moxi_app_drawing_copy_slice(intptr_t context, int32_t first);
void moxi_host_drawings(int32_t action);
int32_t moxi_host_svg_begin(int32_t editable);
/* The host pushes a transparent, page-space drawing context only when
 * acquire returns a positive row count. Submit pops it exactly once.
 * A zero count waits for a refresh. A negative count terminates the job. */
int32_t moxi_host_png_begin(int32_t width, int32_t height);
int32_t moxi_host_png_margin(void);
int32_t moxi_host_png_acquire(int32_t expected_row);
int32_t moxi_host_png_submit(void);
void moxi_host_png_cancel(void);
int32_t moxi_host_svg_ready(void);
intptr_t moxi_svg_sink_write(intptr_t context, const uint8_t *bytes, intptr_t count);
void moxi_host_svg_finish(int32_t result);
int32_t moxi_host_file_export_status(void);
void moxi_host_ack_file_export(void);
/* Test-only: the next offer is cancelled without writing bytes. */
void moxi_host_test_cancel_next_file_export(void);
/* Test-only: read captured export bytes; returns length or -1. */
int32_t moxi_host_test_last_file_export(char *out, int32_t capacity);
int moxi_host_test_file_export_offer_count(void);

#ifdef __cplusplus
}
#endif
#endif
