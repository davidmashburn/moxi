/* Link separately to each Mojo app object. This presenter records commands;
 * it intentionally knows app policies only in these test assertions. */
#include "../native/hosts/moxi_app.h"
#include <assert.h>
#include <math.h>
#include <stdalign.h>
#include <stdio.h>
#include <string.h>

#ifndef MOXI_TEST_RIPPLE
#define MOXI_TEST_RIPPLE 0
#endif
#ifndef MOXI_TEST_SPRING
#define MOXI_TEST_SPRING 0
#endif

static alignas(MOXI_APP_STATE_ALIGNMENT) unsigned char states[2][MOXI_APP_STATE_BYTES];
static int selected, controls, texts, clips, wave_circles, lines;
static float center_x[4], center_y[4];
static float stage_x, stage_y, stage_w, stage_h, weight_x, weight_y, damping;
static char value_text[64];

void *moxi_host_app_state(void) { return states[selected]; }
void moxi_host_begin(uint32_t color) {
    assert(color == (MOXI_TEST_RIPPLE ? 0x071421FF : 0xF7F2E5FF));
    controls = texts = clips = wave_circles = lines = 0;
    value_text[0] = 0;
}
void moxi_host_end(void) { assert(clips == 0); }
void moxi_host_clip(float x, float y, float w, float h, float radius) {
    assert(w > 0 && h > 0 && radius >= 0);
    stage_x = x; stage_y = y; stage_w = w; stage_h = h;
    clips++;
}
void moxi_host_pop_clip(void) { assert(clips > 0); clips--; }
void moxi_host_rect(float x, float y, float w, float h, float r, uint32_t color) {
    assert(isfinite(x) && isfinite(y) && w > 0 && h > 0 && r >= 0);
    (void)color;
}
void moxi_host_vertical_gradient(float x, float y, float w, float h,
                                  uint32_t top, uint32_t bottom) {
    assert(isfinite(x) && isfinite(y) && w > 0 && h > 0);
    (void)top;
    (void)bottom;
}
void moxi_host_ellipse(float x, float y, float w, float h, uint32_t color) {
    assert(isfinite(x) && isfinite(y) && w > 0 && h > 0);
    if (color == 0xFCBD59FF && w == 58) { weight_x = x + w/2; weight_y = y + h/2; }
}
void moxi_host_stroke_ellipse(float x, float y, float w, float h, float width, uint32_t color) {
    assert(clips == 1 && w == h && w > 0 && width > 0 && (color & 255));
    if (wave_circles < 4) {
        center_x[wave_circles] = x + w / 2;
        center_y[wave_circles] = y + h / 2;
    }
    wave_circles++;
}
void moxi_host_line(float x1, float y1, float x2, float y2, float w, uint32_t c) {
    assert(isfinite(x1) && isfinite(y1) && isfinite(x2) && isfinite(y2) && w > 0);
    if (MOXI_TEST_RIPPLE) assert(!clips);
    lines++;
    (void)c;
}
void moxi_host_text(int32_t id, float x, float y, float w, float h,
                    const char *text, float size, int32_t face, int32_t weight,
                    int32_t align, uint32_t color) {
    assert(id > 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0 && size > 0);
    assert(text && *text);
    assert(face >= MOXI_APP_FONT_SYSTEM && face <= MOXI_APP_FONT_MONOSPACE);
    assert(weight >= MOXI_APP_WEIGHT_REGULAR && weight <= MOXI_APP_WEIGHT_BOLD);
    assert(align >= MOXI_APP_ALIGN_LEFT && align <= MOXI_APP_ALIGN_RIGHT);
    if (id == 213) {
        assert(h == 84 && align == MOXI_APP_ALIGN_CENTER);
        assert(strlen(text) < sizeof value_text);
        strcpy(value_text, text);
    }
    texts++;
    (void)color;
}
void moxi_host_control(int32_t kind, int32_t id, float x, float y,
                       float w, float h, const char *label, const char *glyph,
                       float radius, float value, float minimum, float maximum,
                       int32_t style, uint32_t fill, uint32_t foreground) {
    assert(id > 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0);
    assert(label && *label && glyph && radius >= 0);
    assert(style == MOXI_APP_STYLE_PRIMARY || style == MOXI_APP_STYLE_SECONDARY);
    if (kind == MOXI_APP_CONTROL_SLIDER) {
        assert(id == 101 && !strcmp(label, "Damping"));
        assert(minimum == 0 && maximum == 1 && value >= 0 && value <= 1);
        assert(fill == 0x14332BFF && foreground == 0xDEDACEFF);
        damping = value;
    } else { assert(kind == MOXI_APP_CONTROL_BUTTON); if (!MOXI_TEST_RIPPLE) assert(*glyph); }
    controls++;
}
static int frame(float dt) { return moxi_app_frame(402, 874, 62, 34, dt); }
#if MOXI_TEST_SPRING
static void near(float a, float b) { assert(fabsf(a-b) < 0.0001f); }
#endif

