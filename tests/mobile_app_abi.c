/* Link separately to each Mojo app object. This presenter records commands;
 * it intentionally knows app policies only in these test assertions. */
#include "../native/hosts/moxi_app.h"
#include <assert.h>
#include <math.h>
#include <stdalign.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef MOXI_TEST_FORM
#define MOXI_TEST_FORM 0
#endif
#ifndef MOXI_TEST_THEME
#define MOXI_TEST_THEME 0
#endif
#ifndef MOXI_TEST_RIPPLE
#define MOXI_TEST_RIPPLE 0
#endif
#ifndef MOXI_TEST_SPRING
#define MOXI_TEST_SPRING 0
#endif
#ifndef MOXI_TEST_HOSTED_CATALOG
#define MOXI_TEST_HOSTED_CATALOG 0
#endif
#ifndef MOXI_TEST_HOSTED_AUTHORING
#define MOXI_TEST_HOSTED_AUTHORING 0
#endif
#ifndef MOXI_TEST_COMPOSED
#define MOXI_TEST_COMPOSED 0
#endif
#ifndef MOXI_TEST_ANIMATION
#define MOXI_TEST_ANIMATION 0
#endif
#ifndef MOXI_TEST_HOSTED_SCENE
#define MOXI_TEST_HOSTED_SCENE 0
#endif
#ifndef MOXI_TEST_FRACTAL
#define MOXI_TEST_FRACTAL 0
#endif
#ifndef MOXI_TEST_CORETEXT
#define MOXI_TEST_CORETEXT 0
#endif
#ifndef MOXI_TEST_HARFBUZZ
#define MOXI_TEST_HARFBUZZ 0
#endif
#ifndef MOXI_TEST_HOSTED_INPUT
#define MOXI_TEST_HOSTED_INPUT 0
#endif
#ifndef MOXI_TEST_INTERACTION
#define MOXI_TEST_INTERACTION 0
#endif
#ifndef MOXI_TEST_WX_STYLE
#define MOXI_TEST_WX_STYLE 0
#endif
#ifndef MOXI_TEST_WORKSPACE_INPUT
#define MOXI_TEST_WORKSPACE_INPUT 0
#endif
#ifndef MOXI_TEST_PLOT_SVG
#define MOXI_TEST_PLOT_SVG 0
#endif
#if MOXI_TEST_HELLO_WINDOW || MOXI_TEST_HELLO_COMPONENT || MOXI_TEST_ALIGNMENT \
    || MOXI_TEST_ROW || MOXI_TEST_WRAPPED || MOXI_TEST_NESTED || MOXI_TEST_COMPOSED
#undef MOXI_TEST_HOSTED_CATALOG
#define MOXI_TEST_HOSTED_CATALOG 1
#endif
#if MOXI_TEST_HELLO_WINDOW || MOXI_TEST_COUNTER \
    || MOXI_TEST_ALIGNMENT || MOXI_TEST_ROW || MOXI_TEST_WRAPPED || MOXI_TEST_NESTED
#define MOXI_TEST_SHORT_HOSTED_VIEW 1
#else
#define MOXI_TEST_SHORT_HOSTED_VIEW 0
#endif
#if MOXI_TEST_AUTHORING_COUNTER || MOXI_TEST_SHARED || MOXI_TEST_ALIGNMENT \
    || MOXI_TEST_ROW || MOXI_TEST_NESTED || MOXI_TEST_COMPOSED
#define MOXI_TEST_CATALOG_ACTIONS 1
#else
#define MOXI_TEST_CATALOG_ACTIONS 0
#endif

#if MOXI_TEST_CATALOG_ACTIONS
enum emitted_kind { EMITTED_LABEL, EMITTED_BUTTON, EMITTED_FIELD };
struct emitted_item {
    enum emitted_kind kind;
    int32_t id;
    char text[256];
};
static struct emitted_item emitted_items[64];
static int emitted_count;

static void record_emitted(enum emitted_kind kind, int32_t id, const char *text) {
    assert(emitted_count < (int)(sizeof emitted_items / sizeof emitted_items[0]));
    struct emitted_item *item = &emitted_items[emitted_count++];
    item->kind = kind;
    item->id = id;
    assert(strlen(text) < sizeof item->text);
    strcpy(item->text, text);
}

static int32_t emitted_id(enum emitted_kind kind, const char *text, int occurrence) {
    for (int i = 0; i < emitted_count; i++) {
        struct emitted_item *item = &emitted_items[i];
        if (item->kind == kind && !strcmp(item->text, text) && occurrence-- == 0)
            return item->id;
    }
    fprintf(stderr, "Missing emitted item: %s\n", text);
    assert(0);
    return 0;
}

