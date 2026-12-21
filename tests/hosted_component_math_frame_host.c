/* Host + math paint counters for hosted formula frame tests. */
#include <assert.h>
#include <stdint.h>
#include <string.h>

static int clips;
static int scene_bitmaps;
static int math_flushes;

void moxi_host_begin(uint32_t color) {
    (void)color;
    clips = 0;
    scene_bitmaps = 0;
}
void moxi_host_set_canvas_captures_pan(int32_t enabled) { (void)enabled; }
void moxi_host_set_content_extent(float width, float height) {
    (void)width;
    (void)height;
}
void moxi_host_end(void) { assert(clips == 0); }
void moxi_host_clip(float x, float y, float w, float h, float radius) {
    (void)x;
    (void)y;
    assert(w > 0 && h > 0 && radius >= 0);
    clips++;
}
void moxi_host_pop_clip(void) { assert(clips > 0); clips--; }
void moxi_host_rect(float x, float y, float w, float h, float r, uint32_t color) {
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)r;
    (void)color;
}
void moxi_host_line(float x1, float y1, float x2, float y2, float w, uint32_t c) {
    (void)x1;
    (void)y1;
    (void)x2;
    (void)y2;
    (void)w;
    (void)c;
}
void moxi_host_bitmap(const uint8_t *pixels, int32_t byte_count, int32_t pixel_width,
                      int32_t pixel_height, float x, float y, float width, float height,
                      float opacity) {
    (void)pixels;
    (void)byte_count;
    (void)pixel_width;
    (void)pixel_height;
    (void)x;
    (void)y;
    (void)width;
    (void)height;
    (void)opacity;
    scene_bitmaps++;
}
void moxi_host_text(int32_t id, float x, float y, float w, float h, const char *value,
                    float size, int32_t weight, int32_t font, int32_t align, uint32_t color) {
    (void)id;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)value;
    (void)size;
    (void)weight;
    (void)font;
    (void)align;
    (void)color;
}
void moxi_host_control(int32_t kind, int32_t id, float x, float y, float w, float h,
                       const char *label, const char *glyph, int32_t style, uint32_t mask,
                       uint32_t color, float radius) {
    (void)kind;
    (void)id;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)label;
    (void)glyph;
    (void)style;
    (void)mask;
    (void)color;
    (void)radius;
}
void moxi_host_control_state(int32_t id, int32_t enabled, int32_t checked) {
    (void)id;
    (void)enabled;
    (void)checked;
}
void moxi_host_text_field(int32_t id, float x, float y, float w, float h, const char *value,
                          const char *hint, const char *accessibility, float size, uint32_t fill,
                          uint32_t color, uint32_t border, float radius, int32_t multiline) {
    (void)id;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)value;
    (void)hint;
    (void)accessibility;
    (void)size;
    (void)fill;
    (void)color;
    (void)border;
    (void)radius;
    (void)multiline;
}
void moxi_host_begin_accessibility(void) {}
void moxi_host_set_accessibility_node(
    int index, int identifier, int parent_id, int role, const char *label, const char *value,
    const char *hint, float x, float y, float width, float height, int enabled, int focused,
    int selected, int checked, int expanded, int has_value_range, float value_min,
    float value_max, float value_now, int actions) {
    (void)index;
    (void)identifier;
    (void)parent_id;
    (void)role;
    (void)label;
    (void)value;
    (void)hint;
    (void)x;
    (void)y;
    (void)width;
    (void)height;
    (void)enabled;
    (void)focused;
    (void)selected;
    (void)checked;
    (void)expanded;
    (void)has_value_range;
    (void)value_min;
    (void)value_max;
    (void)value_now;
    (void)actions;
}
void moxi_host_end_accessibility(void) {}

void moxi_host_slider(int32_t id, float x, float y, float w, float h, const char *label,
                      float value, uint32_t accent, uint32_t track) {
    (void)id;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)label;
    (void)value;
    (void)accent;
    (void)track;
}
void moxi_host_switch(int32_t id, float x, float y, float w, float h, const char *label,
                      int32_t checked, uint32_t color, uint32_t accent) {
    (void)id;
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)label;
    (void)checked;
    (void)color;
    (void)accent;
}
void moxi_host_path_begin(float x, float y) { (void)x; (void)y; }
void moxi_host_path_move(float x, float y) { (void)x; (void)y; }
void moxi_host_path_line(float x, float y) { (void)x; (void)y; }
void moxi_host_path_quad(float cx, float cy, float x, float y) {
    (void)cx;
    (void)cy;
    (void)x;
    (void)y;
}
void moxi_host_path_cubic(float c1x, float c1y, float c2x, float c2y, float x, float y) {
    (void)c1x;
    (void)c1y;
    (void)c2x;
    (void)c2y;
    (void)x;
    (void)y;
}
void moxi_host_path_close(void) {}
void moxi_host_path_paint(uint32_t fill, float width, uint32_t stroke) {
    (void)fill;
    (void)width;
    (void)stroke;
}
void moxi_host_linear_gradient(float x1, float y1, float x2, float y2, uint32_t start,
                               uint32_t end) {
    (void)x1;
    (void)y1;
    (void)x2;
    (void)y2;
    (void)start;
    (void)end;
}
void moxi_host_stroke_rounded_rect(float x, float y, float w, float h, float r, float width,
                                   uint32_t color) {
    (void)x;
    (void)y;
    (void)w;
    (void)h;
    (void)r;
    (void)width;
    (void)color;
}

void moxi_host_math_flush(void) { math_flushes++; }

int32_t moxi_host_math_test_flush_count(void) { return (int32_t)math_flushes; }
int32_t moxi_host_math_test_scene_bitmap_count(void) { return (int32_t)scene_bitmaps; }
void moxi_host_math_test_reset_counters(void) {
    math_flushes = 0;
    scene_bitmaps = 0;
}