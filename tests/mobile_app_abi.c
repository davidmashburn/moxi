/* Link separately to each Mojo app object. This presenter records commands;
 * it intentionally knows app policies only in these test assertions. */
#include "../native/hosts/moxi_app.h"
#include <assert.h>
#include <math.h>
#include <stdalign.h>
#include <stdio.h>
#include <string.h>

#ifndef MOXI_TEST_THEME
#define MOXI_TEST_THEME 0
#endif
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

#if MOXI_TEST_THEME
static const char *expected_field_text = "";
static int field_count;
static uint32_t background;
static unsigned theme_buttons, theme_selected;
struct control_bounds { float x, y, w, h; };
static struct control_bounds theme_bounds[12];
static int bounds_count;

static void record_bounds(float x, float y, float w, float h) {
    assert(bounds_count < 12);
    theme_bounds[bounds_count++] = (struct control_bounds){ x, y, w, h };
}

static void check_layout(float width, float height, float top, float bottom) {
    assert(!moxi_app_frame(width, height, top, bottom, 0));
    assert(bounds_count == 12);
    for (int i = 0; i < bounds_count; i++) {
        struct control_bounds a = theme_bounds[i];
        assert(a.x >= 0 && a.y >= top && a.x + a.w <= width + .01f);
        assert(a.y + a.h <= height - bottom + .01f);
        for (int j = 0; j < i; j++) {
            struct control_bounds b = theme_bounds[j];
            assert(a.x + a.w <= b.x || b.x + b.w <= a.x ||
                   a.y + a.h <= b.y || b.y + b.h <= a.y);
        }
    }
}

static unsigned theme_button_bit(int32_t id) {
    if (id >= 10 && id <= 13) return 1u << (id - 10);
    if (id >= 20 && id <= 24) return 1u << (id - 20 + 4);
    assert(id == 3102 || id == 3103);
    return 1u << (id - 3102 + 9);
}
#endif

void *moxi_host_app_state(void) { return states[selected]; }
void moxi_host_begin(uint32_t color) {
#if MOXI_TEST_THEME
    bounds_count = field_count = 0;
    theme_selected = 0;
    theme_buttons = 0;
    background = color;
#else
    assert(color == (MOXI_TEST_RIPPLE ? 0x071421FF : 0xF7F2E5FF));
#endif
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
#if MOXI_TEST_THEME
    if (id == 4001) {
        assert(strlen(text) < sizeof value_text);
        strcpy(value_text, text);
    }
#endif
    if (id == 213) {
        assert(h == 84 && align == MOXI_APP_ALIGN_CENTER);
        assert(strlen(text) < sizeof value_text);
        strcpy(value_text, text);
    }
    texts++;
    (void)color;
}
void moxi_host_text_field(int32_t id, float x, float y, float w, float h,
                          const char *value, const char *placeholder, const char *label,
                          float size, uint32_t fill, uint32_t foreground,
                          uint32_t border, float radius) {
    assert(id > 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0 && size > 0);
    assert(value && placeholder && label && *label && radius >= 0);
#if MOXI_TEST_THEME
    record_bounds(x, y, w, h);
    assert(!strcmp(value, expected_field_text));
    field_count++;
#endif
    (void)fill; (void)foreground; (void)border;
}
void moxi_host_control(int32_t kind, int32_t id, float x, float y,
                       float w, float h, const char *label, const char *glyph,
                       float radius, float value, float minimum, float maximum,
                       int32_t style, uint32_t fill, uint32_t foreground) {
    assert(id > 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0);
    assert(label && *label && glyph && radius >= 0);
    assert(style == MOXI_APP_STYLE_PRIMARY || style == MOXI_APP_STYLE_SECONDARY);
#if MOXI_TEST_THEME
    record_bounds(x, y, w, h);
    unsigned bit = theme_button_bit(id);
    assert(!(theme_buttons & bit));
    theme_buttons |= bit;
#endif
    if (kind == MOXI_APP_CONTROL_SLIDER) {
        assert(id == 101 && !strcmp(label, "Damping"));
        assert(minimum == 0 && maximum == 1 && value >= 0 && value <= 1);
        assert(fill == 0x14332BFF && foreground == 0xDEDACEFF);
        damping = value;
    } else if (kind == MOXI_APP_CONTROL_SWITCH) {
        assert(MOXI_TEST_THEME && id == 3103 && (value == 0 || value == 1));
    } else { assert(kind == MOXI_APP_CONTROL_BUTTON); if (!MOXI_TEST_RIPPLE && !MOXI_TEST_THEME) assert(*glyph); }
    controls++;
}
void moxi_host_control_state(int32_t id, int32_t enabled, int32_t is_selected) {
#if MOXI_TEST_THEME
    assert(enabled);
    if (id == 3101) { assert(field_count == 1 && !is_selected); return; }
    unsigned bit = theme_button_bit(id);
    assert(theme_buttons & bit);
    if (is_selected) theme_selected |= bit;
#else
    (void)id; (void)enabled; (void)is_selected;
#endif
}

static int frame(float dt) { return moxi_app_frame(402, 874, 62, 34, dt); }
#if MOXI_TEST_SPRING
static void near(float a, float b) { assert(fabsf(a-b) < 0.0001f); }
#endif

int main(void) {
    moxi_app_reset();
#if MOXI_TEST_THEME
    check_layout(740, 402, 0, 21);
    check_layout(375, 667, 20, 0);
    check_layout(402, 874, 62, 34);
    assert(controls == 11 && field_count == 1 && theme_buttons == 0x7ff);
    uint32_t palette[4];
    const char *status[] = {"Switched to Dark Slate palette.", "Switched to Clean Light palette.",
                            "Switched to Neutral Zinc palette.", "Switched to Emerald Teal palette."};
    for (int i = 0; i < 4; i++) {
        moxi_app_input(MOXI_APP_ACTION, 10 + i, 0, 0);
        frame(0);
        assert(!strcmp(value_text, status[i]));
        assert((theme_selected & 0xf) == (1u << i));
        palette[i] = background;
    }
    assert(palette[0] != palette[1] && palette[1] != palette[3]);
    for (int i = 0; i < 5; i++) {
        moxi_app_input(MOXI_APP_ACTION, 20 + i, 0, 0);
        frame(0);
        char expected[64];
        snprintf(expected, sizeof expected, "Recipe button clicked! Count: %d", i + 1);
        assert(!strcmp(value_text, expected));
    }
    moxi_app_input(MOXI_APP_ACTION, 3102, 0, 0);
    frame(0); assert(!strcmp(value_text, "Checkbox disabled."));
    moxi_app_input(MOXI_APP_ACTION, 3103, 0, 0);
    frame(0); assert(!strcmp(value_text, "Switch off."));
    expected_field_text = "café 🌊";
    moxi_app_text_input(3101, expected_field_text);
    frame(0); assert(field_count == 1);
    selected = 1; moxi_app_reset(); expected_field_text = "";
    frame(0); assert(field_count == 1 && background == palette[0]);
    selected = 0; expected_field_text = "café 🌊";
    moxi_app_frame(780, 480, 0, 0, 0);
    assert(field_count == 1 && theme_buttons == 0x7ff && background == palette[3]);
    puts("Portable Theme Showcase C ABI tests passed");
#elif MOXI_TEST_RIPPLE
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
    for (selected = 0; selected < 2; selected++) {
        moxi_app_destroy();
        moxi_app_destroy();
        assert(frame(0) == 0);
    }
    return 0;
}