static void assert_emitted(enum emitted_kind kind, int32_t id, const char *text) {
    for (int i = 0; i < emitted_count; i++) {
        struct emitted_item *item = &emitted_items[i];
        if (item->kind == kind && item->id == id) {
            if (strcmp(item->text, text))
                fprintf(stderr, "Emitted %d: expected '%s', got '%s'\n", id, text, item->text);
            assert(!strcmp(item->text, text));
            return;
        }
    }
    fprintf(stderr, "Missing emitted id: %d\n", id);
    assert(0);
}
#endif

static alignas(MOXI_APP_STATE_ALIGNMENT) unsigned char states[2][MOXI_APP_STATE_BYTES];
static int selected, controls, texts, clips, wave_circles, lines, scene_bitmaps;
static float center_x[4], center_y[4];
static float stage_x, stage_y, stage_w, stage_h, weight_x, weight_y;
#if MOXI_TEST_SPRING
static float damping;
#endif
#if MOXI_TEST_ANIMATION
static int animation_rebuilt_frames = -1;
#endif
static char value_text[256];
#if MOXI_TEST_WORKSPACE_INPUT || MOXI_TEST_HOSTED_CATALOG
static float content_extent;
#endif
#if MOXI_TEST_HOSTED_CATALOG
static int extent_during_present;
static int extent_before_end;
#endif
#if MOXI_TEST_WORKSPACE_INPUT
static int add_group_id;
static int close_first_group_id;
static int saw_new_group;
static float last_control_bottom;
#endif
#if MOXI_TEST_WX_STYLE
static char wx_combo_label[128];
static char wx_canvas_label[128];
static float wx_canvas_x, wx_canvas_y, wx_canvas_width, wx_canvas_height;
static float wx_canvas_dot_x, wx_canvas_dot_y;
#endif

#if MOXI_TEST_FORM
static int field_id, submit_id;
#endif
#if MOXI_TEST_THEME || MOXI_TEST_FORM
static const char *expected_field_text = "";
#endif
#if MOXI_TEST_THEME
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
#if MOXI_TEST_CATALOG_ACTIONS
    emitted_count = 0;
#endif
#if MOXI_TEST_HOSTED_CATALOG
    extent_during_present = 1;
    extent_before_end = 0;
#endif
#if MOXI_TEST_THEME
    bounds_count = field_count = 0;
    theme_selected = 0;
    theme_buttons = 0;
    background = color;
#elif MOXI_TEST_FORM
    field_id = submit_id = 0;
    assert((color & 255) == 255);
#elif MOXI_TEST_HOSTED_AUTHORING || MOXI_TEST_HOSTED_CATALOG || MOXI_TEST_HOSTED_INPUT
    (void)color;
#if MOXI_TEST_WORKSPACE_INPUT
    add_group_id = 0;
    close_first_group_id = 0;
    saw_new_group = 0;
    last_control_bottom = 0.f;
#endif
#else
    assert(color == (MOXI_TEST_RIPPLE ? 0x071421FF : 0xF7F2E5FF));