int main(void) {
    moxi_app_reset();
#if MOXI_TEST_RIPPLE
    assert(frame(0) && controls == 1 && texts == 2);
    for (int i = 0; i < 100; i++) frame(1.f/60);
    assert(!frame(0) && wave_circles == 0 && lines == 15); // Eleven grid lines and four border edges.
    // A tap ending before the next frame still emits a whole reflected ring.
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 8, stage_x + 3, stage_y + 3);
    moxi_app_input(MOXI_HOST_TOUCH_END, 8, stage_x + 3, stage_y + 3);
    for (int i = 0; i < 12; i++) assert(frame(1.f/60));
    assert(wave_circles == 4); // Source and its three corner reflections.
    for (int i = 0; i < 4; i++) {
        assert(fabsf(center_x[i] - (stage_x + (i % 2 ? 3 : -3))) < .001f);
        assert(fabsf(center_y[i] - (stage_y + (i / 2 ? 3 : -3))) < .001f);
    }
    for (int i = 0; i < 100; i++) frame(1.f/60);
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 303, 0, 0);
    for (int i = 0; i < 12; i++) assert(frame(1.f/60));
    assert(wave_circles == 1); // A center drop has yet to reach a wall.
    puts("Portable Ripple Tank C ABI tests passed");
#elif MOXI_TEST_SPRING
    assert(frame(0) == 0);
    assert(controls == 3 && texts == 3);
    near(stage_y, 168);
    near(weight_y, stage_y + stage_h * .56f);
    near(damping, .28f);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(frame(0) != 0);
    near(weight_y, stage_y + stage_h * (.56f + .95f * .28f));
    float plucked = weight_y;
    frame(1.0f/60);
    assert(weight_y < plucked);
    moxi_app_input(MOXI_APP_ACTION, 101, .7f, 0);
    frame(0); near(damping, .7f);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    frame(0); near(damping, .28f);
    float rest = weight_y;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 9, weight_x, rest + 10);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 10, weight_x, rest + 100);
    frame(0); near(weight_y, rest);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 9, weight_x, rest + 80);
    assert(frame(0) == 0); near(weight_y, rest + 70);
    moxi_app_input(MOXI_HOST_POINTER_CANCEL, 9, weight_x, -900);
    frame(0); near(weight_y, rest + 70);
    frame(1.0f/30); assert(weight_y < rest + 70);
    selected = 1; moxi_app_reset(); frame(0);
    near(weight_y, stage_y + stage_h * .56f);
    selected = 0; frame(0); assert(weight_y > rest);
    moxi_app_frame(844, 390, 0, 21, 0);
    assert(controls == 3 && texts == 3 && stage_h > 0);
    puts("Portable spring C ABI tests passed");
#else
    assert(frame(0) == 0);
    assert(controls == 2 && texts == 4 && !strcmp(value_text, "Count: 0"));
    for (int i = 0; i < 12; i++) moxi_app_input(MOXI_APP_ACTION, 201, 0, 0);
    frame(0); assert(!strcmp(value_text, "Count: 12"));
    moxi_app_input(MOXI_APP_ACTION, -1, 0, 0);
    frame(0); assert(!strcmp(value_text, "Count: 12"));
    selected = 1; moxi_app_reset(); frame(0);
    assert(!strcmp(value_text, "Count: 0"));
    selected = 0; frame(0); assert(!strcmp(value_text, "Count: 12"));
    moxi_app_input(MOXI_APP_ACTION, 202, 0, 0);
    frame(0); assert(!strcmp(value_text, "Count: 0"));
    puts("Portable counter C ABI tests passed");
#endif
    return 0;
}
