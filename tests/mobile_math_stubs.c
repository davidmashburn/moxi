/* Weak stubs for formula-editor ABI smokes when iOS math native is not linked. */
#include <stdint.h>

void moxi_host_math_flush(void) {}

static int math_open;

int32_t moxi_math_font_is_open(void) { return math_open ? 1 : 0; }

int32_t moxi_math_font_open(const char *path) {
    (void)path;
    if (math_open) return 0;
    math_open = 1;
    return 1;
}
void moxi_math_font_close(void) { math_open = 0; }

float moxi_math_constant(int32_t index, float size) {
    (void)index;
    (void)size;
    return 0.f;
}
int32_t moxi_math_glyph(int32_t codepoint) {
    (void)codepoint;
    return 1;
}
float moxi_math_metric(int32_t glyph, float size, int32_t metric) {
    (void)glyph;
    (void)size;
    (void)metric;
    return 0.f;
}
int32_t moxi_math_shape(const char *text) {
    (void)text;
    return 0;
}
float moxi_math_shaped(int32_t index, int32_t field, float size) {
    (void)index;
    (void)field;
    (void)size;
    return 0.f;
}
int32_t moxi_math_stretch(int32_t glyph, float size, float target) {
    (void)glyph;
    (void)size;
    (void)target;
    return 0;
}
float moxi_math_piece(int32_t index, int32_t field) {
    (void)index;
    (void)field;
    return 0.f;
}

void moxi_math_scene_begin(float x, float y, float w, float h, float ox, float oy, float scale) {
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)ox;
    (void)oy;
    (void)scale;
}
void moxi_math_scene_region(float x, float y, float w, float h, float ox, float oy, float scale,
                            int32_t opaque) {
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)ox;
    (void)oy;
    (void)scale;
    (void)opaque;
}
void moxi_math_scene_item(int32_t kind, int32_t glyph, float x, float y, float w, float h,
                          int32_t tone) {
    (void)kind;
    (void)glyph;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)tone;
}
void moxi_math_semantic(const char *label, const char *value, float x, float y, float w, float h) {
    (void)label;
    (void)value;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
}
void moxi_math_composition(const char *text, float x, float y) {
    (void)text;
    (void)x;
    (void)y;
}
void moxi_math_scene_end(void) {}

void moxi_math_keymap_begin(void) {}
void moxi_math_keymap_add(int32_t key, int32_t mods) {
    (void)key;
    (void)mods;
}
void moxi_math_source_click(float x, float y) {
    (void)x;
    (void)y;
}
void moxi_math_track_source_selection(int32_t active) { (void)active; }
int32_t moxi_math_source_endpoint(const char *source, int32_t end) {
    (void)source;
    (void)end;
    return -1;
}
void moxi_math_discard_addressed_input(void) {}
void moxi_math_input_state(const char *text, int32_t start, int32_t end, int32_t focused, float x,
                           float y, float w, float h) {
    (void)text;
    (void)start;
    (void)end;
    (void)focused;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
}
int32_t moxi_math_input_poll(void) { return 0; }
int32_t moxi_math_input_field(int32_t field) {
    (void)field;
    return 0;
}
int32_t moxi_math_input_length(void) { return 0; }
int32_t moxi_math_input_codepoint(int32_t index) {
    (void)index;
    return -1;
}
void moxi_math_clipboard(const char *text, const char *type, const char *fragment) {
    (void)text;
    (void)type;
    (void)fragment;
}
int32_t moxi_math_paste_begin(const char *type, const char *prefix, int32_t limit) {
    (void)type;
    (void)prefix;
    (void)limit;
    return 0;
}
int32_t moxi_math_paste_codepoint(int32_t index) {
    (void)index;
    return -1;
}
int32_t moxi_math_capture(const char *path) {
    (void)path;
    return 0;
}