#endif
    controls = texts = clips = wave_circles = lines = scene_bitmaps = 0;
    value_text[0] = 0;
}
void moxi_host_set_canvas_captures_pan(int32_t enabled) { (void)enabled; }
void moxi_host_set_content_extent(float width, float height) {
    (void)width;
#if MOXI_TEST_HOSTED_CATALOG || MOXI_TEST_WORKSPACE_INPUT
    content_extent = height;
#endif
#if MOXI_TEST_HOSTED_CATALOG
    assert(extent_during_present);
    extent_before_end = 1;
#endif
    (void)height;
}
void moxi_host_end(void) {
#if MOXI_TEST_HOSTED_CATALOG
    assert(extent_during_present);
    assert(extent_before_end);
    extent_during_present = 0;
    extent_before_end = 0;
#endif
    assert(clips == 0);
}
void moxi_host_clip(float x, float y, float w, float h, float radius) {
    assert(w > 0 && h > 0 && radius >= 0);
    stage_x = x; stage_y = y; stage_w = w; stage_h = h;
    clips++;
}
void moxi_host_pop_clip(void) { assert(clips > 0); clips--; }
void moxi_host_rect(float x, float y, float w, float h, float r, uint32_t color) {
    assert(isfinite(x) && isfinite(y) && w > 0 && h > 0 && r >= 0);
#if MOXI_TEST_WX_STYLE
    if (w == 8.f && h == 8.f && r == 4.f) {
        wx_canvas_dot_x = x + 4.f;
        wx_canvas_dot_y = y + 4.f;
    }
#endif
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
void moxi_host_bitmap(const uint8_t *pixels, int32_t byte_count,
                      int32_t pixel_width, int32_t pixel_height,
                      float x, float y, float width, float height,
                      float opacity) {
    (void)opacity;
    (void)x;
    (void)y;
    (void)width;
    (void)height;
    assert(pixels && byte_count >= pixel_width * pixel_height * 4);
    assert(pixel_width > 0 && pixel_height > 0 && width > 0 && height > 0);
    scene_bitmaps++;
}

void moxi_host_line(float x1, float y1, float x2, float y2, float w, uint32_t c) {
    assert(isfinite(x1) && isfinite(y1) && isfinite(x2) && isfinite(y2) && w > 0);
    if (MOXI_TEST_RIPPLE) assert(!clips);
    lines++;
    (void)c;
}
void moxi_host_stroke_rounded_rect(float x, float y, float w, float h, float r, float width,
                                   uint32_t c) {
    (void)x; (void)y; (void)w; (void)h; (void)r; (void)width; (void)c;
}
void moxi_host_linear_gradient(float x, float y, float w, float h, float x1, float y1,
                                float x2, float y2, uint32_t start, uint32_t end, float opacity) {
    (void)x; (void)y; (void)w; (void)h; (void)x1; (void)y1; (void)x2; (void)y2;
    (void)start; (void)end; (void)opacity;
}
void moxi_host_path_begin(void) {}
void moxi_host_path_move(float x, float y) { (void)x; (void)y; }
void moxi_host_path_line(float x, float y) { (void)x; (void)y; }
void moxi_host_path_quad(float cx, float cy, float x, float y) {
    (void)cx; (void)cy; (void)x; (void)y;
}
void moxi_host_path_cubic(float c1x, float c1y, float c2x, float c2y, float x, float y) {
    (void)c1x; (void)c1y; (void)c2x; (void)c2y; (void)x; (void)y;
}
void moxi_host_path_close(void) {}
void moxi_host_path_paint(uint32_t fill, float fill_a, uint32_t stroke, float stroke_w,
                          float stroke_a) {
    (void)fill; (void)fill_a; (void)stroke; (void)stroke_w; (void)stroke_a;
}
void moxi_host_text(int32_t id, float x, float y, float w, float h,
                    const char *text, float size, int32_t face, int32_t weight,
                    int32_t align, uint32_t color) {
    assert(id >= 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0 && size > 0);
    assert(text && *text);
    assert(face >= MOXI_APP_FONT_SYSTEM && face <= MOXI_APP_FONT_MONOSPACE);
    assert(weight >= MOXI_APP_WEIGHT_REGULAR && weight <= MOXI_APP_WEIGHT_BOLD);
    assert(align >= MOXI_APP_ALIGN_LEFT && align <= MOXI_APP_ALIGN_RIGHT);
#if MOXI_TEST_CATALOG_ACTIONS
    record_emitted(EMITTED_LABEL, id, text);
#endif
#if MOXI_TEST_FORM || MOXI_TEST_THEME
    if ((MOXI_TEST_THEME && id == 4001) || (MOXI_TEST_FORM && strcmp(text, "Name"))) {
        assert(strlen(text) < sizeof value_text);
        strcpy(value_text, text);
    }
#endif
    if (id == 213) {
        assert(h == 84 && align == MOXI_APP_ALIGN_CENTER);
        assert(strlen(text) < sizeof value_text);
        strcpy(value_text, text);
    }
#if MOXI_TEST_CORETEXT || MOXI_TEST_HARFBUZZ
    if (id == 3) {
        assert(strlen(text) < sizeof value_text);
        strcpy(value_text, text);
    }
#endif
#if MOXI_TEST_HOSTED_INPUT
    if (id == 13 || id == 107) {
        assert(strlen(text) < sizeof value_text);
        strcpy(value_text, text);
    }
#endif
#if MOXI_TEST_WORKSPACE_INPUT
    if (strstr(text, "New group") != NULL) saw_new_group = 1;
#endif
#if MOXI_TEST_ANIMATION
    if (id == 3) {
        const char *marker = "rebuilt frames: ";
        const char *at = strstr(text, marker);
        assert(at);
        animation_rebuilt_frames = atoi(at + strlen(marker));
    }
#endif
    texts++;
    (void)color;
}
void moxi_host_text_field(int32_t id, float x, float y, float w, float h,
                          const char *value, const char *placeholder, const char *label,
                          float size, uint32_t fill, uint32_t foreground,
                          uint32_t border, float radius, int32_t multiline) {
    assert(id > 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0 && size > 0);
    assert(value && placeholder && label && *label && radius >= 0);
#if MOXI_TEST_CATALOG_ACTIONS
    record_emitted(EMITTED_FIELD, id, value);
#endif
#if MOXI_TEST_THEME
    record_bounds(x, y, w, h);
    field_count++;
#elif MOXI_TEST_FORM
    assert(!field_id && !strcmp(label, "Name") && !strcmp(placeholder, "Enter your name"));
    field_id = id;
#endif
#if MOXI_TEST_FORM || MOXI_TEST_THEME
    assert(!strcmp(value, expected_field_text));
#endif
    (void)fill; (void)foreground; (void)border; (void)multiline;
}
void moxi_host_begin_accessibility(void) {}
void moxi_host_set_accessibility_node(
    int index, int identifier, int parent_id, int role, const char *label,
    const char *value, const char *hint, float x, float y, float width, float height,
    int enabled, int focused, int selected, int checked, int expanded, int has_value_range,
    float value_min, float value_max, float value_now, int actions) {
#if MOXI_TEST_WX_STYLE
    if (identifier == 139) {
        wx_canvas_x = x; wx_canvas_y = y;
        wx_canvas_width = width; wx_canvas_height = height;
        assert(strlen(label) < sizeof wx_canvas_label);
        strcpy(wx_canvas_label, label);
    }
#endif
    (void)index; (void)identifier; (void)parent_id; (void)role; (void)label; (void)value;
    (void)hint; (void)x; (void)y; (void)width; (void)height; (void)enabled; (void)focused;
    (void)selected; (void)checked; (void)expanded; (void)has_value_range; (void)value_min;
    (void)value_max; (void)value_now; (void)actions;
}
void moxi_host_end_accessibility(void) {}
void moxi_host_control(int32_t kind, int32_t id, float x, float y,
                       float w, float h, const char *label, const char *glyph,
                       float radius, float value, float minimum, float maximum,
                       int32_t style, uint32_t fill, uint32_t foreground) {
    assert(id > 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0);
    assert(label && *label && glyph && radius >= 0);
    assert(style == MOXI_APP_STYLE_PRIMARY || style == MOXI_APP_STYLE_SECONDARY);
#if MOXI_TEST_CATALOG_ACTIONS
    if (kind == MOXI_APP_CONTROL_BUTTON) record_emitted(EMITTED_BUTTON, id, label);
#endif
#if MOXI_TEST_THEME
    record_bounds(x, y, w, h);
    unsigned bit = theme_button_bit(id);
    assert(!(theme_buttons & bit));
    theme_buttons |= bit;
#elif MOXI_TEST_FORM
    assert(!submit_id && kind == MOXI_APP_CONTROL_BUTTON && !strcmp(label, "Submit"));
    submit_id = id;
#elif MOXI_TEST_WORKSPACE_INPUT
    if (kind == MOXI_APP_CONTROL_BUTTON && !strcmp(label, "Add group")) add_group_id = id;
    if (kind == MOXI_APP_CONTROL_BUTTON && !strcmp(label, "Close first group")) close_first_group_id = id;
    if (y + h > last_control_bottom) last_control_bottom = y + h;
#elif MOXI_TEST_WX_STYLE
    if (id == 132 && strlen(label) < sizeof wx_combo_label) strcpy(wx_combo_label, label);
#endif
    if (kind == MOXI_APP_CONTROL_SLIDER) {
#if MOXI_TEST_SPRING
        assert(id == 101 && !strcmp(label, "Damping"));
        assert(minimum == 0 && maximum == 1 && value >= 0 && value <= 1);
        assert(fill == 0x14332BFF && foreground == 0xDEDACEFF);
        damping = value;
#else
        (void)minimum;
        (void)maximum;
        (void)value;
#endif
    } else if (kind == MOXI_APP_CONTROL_SWITCH) {
        if (MOXI_TEST_THEME) {
            assert(id == 3103 && (value == 0 || value == 1));
        }
        assert(MOXI_TEST_THEME || MOXI_TEST_HOSTED_CATALOG || MOXI_TEST_HOSTED_AUTHORING
               || MOXI_TEST_HOSTED_INPUT);
    } else {
        assert(kind == MOXI_APP_CONTROL_BUTTON);
        if (!MOXI_TEST_FORM && !MOXI_TEST_THEME && !MOXI_TEST_RIPPLE && !MOXI_TEST_HOSTED_CATALOG
            && !MOXI_TEST_HOSTED_AUTHORING && !MOXI_TEST_HOSTED_INPUT) {
            assert(*glyph);
        }
    }
    controls++;
#if !MOXI_TEST_SPRING
    (void)fill;
    (void)foreground;
#endif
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

#if (MOXI_TEST_HOSTED_CATALOG && !MOXI_TEST_ANIMATION && !MOXI_TEST_FRACTAL \
      && !MOXI_TEST_HOSTED_INPUT) \
    || MOXI_TEST_WORKSPACE_INPUT
static void assert_hosted_extent_stable(int repeats) {
    float stable = content_extent;
    for (int i = 0; i < repeats; i++) {
        frame(0);
        assert(fabsf(content_extent - stable) < 0.01f);
    }
}
#endif

#if MOXI_TEST_HOSTED_CATALOG && !MOXI_TEST_ANIMATION && !MOXI_TEST_FRACTAL \
    && !MOXI_TEST_HOSTED_INPUT
#if MOXI_TEST_SHORT_HOSTED_VIEW
static void assert_extent_matches_host_viewport(float host_height) {
    assert(fabsf(content_extent - host_height) < 0.5f);
}
#endif

static void exercise_hosted_layout_viewport(void) {
    const float width = 402.f;
    const float top = 62.f;
    const float bottom = 34.f;
    const float tall = 874.f;
#if MOXI_TEST_SHORT_HOSTED_VIEW
    assert_extent_matches_host_viewport(tall);
#endif
    assert_hosted_extent_stable(30);
    assert(!moxi_app_frame(width, tall, top, 0.f, 0.f));
#if MOXI_TEST_SHORT_HOSTED_VIEW
    {
        float stable = content_extent;
        assert_extent_matches_host_viewport(tall);
        for (int i = 0; i < 10; i++) {
            assert(!moxi_app_frame(width, tall, top, 0.f, 0.f));
            assert(fabsf(content_extent - stable) < 0.01f);
        }
    }
#endif
    assert(!moxi_app_frame(width, 420.f, top, bottom, 0.f));
#if MOXI_TEST_SHORT_HOSTED_VIEW
    {
        const float short_phone = 420.f;
        float stable = content_extent;
        assert_extent_matches_host_viewport(short_phone);
        for (int i = 0; i < 5; i++) {
            assert(!moxi_app_frame(width, short_phone, top, bottom, 0.f));
            assert(fabsf(content_extent - stable) < 0.01f);
        }
    }
    assert(!moxi_app_frame(844.f, 390.f, 0.f, 21.f, 0.f));
    assert_extent_matches_host_viewport(390.f);
#endif
}
#endif

#if MOXI_TEST_SPRING
static void near(float a, float b) { assert(fabsf(a-b) < 0.0001f); }
#endif

int main(void) {
    moxi_app_reset();
#if MOXI_TEST_FORM
    assert(!frame(0) && field_id && submit_id && !strcmp(value_text, "Submissions: 0"));
    expected_field_text = "Zoë 🌊";
    moxi_app_text_input(field_id, expected_field_text);
    frame(0);
    moxi_app_input(MOXI_APP_ACTION, submit_id, 0, 0);
    frame(0);
    assert(!strcmp(value_text, "Submitted: Zoë 🌊 (1)"));
    expected_field_text = "";
    moxi_app_text_input(field_id, expected_field_text);
    frame(0);
    assert(!strcmp(value_text, "Submitted: Zoë 🌊 (1)"));
    moxi_app_input(MOXI_APP_ACTION, submit_id, 0, 0);
    frame(0);
    assert(!strcmp(value_text, "Submissions: 2"));
    puts("Portable authored Form C ABI tests passed");
#elif MOXI_TEST_THEME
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
#elif MOXI_TEST_HOSTED_INPUT
    assert(!frame(0));
#if MOXI_TEST_INTERACTION
    assert(controls >= 2);
    moxi_app_input(MOXI_APP_ACTION, 2, 0, 0);
    frame(0);
    assert(strstr(value_text, "Focused stable key") != NULL);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 11, 48.0f, 360.0f);
    moxi_app_input(MOXI_HOST_TOUCH_END, 11, 48.0f, 360.0f);
    frame(0);
#elif MOXI_TEST_WX_STYLE
    assert(controls >= 4);
    moxi_app_input(MOXI_APP_ACTION, 132, 0, 0);
    frame(0);
    assert(strstr(wx_combo_label, "(open)") != NULL);
    moxi_app_input(MOXI_APP_SEMANTIC_ACTION, 132, (float)MOXI_HOST_ACTION_SELECT, 0);
    frame(0);
    assert(strstr(wx_combo_label, "Theme option 1") != NULL);
    /* UIKit scrolls content coordinates; the canvas is below the viewport. */
    assert(!moxi_app_frame(402.f, 812.f, 0.f, 34.f, 0.f));
    assert(wx_canvas_y > 812.f && wx_canvas_width > 0.f && wx_canvas_height > 0.f);
    {
        float local_x = wx_canvas_width * .25f;
        float local_y = wx_canvas_height * .4f;
        float x = wx_canvas_x + local_x;
        float y = wx_canvas_y + local_y;
        char before[sizeof wx_canvas_label];
        strcpy(before, wx_canvas_label);
        moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 31, x, y);
        moxi_app_input(MOXI_HOST_TOUCH_END, 31, x, y);
        assert(!moxi_app_frame(402.f, 812.f, 0.f, 34.f, 0.f));
        assert(strcmp(before, wx_canvas_label));
        assert(fabsf(wx_canvas_dot_x - wx_canvas_x - local_x) < .01f);
        assert(fabsf(wx_canvas_dot_y - wx_canvas_y - local_y) < .01f);
        moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 32, x, y);
        moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 32, x + 40.f, y);
        moxi_app_input(MOXI_HOST_TOUCH_END, 32, x + 40.f, y);
        assert(!moxi_app_frame(402.f, 812.f, 0.f, 34.f, 0.f));
        assert(fabsf(wx_canvas_dot_x - wx_canvas_x - local_x - 40.f) < .01f);
        assert(fabsf(wx_canvas_dot_y - wx_canvas_y - local_y) < .01f);
    }
