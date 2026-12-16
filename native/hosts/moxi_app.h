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
#define MOXI_APP_STATE_BYTES 2048
#define MOXI_APP_STATE_ALIGNMENT 16
#define MOXI_APP_ACTION 20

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
#define MOXI_APP_STYLE_PRIMARY 1
#define MOXI_APP_STYLE_SECONDARY 2

/* Link exactly one Mojo app object into a host. A new per-instance state block
 * must be selected before reset/frame/input. Reset initializes it; frame emits
 * a complete immediate scene. dt is elapsed seconds and is clamped by the app.
 * Input uses MOXI_HOST pointer/touch kinds. For MOXI_APP_ACTION, id is the
 * emitted control ID and x is its new value (ignored by buttons). */
void moxi_app_reset(void);
/* Return nonzero to request another animation frame. Input and layout always invalidate. */
int32_t moxi_app_frame(float width, float height, float top_inset,
                    float bottom_inset, float dt);
void moxi_app_input(int32_t kind, int32_t id, float x, float y);

/* Host implementations. State is opaque, zeroed, suitably aligned storage;
 * hosts never inspect its layout. Strings are NUL-terminated UTF-8 and valid
 * only for the duration of the call, so a retained presenter must copy them.
 * Colors are unpremultiplied 0xRRGGBBAA. begin/end bracket one complete scene.
 * Nonzero text/control IDs are stable accessibility identifiers; hosts expose
 * them as "moxi-<decimal ID>". Text is accessible static text. Controls use the
 * supplied label for their visible and accessibility labels. An optional UTF-8
 * glyph decorates the visible label only; radius is the button corner radius.
 * For sliders fill is the minimum track and foreground the maximum track.
 * Any control not emitted in the current frame is removed. */
void *moxi_host_app_state(void);
void moxi_host_begin(uint32_t background);
void moxi_host_end(void);
/* Clips apply to painted geometry and anonymous text (id=0), nest, and must be
 * balanced before end. Identified text and native controls are overlay views;
 * emit them outside clips. */
void moxi_host_clip(float x, float y, float width, float height, float radius);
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
void moxi_host_text(int32_t id, float x, float y, float width, float height,
                    const char *text, float size, int32_t face, int32_t weight,
                    int32_t align, uint32_t color);
void moxi_host_control(int32_t kind, int32_t id, float x, float y,
                       float width, float height, const char *label,
                       const char *glyph, float radius,
                       float value, float minimum, float maximum,
                       int32_t style, uint32_t fill, uint32_t foreground);

#ifdef __cplusplus
}
#endif
#endif