#elif MOXI_TEST_WORKSPACE_INPUT
    assert(add_group_id > 0 && close_first_group_id > 0 && content_extent > 0);
    assert(content_extent > 874.f + 1.f);
    {
        const float bottom_inset = 34.f;
        float before_extent = content_extent;
        float before_bottom = last_control_bottom;
        moxi_app_input(MOXI_APP_ACTION, add_group_id, 0, 0);
        frame(0);
        assert(saw_new_group);
        assert(content_extent > before_extent + 1.f);
        assert(last_control_bottom > before_bottom + 1.f);
        assert(content_extent + 0.5f >= last_control_bottom + bottom_inset);
        float grown = content_extent;
        assert_hosted_extent_stable(5);
        assert(fabsf(content_extent - grown) < 0.01f);
        moxi_app_input(MOXI_APP_ACTION, close_first_group_id, 0, 0);
        frame(0);
        assert(content_extent < grown - 1.f);
        float shrunk = content_extent;
        selected = 1;
        moxi_app_reset();
        frame(0);
        float fresh_extent = content_extent;
        selected = 0;
        frame(0);
        assert(fabsf(content_extent - shrunk) < 0.01f);
        selected = 1;
        frame(0);
        assert(fabsf(content_extent - fresh_extent) < 0.01f);
        assert(fabsf(grown - fresh_extent) > 1.f);
    }
    assert(!moxi_app_frame(402.f, 420.f, 62.f, 34.f, 0.f));
    {
        float short_stable = content_extent;
        assert(short_stable > 420.f + 1.f);
        assert_hosted_extent_stable(5);
    }
#endif
    puts("Portable hosted input C ABI tests passed");
#elif MOXI_TEST_HOSTED_AUTHORING
    assert(!frame(0));
    assert(controls >= 2 && texts > 0);
#if MOXI_TEST_SHARED
    int32_t left_field = emitted_id(EMITTED_FIELD, "Shared title", 0);
    int32_t right_field = emitted_id(EMITTED_FIELD, "Shared title", 1);
    int32_t left_status = emitted_id(EMITTED_LABEL, "Saved: Shared title | Status: Clean", 0);
    int32_t right_status = emitted_id(EMITTED_LABEL, "Saved: Shared title | Status: Clean", 1);
    int32_t left_apply = emitted_id(EMITTED_BUTTON, "Apply", 0);
    int32_t right_apply = emitted_id(EMITTED_BUTTON, "Apply", 1);
    int32_t left_revert = emitted_id(EMITTED_BUTTON, "Revert", 0);
    int32_t right_revert = emitted_id(EMITTED_BUTTON, "Revert", 1);
    assert(left_field != right_field && left_status != right_status);
    assert(left_apply != right_apply && left_revert != right_revert);

    moxi_app_text_input(left_field, "Left draft Ω");
    assert(!frame(0));
    assert_emitted(EMITTED_FIELD, left_field, "Left draft Ω");
    assert_emitted(EMITTED_FIELD, right_field, "Shared title");
    assert_emitted(EMITTED_LABEL, left_status, "Saved: Shared title | Status: Dirty");
    assert_emitted(EMITTED_LABEL, right_status, "Saved: Shared title | Status: Clean");
    moxi_app_input(MOXI_APP_ACTION, left_apply, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_FIELD, right_field, "Shared title");
    assert_emitted(EMITTED_LABEL, left_status, "Saved: Left draft Ω | Status: Clean");
    assert_emitted(EMITTED_LABEL, right_status, "Saved: Left draft Ω | Status: Dirty");
    moxi_app_input(MOXI_APP_ACTION, right_revert, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_FIELD, right_field, "Left draft Ω");
    assert_emitted(EMITTED_LABEL, right_status, "Saved: Left draft Ω | Status: Clean");

    moxi_app_text_input(right_field, "Right draft 🙂");
    assert(!frame(0));
    assert_emitted(EMITTED_FIELD, left_field, "Left draft Ω");
    assert_emitted(EMITTED_FIELD, right_field, "Right draft 🙂");
    assert_emitted(EMITTED_LABEL, left_status, "Saved: Left draft Ω | Status: Clean");
    assert_emitted(EMITTED_LABEL, right_status, "Saved: Left draft Ω | Status: Dirty");
    moxi_app_input(MOXI_APP_ACTION, right_apply, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, left_status, "Saved: Right draft 🙂 | Status: Dirty");
    assert_emitted(EMITTED_LABEL, right_status, "Saved: Right draft 🙂 | Status: Clean");
    moxi_app_input(MOXI_APP_ACTION, left_revert, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_FIELD, left_field, "Right draft 🙂");
    assert_emitted(EMITTED_LABEL, left_status, "Saved: Right draft 🙂 | Status: Clean");

    selected = 1;
    moxi_app_reset();
    assert(!frame(0));
    assert_emitted(EMITTED_FIELD, left_field, "Shared title");
    assert_emitted(EMITTED_FIELD, right_field, "Shared title");
    selected = 0;
    assert(!frame(0));
    assert_emitted(EMITTED_FIELD, left_field, "Right draft 🙂");
    assert_emitted(EMITTED_FIELD, right_field, "Right draft 🙂");
    moxi_app_reset();
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, left_status, "Saved: Shared title | Status: Clean");
    assert_emitted(EMITTED_LABEL, right_status, "Saved: Shared title | Status: Clean");
#else
    for (int i = 0; i < 5; i++) moxi_app_input(MOXI_APP_ACTION, -1, 0, 0);
    frame(0);
#endif
    puts("Portable hosted authoring C ABI tests passed");
#elif MOXI_TEST_HOSTED_CATALOG
#if MOXI_TEST_ANIMATION
    animation_rebuilt_frames = -1;
    assert(frame(0));
    assert(animation_rebuilt_frames == 0);
    assert(frame(1.f / 60.f));
    assert(animation_rebuilt_frames == 1);
    assert(controls >= 1);
    selected = 1;
    moxi_app_reset();
    animation_rebuilt_frames = -1;
    assert(frame(0));
    assert(animation_rebuilt_frames == 0);
    assert(frame(1.f / 60.f));
    assert(animation_rebuilt_frames == 1);
    selected = 0;
#elif MOXI_TEST_FRACTAL
    (void)frame(0);
    assert(frame(1.f / 60.f));
    assert(controls >= 2);
    assert(scene_bitmaps >= 1 || texts >= 1);
#else
    assert(frame(0) == 0);
    exercise_hosted_layout_viewport();
#if MOXI_TEST_HOSTED_SCENE
    assert(scene_bitmaps >= 1 || lines >= 1);
#else
    assert(texts > 0 || controls > 0);
#endif
#endif
#if MOXI_TEST_AUTHORING_COUNTER
    assert(!frame(0));
    int32_t increment = emitted_id(EMITTED_BUTTON, "Increment", 0);
    int32_t count = emitted_id(EMITTED_LABEL, "Count: 0", 0);
    moxi_app_input(MOXI_APP_ACTION, increment, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 1");
    moxi_app_input(MOXI_APP_ACTION, increment, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 2");
    moxi_app_input(MOXI_APP_ACTION, -1, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 2");
    selected = 1;
    moxi_app_reset();
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 0");
    selected = 0;
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 2");
    moxi_app_reset();
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 0");
#elif MOXI_TEST_ALIGNMENT
    assert(!frame(0));
    int32_t start = emitted_id(EMITTED_BUTTON, "Start", 0);
    int32_t center = emitted_id(EMITTED_BUTTON, "Selected", 0);
    int32_t end = emitted_id(EMITTED_BUTTON, "End", 0);
    moxi_app_input(MOXI_APP_ACTION, start, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_BUTTON, start, "Selected");
    assert_emitted(EMITTED_BUTTON, center, "Center");
    assert_emitted(EMITTED_BUTTON, end, "End");
    moxi_app_input(MOXI_APP_ACTION, end, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_BUTTON, start, "Start");
    assert_emitted(EMITTED_BUTTON, center, "Center");
    assert_emitted(EMITTED_BUTTON, end, "Selected");
    moxi_app_input(MOXI_APP_ACTION, center, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_BUTTON, start, "Start");
    assert_emitted(EMITTED_BUTTON, center, "Selected");
    assert_emitted(EMITTED_BUTTON, end, "End");
#elif MOXI_TEST_ROW
    assert(!frame(0));
    int32_t previous = emitted_id(EMITTED_BUTTON, "Previous", 0);
    int32_t next = emitted_id(EMITTED_BUTTON, "Next", 0);
    moxi_app_input(MOXI_APP_ACTION, next, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_BUTTON, previous, "Previous");
    assert_emitted(EMITTED_BUTTON, next, "Selected");
    moxi_app_input(MOXI_APP_ACTION, previous, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_BUTTON, previous, "Selected");
    assert_emitted(EMITTED_BUTTON, next, "Next");
#elif MOXI_TEST_NESTED
    assert(!frame(0));
    int32_t first = emitted_id(EMITTED_BUTTON, "One", 0);
    int32_t second = emitted_id(EMITTED_BUTTON, "Two", 0);
    int32_t field = emitted_id(EMITTED_FIELD, "Nested", 0);
    moxi_app_input(MOXI_APP_ACTION, first, 0, 0);
    moxi_app_text_input(field, "iOS nested Ω");
    assert(!frame(0));
    assert_emitted(EMITTED_BUTTON, first, "Selected");
    assert_emitted(EMITTED_BUTTON, second, "Two");
    assert_emitted(EMITTED_FIELD, field, "iOS nested Ω");
    moxi_app_input(MOXI_APP_ACTION, second, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_BUTTON, first, "One");
    assert_emitted(EMITTED_BUTTON, second, "Selected");
    assert_emitted(EMITTED_FIELD, field, "iOS nested Ω");
#elif MOXI_TEST_COMPOSED
    assert(!frame(0));
    int32_t increment = emitted_id(EMITTED_BUTTON, "Increment", 0);
    int32_t count = emitted_id(EMITTED_LABEL, "Count: 0", 0);
    moxi_app_input(MOXI_APP_ACTION, increment, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 1");
    moxi_app_input(MOXI_APP_ACTION, increment, 0, 0);
    assert(!frame(0));
    assert_emitted(EMITTED_LABEL, count, "Count: 2");
#elif MOXI_TEST_HOSTED_SCENE
    assert(texts >= 1 || scene_bitmaps == 1);
#endif
#if MOXI_TEST_PLOT_SVG
    assert(frame(0) == 0);
    moxi_app_input(MOXI_APP_ACTION, 55, 0, 0);
    assert(moxi_host_test_file_export_offer_count() == 1);
    assert(moxi_host_file_export_status() == MOXI_FILE_EXPORT_SAVED);
    char svg_capture[1 << 16];
    int svg_len = moxi_host_test_last_file_export(svg_capture, (int32_t)sizeof svg_capture);
    assert(svg_len > 500 && !strncmp(svg_capture, "<svg", 4));
    frame(0);
    moxi_host_ack_file_export();
    moxi_host_test_cancel_next_file_export();
    moxi_app_input(MOXI_APP_ACTION, 55, 0, 0);
    assert(moxi_host_file_export_status() == MOXI_FILE_EXPORT_CANCELLED);
    frame(0);
    moxi_host_ack_file_export();
#endif
#if MOXI_TEST_CORETEXT
    assert(strstr(value_text, "CoreText glyphs:") != NULL);
    assert(strstr(value_text, "Portable") == NULL);
#elif MOXI_TEST_HARFBUZZ
    assert(strstr(value_text, "HarfBuzz glyphs:") != NULL ||
           strstr(value_text, "HarfBuzz unavailable") != NULL);
    assert(strstr(value_text, "Portable") == NULL);
#endif
    puts("Portable hosted catalog C ABI tests passed");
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
