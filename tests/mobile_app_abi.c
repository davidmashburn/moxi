/* Link separately to each Mojo app object. This presenter records commands;
 * it intentionally knows app policies only in these test assertions. */
#include "../native/hosts/moxi_app.h"
#include <assert.h>
#include <math.h>
#include <stdalign.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef MOXI_TEST_VECTOR_EDITOR
#define MOXI_TEST_VECTOR_EDITOR 0
#endif
#if MOXI_TEST_VECTOR_EDITOR
#include <time.h>
#include "../native/hosts/moxi_ink_input.h"
extern void moxi_app_ink_input(const MoxiInkSample *sample);
#include "vector_shortcuts.h"
static uint32_t ink_keys;
static int gold_shapes, path_closures, cubic_count;
static uint32_t well_color;
static float cubic_handle_x;
static int shortcut_count;
int32_t moxi_host_needs_shortcuts(void) { return !shortcut_count; }
void moxi_host_shortcut(int32_t id, int32_t key, int32_t mods, const char *title) {
    assert(id == ++shortcut_count && id < MOXI_INK_COMMAND_COUNT);
    assert(moxi_ink_command_resolve(key, mods) == id && title && *title);
}
void moxi_host_enable_shortcuts(uint32_t enabled) {
    assert(shortcut_count == MOXI_INK_COMMAND_COUNT - 1);
    assert((enabled & ~MOXI_INK_COMMAND_ALL) == 0);
    ink_keys = enabled;
}
void moxi_host_enable_ink(int32_t enabled) { assert(enabled == 1); }
void moxi_host_set_ink_high_frame_rate(int32_t enabled) { assert(enabled == 1); }
static int cache_enabled;
static uint64_t cache_position, cache_limit, cache_generation;
int64_t moxi_host_begin_ink_layer(uint64_t epoch, uint64_t count) {
    if (cache_enabled) {
        if (cache_generation != epoch || cache_position > count) cache_position = 0;
        cache_generation = epoch;
        cache_limit = count;
        return (int64_t)cache_position;
    }
    assert(epoch > 0);
    return -1;
}
int32_t moxi_host_end_ink_layer(uint64_t completed) {
    assert(cache_enabled && completed >= cache_position && completed <= cache_limit);
    cache_position = completed;
    return 1;
}
#ifndef moxi_host_begin_ink_layer
/* The minimal host always exercises the three-image fallback. */
int64_t moxi_host_begin_split_ink_layer(uint64_t epoch, uint64_t count) {
    assert(epoch && count);
    return -1;
}
int32_t moxi_host_end_split_ink_layer(uint64_t completed) {
    (void)completed;
    assert(0);
    return 0;
}
#endif
static int in_group, groups;
#ifndef moxi_host_begin_ink_layer
static uint64_t active_generation, active_committed, active_limit;
static int fail_publish, auxiliary_group;
int64_t moxi_host_begin_upper_ink_layer(uint64_t epoch, uint64_t count) {
    assert(epoch && count && !in_group);
    return -1; /* No third image. Verify the direct fallback. */
}
int32_t moxi_host_end_upper_ink_layer(uint64_t completed) {
    (void)completed;
    assert(0);
    return 0;
}
int32_t moxi_host_relabel_ink_layer(int32_t image, uint64_t epoch, uint64_t expected, uint64_t logical) {
    assert(image == 0 || image == 1);
    uint64_t *position = image ? &active_committed : &cache_position;
    if ((image ? active_generation : cache_generation) != epoch || *position != expected ||
            !logical || logical > expected) return 0;
    *position = logical;
    return 1;
}

int64_t moxi_host_begin_active_ink_layer(uint64_t epoch, uint64_t count) {
    auxiliary_group = in_group;
    if (!cache_enabled) return -1;
    if (epoch != active_generation || count < active_committed) active_committed = 0;
    active_generation = epoch;
    active_limit = count;
    return (int64_t)active_committed;
}
int32_t moxi_host_end_active_ink_layer(uint64_t completed) {
    assert(in_group == auxiliary_group && cache_enabled && completed >= active_committed && completed <= active_limit);
    if (fail_publish) { active_committed = 0; return 0; }
    active_committed = completed;
    return 1;
}
#endif
void moxi_host_begin_ink_opacity(int32_t percent) {
    assert(!in_group && (percent == 50 || percent == 25));
    in_group = 1;
    ++groups;
}
void moxi_host_begin_ink_group(int32_t percent, int32_t mode) {
    assert(mode == 0);
    moxi_host_begin_ink_opacity(percent);
}
void moxi_host_end_ink_opacity(void) { assert(in_group); in_group = 0; }
static int32_t png_width, png_height, png_row, png_open, png_wait, png_submitted, png_cancelled;
int32_t moxi_host_png_begin(int32_t width, int32_t height) {
    assert(!png_open && width > 0 && height > 0);
    png_width = width; png_height = height;
    png_row = 0; png_submitted = 0; png_wait = 1;
    return 1;
}
int32_t moxi_host_png_margin(void) { return 3; }
int32_t moxi_host_png_acquire(int32_t row) {
    assert(!png_open && row == png_row && row < png_height);
    if (png_wait) return 0;
    png_open = 1;
    return png_height - row > 256 ? 256 : png_height - row;
}
int32_t moxi_host_png_submit(void) {
    assert(png_open && !in_group);
    png_open = 0;
    png_row += png_height - png_row > 256 ? 256 : png_height - png_row;
    ++png_submitted;
    return 1;
}
void moxi_host_png_cancel(void) {
    assert(!png_open);
    ++png_cancelled;
}
static char streamed_svg[65536];
static int32_t streamed_size, svg_staging, svg_blocked, svg_cancelled;
static int32_t stream_format, stream_short, stream_reject, stream_failed;
static int svg_pause_after_write, svg_ready_calls;
int32_t moxi_host_svg_begin(int32_t editable) {
    return moxi_host_document_begin(editable ? MOXI_DOCUMENT_EDITABLE_SVG : MOXI_DOCUMENT_SVG);
}

int32_t moxi_host_document_begin(int32_t format) {
    assert(format >= MOXI_DOCUMENT_SVG && format <= MOXI_DOCUMENT_OPENRASTER);
    stream_format = format;
    assert(!svg_staging);
    streamed_size = 0;
    svg_staging = 1;
    return 1;
}
int32_t moxi_host_svg_ready(void) {
    ++svg_ready_calls;
    return !svg_blocked && !(svg_pause_after_write && streamed_size);
}
intptr_t moxi_svg_sink_write(intptr_t context, const uint8_t *bytes, intptr_t count) {
    assert(context == 0 && svg_staging && count > 0);
    assert(count <= (stream_format == MOXI_DOCUMENT_OPENRASTER ? 65536 : 4096));
    if (stream_reject && streamed_size) return -1;
    if (stream_short && count > 7) count = 7;
    if ((size_t)streamed_size + (size_t)count > sizeof streamed_svg) return -1;
    memcpy(streamed_svg+streamed_size, bytes, (size_t)count);
    streamed_size += (int32_t)count;
    return count;
}
void moxi_host_svg_finish(int32_t result) {
    assert(svg_staging);
    svg_staging = 0;
    if (result == MOXI_FILE_EXPORT_SAVED) {
        int ora = stream_format == MOXI_DOCUMENT_OPENRASTER;
        assert(moxi_host_offer_file_export(ora ? "Drawing.ora" : "Drawing.svg",
            ora ? "image/openraster" : "image/svg+xml", streamed_svg, streamed_size) == 0);
    } else if (result == MOXI_FILE_EXPORT_CANCELLED) {
        svg_cancelled++;
    } else {
        assert(result == MOXI_FILE_EXPORT_FAILED);
        stream_failed++;
    }
}
static intptr_t import_cursor;
static int32_t import_request = -1;
void moxi_host_drawings(int32_t importing) { import_request = importing; }
intptr_t moxi_host_drawing_read(intptr_t context, void *bytes, intptr_t capacity) {
    assert(context == 42 && capacity > 0);
    intptr_t remaining = streamed_size-import_cursor;
    intptr_t size = remaining < capacity ? remaining : capacity;
    if (size > 19) size = 19;
    memcpy(bytes, streamed_svg+import_cursor, (size_t)size);
    import_cursor += size;
    return size;
}
static unsigned ink_points;
static float first_ink_x, first_ink_y, first_ink_width;
static uint8_t ink_journal[32][32768];
static int32_t ink_lengths[32], ink_records, ink_cursor, ink_status;
static int32_t reject_copy_record = -1;
#include "../native/hosts/moxi_ink_quota.h"
static int64_t ink_room = INT64_MAX;
static char ink_notice[160], ink_capacity[96], ink_counts[96];
static MoxiInkAdmission ink_admission = MIQ_ACCEPTED;
static int32_t ink_expected_payload, ink_expected_header;
int64_t moxi_host_recovery_remaining(void) { return ink_room; }
int32_t moxi_host_recovery_admit(int32_t bytes, int32_t header) {
    assert(bytes > 0 && (header == 0 || header == 32));
    if (ink_admission != MIQ_ACCEPTED) return ink_admission;
    if (ink_room < (int64_t)bytes + 24 + (header ? 56 : 0)) return MIQ_LIMIT;
    ink_expected_payload = bytes;
    ink_expected_header = header;
    return MIQ_ACCEPTED;
}
void moxi_host_open_library(int64_t limit, int32_t restore, int32_t create) {
    assert(limit == 128 * 1024 * 1024 && restore && create);
}
/* A dense scene without enlarging the ABI recorder's fixed journal. */
static int surround_path;
static int replay_index(void) {
    if (!surround_path || ink_cursor < 2) return ink_cursor;
    return ink_cursor == 502 ? 3 : 2;
}
int32_t moxi_host_recovery_next(void) {
    return ink_cursor < ink_records ? ink_lengths[replay_index()] : ink_status;
}
int32_t moxi_host_recovery_read(void *bytes, int32_t size) {
    assert(ink_cursor < ink_records && size == ink_lengths[replay_index()]);
    memcpy(bytes, ink_journal[replay_index()], (size_t)size);
    ++ink_cursor;
    return 1;
}
int32_t moxi_host_recovery_write(const void *bytes, int32_t size) {
    assert(ink_records < 32 && size > 0 && (size_t)size <= sizeof ink_journal[0]);
    if (ink_expected_header) {
        assert(size == 32);
        ink_expected_header = 0;
    } else if (ink_expected_payload) {
        assert(size == ink_expected_payload);
        ink_expected_payload = 0;
    }
    ink_lengths[ink_records] = size;
    memcpy(ink_journal[ink_records++], bytes, (size_t)size);
    ink_cursor = ink_records;
    return 1;
}
int32_t moxi_host_drawing_write(intptr_t context, const void *bytes, int32_t count) {
    assert(context == 42);
    if (ink_records == reject_copy_record) return 0;
    return moxi_host_recovery_write(bytes, count);
}
#endif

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
#if MOXI_TEST_COUNTER || MOXI_TEST_SPRING
static float action_bottom, screen_extent, previous_bottom;
#if MOXI_TEST_COUNTER
static float expected_value_height = 84;
#endif
#endif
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

#if MOXI_TEST_VECTOR_EDITOR
enum { FIRST_BRUSH_KEY = 26, LAST_BRUSH_KEY = 31, BRUSH_BYTES = 34 };
static uint8_t saved_brush[BRUSH_BYTES];
static int brush_reads, brush_writes;
#endif

int32_t moxi_host_preference_read(int32_t key, uint8_t *data, int32_t limit) {
#if MOXI_TEST_VECTOR_EDITOR
    if (key >= FIRST_BRUSH_KEY && key <= LAST_BRUSH_KEY) {
        ++brush_reads;
        if (key != FIRST_BRUSH_KEY) return -1; // Five slots unavailable.
        if (!brush_writes) return 0;
        assert(limit >= BRUSH_BYTES);
        memcpy(data, saved_brush, BRUSH_BYTES);
        return BRUSH_BYTES;
    }
#endif
    (void)key; (void)data; (void)limit;
    return -1;
}
int32_t moxi_host_preference_write(int32_t key, const uint8_t *data, int32_t size) {
#if MOXI_TEST_VECTOR_EDITOR
    if (key >= FIRST_BRUSH_KEY && key <= LAST_BRUSH_KEY) {
        assert(key == FIRST_BRUSH_KEY && size == BRUSH_BYTES);
        ++brush_writes;
        memcpy(saved_brush, data, BRUSH_BYTES);
        return 1;
    }
#endif
    (void)key; (void)data; (void)size;
    return 0;
}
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
#elif MOXI_TEST_VECTOR_EDITOR
    assert((color & 255) == 255);
    ink_points = gold_shapes = path_closures = cubic_count = 0;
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
#if MOXI_TEST_COUNTER || MOXI_TEST_SPRING
    action_bottom = screen_extent = previous_bottom = 0;
#endif
    controls = texts = clips = wave_circles = lines = scene_bitmaps = 0;
    value_text[0] = 0;
}
void moxi_host_set_canvas_captures_pan(int32_t enabled) { (void)enabled; }
void moxi_host_set_content_extent(float width, float height) {
    (void)width;
#if MOXI_TEST_COUNTER || MOXI_TEST_SPRING
    screen_extent = height;
#endif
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
#if MOXI_TEST_SPRING
    assert(y >= previous_bottom && h >= 80);
    previous_bottom = y + h;
#endif
    stage_x = x; stage_y = y; stage_w = w; stage_h = h;
    clips++;
}
__attribute__((weak)) void moxi_host_push_transform(float a,float b,float c,float d,float tx,float ty) {
    (void)a; (void)b; (void)c; (void)d; (void)tx; (void)ty;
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
#if MOXI_TEST_VECTOR_EDITOR
    if (clips && !ink_points++) {
        first_ink_x = x+w/2; first_ink_y = y+h/2; first_ink_width = w;
    }
#endif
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
#if MOXI_TEST_VECTOR_EDITOR
static int zoom_fields;
static const uint8_t *expected_effect_pixel;
static int expected_fitted_image;
static int expected_speed_tip;
static float expected_tile_extent;
#endif
void moxi_host_bitmap_tile(const uint8_t *pixels, int32_t byte_count,
                           int32_t pixel_width, int32_t pixel_height,
                           float left, float top, float right, float bottom, int32_t replace) {
    (void)replace;
    moxi_host_bitmap(pixels, byte_count, pixel_width, pixel_height,
                     left, top, right-left, bottom-top, 1);
#if MOXI_TEST_VECTOR_EDITOR
    if (expected_effect_pixel) {
        assert(byte_count >= 4 && !memcmp(pixels, expected_effect_pixel, 4));
        expected_effect_pixel = NULL;
    }
    if (expected_fitted_image) {
        // Opaque red next to transparent blue, fitted into a 4 by 6 viewport.
        static const uint8_t row[] = {255,0,0,255, 255,0,0,191, 255,0,0,64, 0,0,255,0};
        assert(pixel_width == 64 && pixel_height == 64 && left == 120 && top == 280);
        for (int y = 0; y < 2; y++) assert(!memcmp(pixels + y * 64 * 4, row, sizeof row));
        expected_fitted_image = 0;
    }
    if (expected_speed_tip) {
        // The first contact is 20 px wide. At 2400 pt/s, Fast Thin
        // leaves a four-pixel pencil line, including after a paused lift.
        assert(pixel_width == 64 && pixel_height == 64 && left == 64 && top == 246);
        for (int row = 0; row < 64; ++row) {
            assert(pixels[(row * 64 + 16) * 4 + 3] == (row >= 24 && row < 44 ? 255 : 0));
            assert(pixels[(row * 64 + 48) * 4 + 3] == (row >= 32 && row < 36 ? 255 : 0));
        }
        expected_speed_tip = 0;
    }
    if (expected_tile_extent) {
        const int step = expected_tile_extent >= 32 ? 1 : (int)(32 / expected_tile_extent);
        const int area = step * step;
        // In the 402 by 662 page fixture, the tile starts at page (0,0).
        const float scale = expected_tile_extent / 64;
        assert(left == 201 * (1 - scale) && top == 118 + 331 * (1 - scale));
        assert(right - left == expected_tile_extent && bottom - top == expected_tile_extent);
        assert(pixel_width == 64 / step && pixel_height == pixel_width);
        assert(byte_count == pixel_width * pixel_height * 4 && !replace);
        // The one placed pixel sits at the corner of a zero-padded tile.
        assert(pixels[3] == (128 + area / 2) / area);
        if (pixels[3]) assert(pixels[0] == 210 && pixels[1] == 20 && pixels[2] == 120);
        for (int i = 7; i < byte_count; i += 4) assert(!pixels[i]);
        expected_tile_extent = 0;
    }
#endif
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
void moxi_host_path_clip(void) { clips++; }
void moxi_host_path_even_odd(void) {}
void moxi_host_path_move(float x, float y) { (void)x; (void)y; }
void moxi_host_path_line(float x, float y) { (void)x; (void)y; }
void moxi_host_path_quad(float cx, float cy, float x, float y) {
    (void)cx; (void)cy; (void)x; (void)y;
}
void moxi_host_path_cubic(float c1x, float c1y, float c2x, float c2y, float x, float y) {
    (void)c1x; (void)c1y; (void)c2x; (void)c2y; (void)x; (void)y;
#if MOXI_TEST_VECTOR_EDITOR
    if (++cubic_count == 1) cubic_handle_x = c1x;
#endif
}
void moxi_host_path_close(void) {
#if MOXI_TEST_VECTOR_EDITOR
    ++path_closures;
#endif
}
void moxi_host_path_gradient_stop(float offset, uint32_t color) { (void)offset; (void)color; }
void moxi_host_path_gradient(float x1, float y1, float x2, float y2, uint32_t a, uint32_t b) {
    assert(isfinite(x1) && isfinite(y1) && isfinite(x2) && isfinite(y2));
    (void)a; (void)b;
}
void moxi_host_path_radial(float x, float y, float ux, float uy, float vx, float vy,
                           uint32_t a, uint32_t b) {
    assert(isfinite(x) && isfinite(y) && isfinite(ux) && isfinite(uy) && isfinite(vx) && isfinite(vy));
    (void)a; (void)b;
}
void moxi_host_path_paint(uint32_t fill, float fill_a, uint32_t stroke, float stroke_w,
                          float stroke_a) {
    (void)fill; (void)fill_a; (void)stroke; (void)stroke_w; (void)stroke_a;
#if MOXI_TEST_VECTOR_EDITOR
    if (fill == 0xE69D23FF && fill_a == 1 && stroke_a == 0) ++gold_shapes;
#endif
}
void moxi_host_text(int32_t id, float x, float y, float w, float h,
                    const char *text, float size, int32_t face, int32_t weight,
                    int32_t align, uint32_t color) {
    assert(id >= 0 && isfinite(x) && isfinite(y) && w > 0 && h > 0 && size > 0);
    assert(text && *text);
#if MOXI_TEST_COUNTER || MOXI_TEST_SPRING
    assert(y >= previous_bottom);
    previous_bottom = y + h;
#endif
    assert(face >= MOXI_APP_FONT_SYSTEM && face <= MOXI_APP_FONT_MONOSPACE);
    assert(weight >= MOXI_APP_WEIGHT_REGULAR && weight <= MOXI_APP_WEIGHT_BOLD);
    assert(align >= MOXI_APP_ALIGN_LEFT && align <= MOXI_APP_ALIGN_RIGHT);
#if MOXI_TEST_VECTOR_EDITOR
    if (id == 1) {
        assert(strlen(text) < sizeof ink_notice);
        strcpy(ink_notice, text);
    } else if (id == 5 && strstr(text, " mark")) {
        assert(strlen(text) < sizeof ink_counts);
        strcpy(ink_counts, text);
    } else if (id == 6 && !strncmp(text, "Journal ", 8)) {
        assert(strlen(text) < sizeof ink_capacity);
        strcpy(ink_capacity, text);
    }
#endif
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
#if MOXI_TEST_COUNTER
        assert(h == expected_value_height && align == MOXI_APP_ALIGN_CENTER);
#else
        assert(h == 84 && align == MOXI_APP_ALIGN_CENTER);
#endif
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
#if MOXI_TEST_VECTOR_EDITOR
    if (id == 1421) ++zoom_fields;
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
#if MOXI_TEST_COUNTER || MOXI_TEST_SPRING
    assert(y >= previous_bottom);
    if (kind == MOXI_APP_CONTROL_SLIDER) previous_bottom = y + h;
    if (y + h > action_bottom) action_bottom = y + h;
#endif
#if MOXI_TEST_VECTOR_EDITOR
    if (*glyph && style == MOXI_APP_STYLE_TOOL) assert(!strncmp(glyph, "tool:", 5));
    if (id == 101) assert(!strcmp(glyph, "tool:undo"));
#endif
#if MOXI_TEST_VECTOR_EDITOR
    if (style == MOXI_APP_STYLE_COLOR_WELL) well_color = fill;
#endif
    assert(style == MOXI_APP_STYLE_PRIMARY || style == MOXI_APP_STYLE_SECONDARY ||
           (MOXI_TEST_VECTOR_EDITOR && (style == MOXI_APP_STYLE_SWATCH || style == MOXI_APP_STYLE_TOOL ||
                                        style == MOXI_APP_STYLE_COLOR_WELL)));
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
        if (!MOXI_TEST_VECTOR_EDITOR && !MOXI_TEST_FORM && !MOXI_TEST_THEME && !MOXI_TEST_RIPPLE && !MOXI_TEST_HOSTED_CATALOG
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

#if MOXI_TEST_VECTOR_EDITOR
static void check_effect_pixel(const uint8_t *rgba, int records) {
    expected_effect_pixel = rgba;
    assert(!frame(0) && scene_bitmaps == 1 && !expected_effect_pixel && ink_records == records);
}

static void check_speed_brush(void) {
    ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 108, 0, 0);  // Layers
    moxi_app_input(MOXI_APP_ACTION, 900, 0, 0);  // + Pixels
    moxi_app_input(MOXI_APP_ACTION, 115, 0, 0);  // Pixel brush
    moxi_app_input(MOXI_APP_ACTION, 920, 0, 0);  // Pencil
    moxi_app_input(MOXI_APP_ACTION, 104, sqrtf(19.f / 255), 0);
    moxi_app_input(MOXI_APP_ACTION, 1070, 0, 0); // Stroke
    moxi_app_input(MOXI_APP_ACTION, 1483, 1, 0); // Fast Thin
    assert(brush_reads == 0 && brush_writes == 0);
    int before = ink_records;
    moxi_app_input(MOXI_APP_ACTION, 1485, 0, 0); // Presets
    assert(!frame(0) && !frame(0) && brush_reads == 6);
    moxi_app_input(MOXI_APP_ACTION, 1492, 0, 0); // Store
    moxi_app_input(MOXI_APP_ACTION, 1486, 0, 0); // Slot 1
    assert(!frame(0) && brush_reads == 7 && brush_writes == 1 && ink_records == before);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && brush_reads == 7 && ink_cursor == before);
    moxi_app_input(MOXI_APP_ACTION, 115, 0, 0);  // Pixel brush
    moxi_app_input(MOXI_APP_ACTION, 1070, 0, 0); // Stroke
    moxi_app_input(MOXI_APP_ACTION, 1485, 0, 0); // Presets
    assert(!frame(0) && brush_reads == 13);
    moxi_app_input(MOXI_APP_ACTION, 1486, 0, 0); // Recall 20 px fast-thin pencil
    moxi_app_input(MOXI_APP_ACTION, 1075, 0, 0); // Done
    assert(!frame(0) && brush_reads == 14 && ink_records == before);
    MoxiInkSample pen = {.pointer_id=42, .sample_id=1, .phase=MOXI_INK_BEGIN,
        .timestamp=1, .x=80, .y=280, .pressure=1, .flags=MOXI_INK_PENCIL};
    moxi_app_ink_input(&pen);
    pen.phase = MOXI_INK_UPDATE;
    for (int i = 1; i <= 2; ++i) {
        ++pen.sample_id;
        pen.x = 80 + 18 * i;
        pen.timestamp = 1 + .0075 * i;
        moxi_app_ink_input(&pen);
    }
    ++pen.sample_id;
    pen.phase = MOXI_INK_END;
    pen.timestamp = 2;
    moxi_app_ink_input(&pen);
    expected_speed_tip = 1;
    assert(!frame(0) && !expected_speed_tip && scene_bitmaps == 1 && ink_records == before + 1);
    ink_cursor = 0;
    moxi_app_reset();
    expected_speed_tip = 1;
    assert(!frame(0) && !expected_speed_tip && scene_bitmaps == 1 && ink_cursor == ink_records);
    assert(brush_reads == 14 && brush_writes == 1);
}

static void check_pixel_zoom(int command, float extent) {
    expected_tile_extent = extent;
    moxi_app_input(MOXI_APP_SHORTCUT, command, 0, 0);
    assert(!frame(0) && scene_bitmaps == 1 && !expected_tile_extent && ink_records == 2);
}
#endif

int main(void) {
    moxi_app_reset();
#if MOXI_TEST_COUNTER
    uint8_t prefix[] = "<svg>";
    assert(moxi_app_import_kind(prefix, sizeof prefix - 1, 500) == MOXI_IMPORT_REJECT);
    assert(!moxi_app_import_drawing(42) && !moxi_app_import_paths(42));
    assert(!moxi_app_import_image(42) && !moxi_app_image_budget());
    assert(!moxi_app_prepare_image(42, 1024) && !moxi_app_finish_image(0, 1));
    assert(moxi_app_drawing_copy(42, 1) == MOXI_COPY_FAILED);
    assert(moxi_app_drawing_copy_slice(42, 1) == MOXI_COPY_FAILED);
#endif
#if MOXI_TEST_VECTOR_EDITOR
    assert(!frame(0) && controls == 15 && !ink_points);
    assert(!(ink_keys & (moxi_ink_command_mask(MOXI_INK_COMMAND_UNDO) |
                         moxi_ink_command_mask(MOXI_INK_COMMAND_REDO) |
                         moxi_ink_command_mask(MOXI_INK_COMMAND_EXPORT_SVG))));
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_HIDE_UI));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_HIDE_UI, 0, 0);
    assert(!frame(0) && controls == 1);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_HIDE_UI, 0, 0);
    assert(!frame(0) && controls == 15);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 8, 300, 300);
    assert(!frame(0) && ink_points == 1 && ink_keys == moxi_ink_command_mask(MOXI_INK_COMMAND_ESCAPE));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_HIDE_UI, 0, 0);
    assert(!frame(0) && ink_points == 1 && controls == 15);
    moxi_app_input(MOXI_HOST_POINTER_CANCEL, 7, 100, 180);
    assert(!frame(0) && !ink_points);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 109, 199);
    assert(!frame(0) && !ink_points && !ink_records);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 109, 199);
    assert(!frame(0) && ink_points == 2);
    assert(first_ink_x == 100 && first_ink_y == 180 && first_ink_width == 6);
    // Two touches cancel the unfinished mark. The page point under their
    // centroid must stay there as span doubles, then translate with that pair.
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 50, 180);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 8, 150, 180);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 0, 180);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 8, 200, 180);
    assert(!frame(0) && ink_points == 2 && ink_records == 2);
    assert(first_ink_x == 100 && first_ink_y == 180 && first_ink_width == 12);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 20, 200);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 8, 220, 200);
    assert(!frame(0) && first_ink_x == 120 && first_ink_y == 200 && first_ink_width == 12);
    moxi_app_input(MOXI_HOST_TOUCH_END, 8, 220, 200);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 20, 200);
    // Pan with synthetic pen samples, ignoring prediction and a palm
    // that happens to have the very same contact ID.
    moxi_app_input(MOXI_APP_ACTION, 108, 0, 0);  // Layers
    moxi_app_input(MOXI_APP_ACTION, 1420, 0, 0); // Zoom
    moxi_app_input(MOXI_APP_ACTION, 1424, 0, 0); // Pan
    assert(!frame(0) && first_ink_width == 12);
    MoxiInkSample hand = {.pointer_id=71, .sample_id=1, .phase=MOXI_INK_BEGIN,
        .timestamp=1, .x=110, .y=170, .pressure=.6f, .flags=MOXI_INK_PENCIL};
    moxi_app_ink_input(&hand);
    float anchor = first_ink_x;
    hand.phase=MOXI_INK_UPDATE; hand.flags |= MOXI_INK_PREDICTED; hand.x=220;
    moxi_app_ink_input(&hand);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 71, 80, 200);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 71, 10, 200);
    moxi_app_input(MOXI_HOST_TOUCH_END, 71, 10, 200);
    assert(!frame(0) && first_ink_x == anchor);
    hand.flags=MOXI_INK_PENCIL; hand.x=180; hand.sample_id++;
    moxi_app_ink_input(&hand);
    hand.phase=MOXI_INK_END;
    moxi_app_ink_input(&hand);
    assert(!frame(0) && first_ink_x == anchor+70 && ink_records == 2);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_FIT, 0, 0);
    assert(!frame(0) && ink_points == 2 && first_ink_x == 100 && first_ink_y == 180);
    assert(first_ink_width == 6 && ink_records == 2);
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_HAND));
    // A press outside the drawing surface starts no tool, but must still
    // gate zoom and Pan until both contacts with the same ID are gone.
    hand.phase=MOXI_INK_BEGIN; hand.y=0; hand.sample_id++;
    moxi_app_ink_input(&hand);
    moxi_app_input(MOXI_HOST_POINTER_DOWN, 71, 110, 0);
    moxi_app_input(MOXI_HOST_POINTER_UP, 71, 110, 0);
    assert(!frame(0) && !(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_HAND)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_LARGER, 0, 0);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_HAND, 0, 0);
    assert(!frame(0) && first_ink_width == 6 && ink_records == 2);
    hand.phase=MOXI_INK_CANCEL;
    moxi_app_ink_input(&hand);
    assert(!frame(0) && (ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_HAND)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_SMALLER, 0, 0);
    assert(!frame(0) && first_ink_width == 3);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_HAND, 0, 0);
    assert(!frame(0) && !(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_BRUSH)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_LARGER, 0, 0);
    assert(!frame(0) && first_ink_width == 6);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_HAND, 0, 0);
    assert(!frame(0) && (ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_BRUSH)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_FIT, 0, 0);
    assert(!frame(0) && ink_records == 2 && first_ink_x == 100);
    MoxiInkSample s = {.pointer_id=11, .sample_id=1, .phase=MOXI_INK_BEGIN,
        .timestamp=1, .x=10, .y=201, .pressure=.3f, .flags=MOXI_INK_PENCIL | MOXI_INK_PRESSURE};
    moxi_app_ink_input(&s);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 11, 290, 301);
    s.phase=MOXI_INK_UPDATE; s.sample_id=2; s.timestamp=2; s.x=333; s.flags |= MOXI_INK_PREDICTED;
    moxi_app_ink_input(&s);
    assert(!frame(0) && ink_points == 4);
    s.phase=MOXI_INK_PREDICTIONS_CLEAR; moxi_app_ink_input(&s);
    assert(!frame(0) && ink_points == 3);
    s.phase=MOXI_INK_UPDATE; s.flags &= ~MOXI_INK_PREDICTED; s.x=32; s.pressure=.8f;
    moxi_app_ink_input(&s);
    s.phase=MOXI_INK_ESTIMATE_UPDATE; s.pressure=.9f; moxi_app_ink_input(&s);
    s.phase=MOXI_INK_END; moxi_app_ink_input(&s);
    assert(!frame(0) && ink_points == 4);
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_UNDO));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_UNDO, 0, 0);
    assert(!frame(0) && ink_points == 2);
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_REDO));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_REDO, 0, 0);
    assert(!frame(0) && ink_points == 4);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    char svg[8192];
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0);
    assert(strstr(svg, "<svg ") && strstr(svg, "stroke-linecap") && strstr(svg, "<path fill=\"rgb("));
    assert(!strstr(svg, "M333.0 "));
    assert(!moxi_app_frame(844, 390, 0, 21, 0) && ink_points == 4);
    selected = 1; moxi_app_reset(); assert(!frame(0) && ink_points == 0);
    selected = 0; assert(!frame(0) && ink_points == 4);
    assert(ink_records == 5 && ink_lengths[0] == 32 && ink_lengths[3] == 1 && ink_lengths[4] == 1);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && ink_points == 4 && ink_records == 5);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    char reopened[8192];
    assert(moxi_host_test_last_file_export(reopened, sizeof reopened) > 0 && !strcmp(svg, reopened));
    assert(!frame(0));
    // Backpressure must not block input or publish a partial document.
    svg_blocked = 1;
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(svg_staging && !frame(0) && !streamed_size);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(!svg_staging && svg_cancelled == 1);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(svg_staging);
    // A cancelled gesture restores every previewed mark. An eraser sweep
    // crossing both strokes commits one operation, including over relaunch.
    moxi_app_input(MOXI_APP_ACTION, 105, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    assert(!frame(0) && ink_points == 2 && !svg_staging && svg_cancelled == 2);
    svg_blocked = 0;
    moxi_app_input(MOXI_HOST_POINTER_CANCEL, 7, 100, 180);
    assert(!frame(0) && ink_points == 4 && ink_records == 5);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 10, 201);
    assert(!frame(0) && !ink_points && ink_records == 6 && ink_lengths[5] == 9);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && !ink_points);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && ink_points == 4);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && !ink_points);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && ink_points == 4);
    // Pencil predictions must never trigger destructive actions.
    moxi_app_input(MOXI_APP_ACTION, 105, 0, 0);
    s.phase=MOXI_INK_BEGIN; s.sample_id=3; s.x=240; s.y=280;
    moxi_app_ink_input(&s);
    s.phase=MOXI_INK_UPDATE; s.flags |= MOXI_INK_PREDICTED; s.x=100; s.y=180;
    moxi_app_ink_input(&s);
    assert(!frame(0) && ink_points == 4);
    s.phase=MOXI_INK_CANCEL; moxi_app_ink_input(&s);
    assert(!frame(0) && ink_points == 4 && ink_records == 9);
    // One change per drag, no changes on cancellation or a plain selection.
    moxi_app_input(MOXI_APP_ACTION, 107, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 120, 190);
    assert(!frame(0) && first_ink_x == 120 && first_ink_y == 190 && ink_records == 9);
    moxi_app_input(MOXI_HOST_POINTER_CANCEL, 7, 120, 190);
    assert(!frame(0) && first_ink_x == 100 && first_ink_y == 180);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 100, 180);
    assert(!frame(0) && ink_records == 9);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 140, 200);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 160, 205);
    assert(!frame(0) && ink_points == 4 && first_ink_x == 160 && first_ink_y == 205);
    assert(ink_records == 10 && ink_lengths[9] == 33);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 202, 205);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 212, 205);
    assert(!frame(0) && first_ink_width == 16 && ink_records == 11 && ink_lengths[10] == 33);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && first_ink_x == 160 && first_ink_y == 205 && first_ink_width == 16);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && first_ink_x == 160 && first_ink_width == 6);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && first_ink_x == 100 && first_ink_width == 6);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && first_ink_x == 160 && first_ink_width == 6 && ink_records == 14);
    ink_cursor = 0;
    ink_journal[10][5] = 255;
    moxi_app_reset();
    assert(!frame(0) && first_ink_x == 160 && first_ink_width == 6);
    // Invalid repeated erase slot rolls back even its first, valid hit.
    ink_cursor = 0;
    memcpy(ink_journal[5]+5, ink_journal[5]+1, 4);
    moxi_app_reset();
    assert(!frame(0) && ink_points == 4 && ink_records == 14);
    ink_cursor = 0;
    ink_lengths[2]--;
    moxi_app_reset();
    assert(!frame(0) && ink_points == 2);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    // A damaged prefix stays read-only even when a stale Undo arrives.
    assert(!frame(0) && ink_points == 2 && ink_records == 14);
    // Pause the sink after one chunk. A tick can now run several bounded
    // slices, so test cancellation at a byte boundary independent of speed.
    ink_records = ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 20, 180);
    for (int i = 1; i <= 1024; ++i)
        moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 20+i%200, 180+i%25);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 120, 190);
    svg_pause_after_write = 1;
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    int waiting = 0;
    while (!streamed_size && svg_staging) {
        frame(0);
        assert(++waiting <= 8);
    }
    ink_room = 1024;
    assert(svg_staging && streamed_size > 0 && !frame(0));
    assert(strstr(ink_notice, "Exporting "));
    ink_room = INT64_MAX;
    svg_pause_after_write = 0;
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && !svg_staging && svg_cancelled == 3);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    svg_ready_calls = 0;
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    int ticks = 0;
    while (frame(0)) assert(++ticks <= 8);
    assert(!svg_staging && streamed_size > 8192 && svg_ready_calls >= 3);
    // Replay repeated large marks. The first pass publishes a prefix. Late
    // ink stays visible while the remaining marks enter the image in order.
    for (int i = 2; i < 10; ++i) {
        memcpy(ink_journal[i], ink_journal[1], (size_t)ink_lengths[1]);
        ink_lengths[i] = ink_lengths[1];
    }
    ink_cursor = 0;
    ink_records = 10;
    cache_enabled = 1;
    moxi_app_reset();
    assert(frame(0) && cache_position == 3 && ink_points >= 3072);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 70, 190);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 80, 190);
    assert(frame(0) && cache_position == 6 && ink_points >= 3074);
    assert(frame(0) && cache_position == 9 && ink_points >= 3074);
    assert(!frame(0) && cache_position == 10 && ink_points == 2);
    assert(!frame(0) && !ink_points);
    cache_enabled = 0;
    // Draw on two layers and return to the bottom one. Verify paint order,
    // group opacity, edit protection, hidden-layer omission, history and replay.
    ink_records = ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 70, 190);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 80, 190);
    moxi_app_input(MOXI_APP_ACTION, 108, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 114, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 113, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 140, 190);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 150, 190);
    groups = 0;
    assert(!frame(0) && ink_points == 2 && groups == 1 && !in_group);
#ifndef moxi_host_begin_ink_layer
    cache_enabled = 1;
    assert(!frame(0) && ink_points == 2 && active_committed == 1 && auxiliary_group && !in_group);
    assert(!frame(0) && !ink_points && !in_group);
    fail_publish = 1;
    assert(!frame(0) && ink_points == 2 && !in_group);
    cache_enabled = fail_publish = 0;
#endif
    moxi_app_input(MOXI_APP_ACTION, 109, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 120, 190);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 130, 190);
    assert(!frame(0) && ink_points == 4);
    moxi_app_input(MOXI_APP_ACTION, 110, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 113, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 220, 190);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 230, 190);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0);
    char *lower = strstr(svg, "inkscape:label=\"Layer 1\"");
    char *upper = strstr(svg, "inkscape:label=\"Layer 2\"");
    char *last = strstr(svg, "M220");
    assert(lower && upper && last && lower < last && last < upper && strstr(upper, "M120"));
    assert(strstr(lower, "opacity=\"0.5\""));
    moxi_app_input(MOXI_APP_ACTION, 112, 0, 0);
    assert(!frame(0) && ink_points == 2 && first_ink_x == 120);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0);
    assert(!strstr(svg, "Layer 1") && strstr(svg, "Layer 2"));
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && ink_points == 2 && first_ink_x == 120);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && ink_points == 6 && first_ink_x == 70);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && ink_points == 2 && first_ink_x == 120);
    // A hidden layer still permits navigation. Releasing the first contact
    // by itself must not leave a phantom contact for a later pinch.
    int before_pan = ink_records;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 11, 80, 190);
    moxi_app_input(MOXI_HOST_TOUCH_END, 11, 80, 190);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 12, 70, 190);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 13, 170, 190);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 12, 20, 190);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 13, 220, 190);
    assert(!frame(0) && !ink_keys && first_ink_width == 12);
    moxi_app_input(MOXI_HOST_TOUCH_END, 12, 20, 190);
    moxi_app_input(MOXI_HOST_TOUCH_END, 13, 220, 190);
    assert(!frame(0) && ink_keys && ink_records == before_pan);
    // Zoom changes the paper clip, never the source or exported artwork.
    // Capture an offscreen mark, a crossing segment and a dot at screen center.
    ink_records = ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 12, 420);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 20, 420);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 22, 440);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 366, 440);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 210, 455);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 210, 455);
    assert(!frame(0) && ink_points == 5);
    moxi_app_input(MOXI_APP_ACTION, 106, 0, 0);
    assert(!frame(0) && ink_points == 3 && first_ink_x < 0);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0 && strstr(svg, "M12"));
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && ink_points == 2);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && ink_points == 3);
    moxi_app_input(MOXI_APP_ACTION, 106, 0, 0);
    assert(!frame(0) && ink_points == 5);
    // Enclose two objects. Moving their common bounding box is reversible
    // until release and consumes one record, even across an app restart.
    ink_records = ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0));
    for (int row = 0; row < 3; ++row) {
        moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 100, 300+row*40);
        moxi_app_input(MOXI_HOST_TOUCH_END, 7, 130, 300+row*40);
    }
    assert(!frame(0) && ink_points == 6 && first_ink_x == 100 && ink_records == 4);
    moxi_app_input(MOXI_APP_ACTION, 107, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 118, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 70, 270);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 150, 270);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 150, 360);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 70, 360);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 70, 270);
    assert(!frame(0) && ink_records == 4);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 110, 325);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 140, 340);
    assert(!frame(0) && ink_records == 4 && first_ink_x == 100);
    moxi_app_input(MOXI_HOST_POINTER_CANCEL, 7, 140, 340);
    assert(!frame(0) && ink_records == 4 && first_ink_x == 100);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 110, 325);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 170, 335);
    assert(!frame(0) && first_ink_x == 160 && first_ink_y == 310);
    assert(ink_records == 5 && ink_lengths[4] == 25);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0);
    char *offset = strstr(svg, "translate(60.0 10.0)");
    assert(offset && strstr(offset + 1, "translate(60.0 10.0)"));
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && first_ink_x == 100 && first_ink_y == 300);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && first_ink_x == 160 && first_ink_y == 310);
    moxi_app_input(MOXI_APP_ACTION, 107, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 160, 310);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 170, 315);
    assert(!frame(0) && first_ink_x == 170 && first_ink_y == 315);
    moxi_app_input(MOXI_APP_ACTION, 105, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 170, 315);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 170, 315);
    assert(!frame(0) && ink_points == 4 && first_ink_x == 160 && first_ink_y == 350);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && ink_points == 4 && first_ink_x == 160 && first_ink_y == 350);
    // Duplicate moved slot is rejected before any geometry or history changes.
    ink_cursor = 0;
    memcpy(ink_journal[4]+21, ink_journal[4]+17, 4);
    moxi_app_reset();
    assert(!frame(0) && ink_points == 6 && first_ink_x == 100 && first_ink_y == 300);
    // Closed freehand fills are nonzero paths, including the closing edge.
    ink_records = ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 124, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 60, 200);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 260, 200);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 7, 260, 400);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 60, 400);
    assert(!frame(0) && !ink_points && gold_shapes == 1 && path_closures == 1);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_EXPORT_SVG, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0);
    assert(strstr(svg, "Z\"/>") && strstr(svg, "M60") && !strstr(svg, "stroke-width="));
    assert(ink_records == 2 && ink_journal[1][0] == 81 && (ink_journal[1][2] & 1));
    // Tap to place a spot, then reopen. A sweep wholly inside the first
    // shape must erase it even when the outline is far away.
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 170, 500);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 170, 500);
    assert(!frame(0) && !ink_points && gold_shapes == 2);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 2 && path_closures == 2);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ERASER, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 170, 300);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 175, 300);
    assert(!frame(0) && gold_shapes == 1);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_UNDO, 0, 0);
    assert(!frame(0) && gold_shapes == 2);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_NODE, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 7, 60, 200);
    moxi_app_input(MOXI_HOST_TOUCH_END, 7, 40, 190);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 2);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0 && strstr(svg, "M40"));
    // Each asynchronous strip uses the full document at the selected
    // scale, even after zoom. Revision changes discard unfinished output.
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 106, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 130, 0, 0);
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 131, 0, 0);
    assert(png_width == 804 && png_height == 1324);
    assert(!frame(0) && !png_open && !png_submitted);
    png_wait = 0;
    for (int i = 0; i < 6; ++i) {
        assert(!frame(0) && !png_open && png_submitted == i + 1);
    }
    assert(png_row == png_height && !png_cancelled);
    moxi_app_input(MOXI_APP_ACTION, 130, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 132, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 131, 0, 0);
    assert(png_width == 1608 && png_height == 2648);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && png_cancelled == 1);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 106, 0, 0);
    assert(!frame(0));
    // Include an invisible, locked layer in the editable copy. Read the SVG
    // back in tiny pieces, stage it into a fresh journal, then cold open it.
    moxi_app_input(MOXI_APP_ACTION, 134, 0, 0);
    assert(import_request == 0);
    moxi_app_input(MOXI_APP_ACTION, 135, 0, 0);
    assert(import_request == 1);
    moxi_app_input(MOXI_APP_ACTION, 113, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 112, 0, 0);
    assert(!frame(0) && !gold_shapes);
    moxi_app_input(MOXI_APP_ACTION, 133, 0, 0);
    for (int i = 0; i < 10 && svg_staging; ++i) frame(0);
    assert(!svg_staging && moxi_host_test_last_file_export(svg, sizeof svg) > 0);
    assert(strstr(svg, "moxi-drawing-v1") && !strstr(svg, "<path"));
    ink_records = ink_cursor = 0;
    streamed_svg[streamed_size-1] ^= 1;
    const uint8_t prefix[] = "<svg>\n<metadata id=\"moxi-drawing-v1\">";
    const uint8_t archive[] = {0x50,0x4b,3,4};
    assert(moxi_app_import_kind(archive, sizeof archive, 64 * 1024 * 1024) == MOXI_IMPORT_EDITABLE);
    assert(moxi_app_import_kind(archive, sizeof archive, 64 * 1024 * 1024 + 1) == MOXI_IMPORT_TOO_LARGE);
    assert(moxi_app_import_kind(prefix, sizeof prefix - 1, 500) == MOXI_IMPORT_EDITABLE);
    assert(moxi_app_import_kind(prefix, 5, 500) == MOXI_IMPORT_PATHS);
    assert(moxi_app_import_kind(prefix, 5, 32 * 1024 * 1024) == MOXI_IMPORT_PATHS);
    assert(moxi_app_import_kind(prefix, 5, 32 * 1024 * 1024 + 1) == MOXI_IMPORT_TOO_LARGE);
    assert(moxi_app_import_kind(prefix, sizeof prefix - 1, 33 * 1024 * 1024) == MOXI_IMPORT_EDITABLE);
    assert(moxi_app_import_kind(prefix, 5, 257 * 1024 * 1024) == MOXI_IMPORT_TOO_LARGE);
    assert(moxi_app_import_kind(prefix, 5, 4) == MOXI_IMPORT_REJECT);
    assert(!moxi_app_import_drawing(42) && !ink_records);
    streamed_svg[streamed_size-1] ^= 1;
    import_cursor = 0;
    assert(moxi_app_import_drawing(42) && ink_records == 3);
    assert(ink_journal[1][0] == 8 && ink_journal[2][0] == 82);
    ink_records = 2;
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && !gold_shapes);
    moxi_app_input(MOXI_APP_ACTION, 112, 0, 0);
    assert(!frame(0) && !gold_shapes && ink_records == 2);
    ink_records = 3;
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && !gold_shapes && !(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_UNDO)));
    moxi_app_input(MOXI_APP_ACTION, 112, 0, 0);
    assert(!frame(0) && gold_shapes == 2);
    moxi_app_input(MOXI_APP_ACTION, 113, 0, 0);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 2);
    // Two-finger undo waits for the last release. Three fingers redo.
    // A cancelled touch or a fourth finger must not trigger either command.
    int before_taps = ink_records;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 21, 85, 301);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 22, 180, 302);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 21, 86, 304);
    moxi_app_input(MOXI_HOST_TOUCH_END, 21, 86, 304);
    assert(!frame(0) && ink_records == before_taps && !ink_points && !ink_keys);
    moxi_app_input(MOXI_HOST_TOUCH_END, 22, 180, 302);
    assert(!frame(0) && ink_records == before_taps+1 && ink_journal[before_taps][0] == 1);
    for (int i=0; i<3; ++i) moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 21+i, 85+i*80, 300);
    for (int i=0; i<3; ++i) moxi_app_input(MOXI_HOST_TOUCH_END, 21+i, 85+i*80, 300);
    assert(!frame(0) && ink_records == before_taps+2 && ink_journal[before_taps+1][0] == 2);
    for (int i=0; i<4; ++i) moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 31+i, 85+i*80, 300);
    for (int i=0; i<4; ++i) moxi_app_input(MOXI_HOST_TOUCH_END, 31+i, 85+i*80, 300);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 41, 85, 301);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 42, 180, 302);
    moxi_app_input(MOXI_HOST_POINTER_CANCEL, 42, 180, 302);
    moxi_app_input(MOXI_HOST_TOUCH_END, 41, 85, 301);
    assert(!frame(0) && ink_records == before_taps+2 && ink_keys);
    // A queued write fails while a second mark is in flight. Freeze the
    // completed artwork, reject mutations and allow a rescue export.
    moxi_app_input(MOXI_APP_ACTION, 120, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 1, 100, 200);
    moxi_app_input(MOXI_HOST_TOUCH_END, 1, 110, 210);
    int completed = ink_records;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 1, 120, 220);
    ink_status = -4;
    assert(!frame(0) && ink_points == 2 && gold_shapes == 2);
    assert(!(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_UNDO)));
    moxi_app_input(MOXI_HOST_TOUCH_END, 1, 130, 230);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 109, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 2, 120, 220);
    moxi_app_input(MOXI_HOST_TOUCH_END, 2, 125, 225);
    assert(!frame(0) && ink_points == 2 && gold_shapes == 2 && ink_records == completed);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0 && strstr(svg, "M100"));
    // A horizontal stroke changes from narrow to wide as the Pencil turns.
    // Finger input and missing tilt metadata retain the fixed Angle profile.
    for (int orientation=0; orientation<3; ++orientation) {
        ink_status = ink_cursor = ink_records = 0;
        moxi_app_reset();
        assert(!frame(0));
        moxi_app_input(MOXI_APP_ACTION, 127, 0, 0);
        MoxiInkSample tip = {.pointer_id=11,.sample_id=1,.phase=MOXI_INK_BEGIN,
            .timestamp=1,.x=75,.y=350,.pressure=1,.altitude=.5f,
            .azimuth=orientation ? 1.5707963f : 0,
            .flags=MOXI_INK_PENCIL | MOXI_INK_PRESSURE | (orientation==2 ? 0 : MOXI_INK_TILT)};
        moxi_app_ink_input(&tip);
        tip.phase=MOXI_INK_END; tip.sample_id=2; tip.timestamp=2; tip.x=160;
        moxi_app_ink_input(&tip);
        assert(!frame(0) && ink_points==2 && ink_records==2);
        float width=first_ink_width;
        assert(orientation==0 ? width>4 && width<5 : orientation==1 ? width>21 : width>11 && width<12);
        ink_cursor=0;
        moxi_app_reset();
        assert(!frame(0) && ink_points==2 && first_ink_width==width);
    }
    // A prediction temporarily adds one sample per image. Clearing it leaves
    // only the authored contact and its images, then lift persists one record.
    enum { BRUSH_TOOLS = 115, MIRROR = 321, ROTATE = 372, TILT_AXIS = 699, PAIR = 700 };
    for (int paired=0; paired<2; ++paired) {
        ink_status = ink_cursor = ink_records = 0;
        moxi_app_reset();
        assert(!frame(0));
        moxi_app_input(MOXI_APP_ACTION, BRUSH_TOOLS, 0, 0);
        moxi_app_input(MOXI_APP_ACTION, MIRROR, 0, 0);
        if (paired) {
            moxi_app_input(MOXI_APP_ACTION, ROTATE, 0, 0);
            moxi_app_input(MOXI_APP_ACTION, PAIR, 0, 0);
        } else {
            moxi_app_input(MOXI_APP_ACTION, TILT_AXIS, .75f, 0);
        }
        moxi_app_input(MOXI_APP_ACTION, BRUSH_TOOLS, 0, 0);
        assert(!frame(0));
        const unsigned guides = ink_points, images = paired ? 8 : 2;
        MoxiInkSample tip = {.pointer_id=14,.sample_id=1,.phase=MOXI_INK_BEGIN,
            .timestamp=1,.x=155,.y=310,.pressure=.5f,.flags=MOXI_INK_PENCIL | MOXI_INK_PRESSURE};
        moxi_app_ink_input(&tip);
        tip.phase=MOXI_INK_UPDATE; tip.sample_id=2; tip.timestamp=2; tip.x=165;
        tip.flags |= MOXI_INK_PREDICTED;
        moxi_app_ink_input(&tip);
        assert(!frame(0) && ink_points==guides+2*images);
        tip.phase=MOXI_INK_PREDICTIONS_CLEAR;
        moxi_app_ink_input(&tip);
        assert(!frame(0) && ink_points==guides+images && !ink_records);
        tip.flags &= ~MOXI_INK_PREDICTED;
        tip.phase=MOXI_INK_END; tip.x=170; tip.sample_id=3; tip.timestamp=3;
        moxi_app_ink_input(&tip);
        assert(!frame(0) && ink_points==guides+2*images && ink_records==2);
        ink_cursor=0;
        moxi_app_reset();
        assert(!frame(0) && ink_points==2*images);
    }
    // Match the picked color, preserve the previous selection during a
    // cancelled query, and apply one reversible change to nonadjacent hits.
    ink_status = ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    enum { SELECT_SAME = 169, MATCH_RGB = 674 };
    for (int mark=0;mark<3;++mark) {
        moxi_app_input(MOXI_APP_ACTION, mark==1 ? 204 : 200, 0, 0);
        moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 1, 100, 200+60*mark);
        moxi_app_input(MOXI_HOST_TOUCH_END, 1, 130, 200+60*mark);
    }
    assert(!frame(0) && ink_records==4 && ink_points==6);
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 1, 100, 200);
    moxi_app_input(MOXI_HOST_TOUCH_END, 1, 100, 200);
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, SELECT_SAME, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, MATCH_RGB, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 153, 0, 0);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    assert(!frame(0) && ink_records==4 && ink_points==6);
    moxi_app_input(MOXI_APP_ACTION, SELECT_SAME, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, MATCH_RGB, 0, 0);
    moxi_app_input(MOXI_APP_MEMORY_PRESSURE, 0, 0, 0);
    assert(!frame(0) && ink_records==4);
    moxi_app_input(MOXI_APP_ACTION, 153, 0, 0);
    assert(!frame(0) && ink_records==5 && ink_points==2 && first_ink_y==260);
    ink_cursor=0;
    moxi_app_reset();
    assert(!frame(0) && ink_points==2 && first_ink_y==260);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && ink_points==6);
    // Snapping must translate the entire tangent gesture. Two taps offset
    // from existing anchors should reproduce the line byte for byte.
    ink_status = ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 125, 0, 0);
    for (int i = 0; i < 2; ++i) {
        if (i) {
            moxi_app_input(MOXI_APP_MEMORY_PRESSURE, 0, 0, 0);
            moxi_app_input(MOXI_APP_ACTION, 157, 0, 0);
        }
        moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 34, 75+i*6, 350-i*5);
        moxi_app_input(MOXI_HOST_TOUCH_END, 34, 75+i*6, 350-i*5);
        moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 35, 305-i*5, 350+i*4);
        moxi_app_input(MOXI_HOST_TOUCH_END, 35, 305-i*5, 350+i*4);
        moxi_app_input(MOXI_APP_ACTION, 139, 0, 0);
        assert(!frame(0) && ink_records == 2+i && !cubic_count);
    }
    assert(ink_lengths[1] == ink_lengths[2] &&
           !memcmp(ink_journal[1], ink_journal[2], (size_t)ink_lengths[1]));
    // A busy journal must keep the curved text preview and allow Add again.
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 36, 75, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 36, 75, 350);
    moxi_app_input(MOXI_APP_ACTION, 175, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 453, 0, 0);
    moxi_app_text_input(443, "O");
    moxi_app_input(MOXI_APP_ACTION, 444, 0, 0);
    assert(!frame(0) && ink_records == 3 && cubic_count > 0);
    ink_admission = MIQ_BUSY;
    moxi_app_input(MOXI_APP_ACTION, 456, 0, 0);
    assert(!frame(0) && ink_records == 3 && cubic_count > 0);
    ink_admission = MIQ_ACCEPTED;
    moxi_app_input(MOXI_APP_ACTION, 456, 0, 0);
    assert(!frame(0) && ink_records == 4 && cubic_count > 0);
    // A draft is not a mark. Drag out the first handle, place a corner,
    // finish, move just the handle, replay, and round-trip to a fresh file.
    ink_status = ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 125, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 34, 75, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 34, 135, 200);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 35, 305, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 35, 305, 350);
    assert(!frame(0) && !ink_records && cubic_count == 1 && cubic_handle_x == 135);
    moxi_app_input(MOXI_APP_ACTION, 139, 0, 0);
    assert(!frame(0) && ink_records == 2 && ink_journal[1][0] == 10 && cubic_count == 1);
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 36, 75, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 36, 75, 350);
    assert(!frame(0) && ink_records == 2);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 37, 135, 200);
    moxi_app_input(MOXI_HOST_TOUCH_END, 37, 168, 209);
    assert(!frame(0) && ink_records == 3 && ink_journal[2][0] == 11 && cubic_handle_x == 168);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_handle_x == 135);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 1 && cubic_handle_x == 168);
    moxi_app_input(MOXI_APP_ACTION, 103, 0, 0);
    assert(moxi_host_test_last_file_export(svg, sizeof svg) > 0 && strstr(svg,"C168"));
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 133, 0, 0);
    for (int i = 0; i < 10 && svg_staging; ++i) frame(0);
    assert(!svg_staging && moxi_host_test_last_file_export(svg, sizeof svg) > 0 && strstr(svg,"C168"));
    ink_cursor = ink_records = import_cursor = 0;
    assert(moxi_app_import_drawing(42) && ink_records == 3 && ink_journal[2][0] == 10);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 1 && cubic_handle_x == 168);
    // A copy preserves editable geometry but starts a fresh history.
    moxi_app_input(MOXI_APP_ACTION, 140, 0, 0);
    assert(import_request == MOXI_DRAWINGS_COPY);
    ink_cursor = ink_records = 0;
    assert(moxi_app_drawing_copy(42, 1) == MOXI_COPY_MORE);
    assert(moxi_app_drawing_copy(42, 0) == MOXI_COPY_MORE);
    assert(moxi_app_drawing_copy(42, 0) == MOXI_COPY_DONE);
    assert(ink_records == 3 && ink_journal[2][0] == 10);
    // A multi-record sink must receive the exact same frames. A rejected
    // write terminates the burst and the next first call starts from the page.
    uint8_t single[3][32768];
    int32_t lengths[3];
    memcpy(single, ink_journal, sizeof single);
    memcpy(lengths, ink_lengths, sizeof lengths);
    for (int attempt = 0; attempt < 2; ++attempt) {
        ink_cursor = ink_records = 0;
        reject_copy_record = attempt ? -1 : 1;
        int result = MOXI_COPY_MORE;
        for (int n = 0; n < 3 && result == MOXI_COPY_MORE; ++n)
            result = moxi_app_drawing_copy_slice(42, n == 0);
        assert(result == (attempt ? MOXI_COPY_DONE : MOXI_COPY_FAILED));
        assert(ink_records == (attempt ? 3 : 1));
        for (int i = 0; i < ink_records; ++i)
            assert(ink_lengths[i] == lengths[i] && !memcmp(single[i], ink_journal[i], lengths[i]));
    }
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 1 && cubic_handle_x == 168);
    assert(!(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_UNDO)));
    // Move both anchors with a pen. Ignore predictions, drop a cancelled
    // gesture, and keep the entire draft available when storage is busy.
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 36, 75, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 36, 75, 350);
    moxi_app_input(MOXI_APP_ACTION, 175, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 602, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 606, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 608, 0, 0);
    assert(!frame(0) && ink_keys == moxi_ink_command_mask(MOXI_INK_COMMAND_ESCAPE));
    for (int i=0; i<2; ++i) {
        MoxiInkSample points = {.pointer_id=7,.sample_id=1,.phase=MOXI_INK_BEGIN,
            .timestamp=1,.x=120,.y=300,.flags=MOXI_INK_PENCIL};
        moxi_app_ink_input(&points);
        points.phase=MOXI_INK_UPDATE;
        points.flags |= MOXI_INK_PREDICTED;
        points.x=220;
        moxi_app_ink_input(&points);
        assert(!frame(0) && cubic_handle_x == 168);
        points.flags &= ~MOXI_INK_PREDICTED;
        points.sample_id=2; points.timestamp=2; points.x=155;
        moxi_app_ink_input(&points);
        assert(!frame(0) && cubic_handle_x == 203);
        points.sample_id=3; points.timestamp=3;
        points.phase=i ? MOXI_INK_END : MOXI_INK_CANCEL;
        moxi_app_ink_input(&points);
        assert(!frame(0) && cubic_handle_x == (i ? 203 : 168) && ink_records == 3);
    }
    ink_admission = MIQ_BUSY;
    moxi_app_input(MOXI_APP_ACTION, 614, 0, 0);
    assert(!frame(0) && cubic_handle_x == 203 && ink_records == 3);
    ink_admission = MIQ_ACCEPTED;
    moxi_app_input(MOXI_APP_ACTION, 614, 0, 0);
    assert(!frame(0) && ink_records == 4 && ink_journal[3][0] == 76 && ink_lengths[3] == 45);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_handle_x == 203);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_handle_x == 168);
    ink_records = 3;
    // A single selected corner can rotate only the handles. A refused
    // write keeps the visible draft and the previous replay intact.
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_handle_x == 168);
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 36, 75, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 36, 75, 350);
    moxi_app_input(MOXI_APP_ACTION, 175, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 602, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 615, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 623, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 627, 0, 0);
    assert(!frame(0) && cubic_handle_x == 216);
    moxi_app_input(MOXI_APP_ACTION, 634, 0, 0);
    ink_admission = MIQ_BUSY;
    moxi_app_input(MOXI_APP_ACTION, 614, 0, 0);
    assert(!frame(0) && cubic_handle_x == 216 && ink_records == 3);
    ink_admission = MIQ_ACCEPTED;
    moxi_app_input(MOXI_APP_ACTION, 614, 0, 0);
    assert(!frame(0) && ink_records == 4 && ink_journal[3][0] == 77 && ink_lengths[3] == 59);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_handle_x == 216);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_handle_x == 168);
    ink_records = 3;
    // Midpoint insertion changes topology. The expanded path stays
    // private until journal admission succeeds, then recovers exactly.
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 1);
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 36, 75, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 36, 75, 350);
    moxi_app_input(MOXI_APP_ACTION, 175, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 602, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 606, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 615, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 635, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 636, 0, 0);
    ink_admission = MIQ_BUSY;
    moxi_app_input(MOXI_APP_ACTION, 614, 0, 0);
    assert(!frame(0) && cubic_count == 2 && ink_records == 3);
    ink_admission = MIQ_ACCEPTED;
    moxi_app_input(MOXI_APP_ACTION, 614, 0, 0);
    assert(!frame(0) && ink_records == 4 && ink_journal[3][0] == 58);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 2);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_count == 1 && cubic_handle_x == 168);
    ink_records = 3;
    // Damaged curve body cannot introduce half a path during recovery.
    ink_journal[2][63] ^= 1;
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && !cubic_count && !(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_UNDO)));
    // Pen copy fits a separate path at the chosen point's width. Cancellation
    // is atomic and the original freehand samples survive undo and replay.
    ink_status = ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 35, 50, 240);
    for (int i=1; i<121; i++) {
        moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 35, 50+2*i, 240+30*sinf(i*0.04f));
    }
    moxi_app_input(MOXI_HOST_TOUCH_END, 35, 292, 210);
    assert(!frame(0) && ink_records==2);
    unsigned source_samples = ink_points;
    assert(source_samples > 100);
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 36, 50, 240);
    moxi_app_input(MOXI_HOST_TOUCH_END, 36, 50, 240);
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 158, 0, 0);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    assert(!frame(0) && ink_records == 2 && !cubic_count);
    moxi_app_input(MOXI_APP_ACTION, 158, 0, 0);
    for (int i=0; frame(0); i++) assert(i<50);
    assert(ink_records==3 && ink_journal[2][0]==10 && cubic_count>0);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    assert(!frame(0) && ink_points == source_samples);
    double traced_width = 0;
    memcpy(&traced_width, ink_journal[2]+7, 8);
    assert(traced_width == 6);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && !cubic_count && ink_points == source_samples);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && cubic_count>0);
    ink_cursor=0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count>0 && ink_points == source_samples);
    // Two anchors can enclose a curved lobe. Preserve the cubic fill, its
    // color and the two controls through journal and editable SVG round trips.
    ink_status = ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 125, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 204, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 37, 75, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 37, 135, 200);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 38, 305, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 38, 305, 350);
    moxi_app_input(MOXI_APP_ACTION, 141, 0, 0);
    assert(!frame(0) && gold_shapes == 1 && ink_records == 2 && ink_journal[1][2] == 1);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 1 && cubic_count == 2 && cubic_handle_x == 135);
    moxi_app_input(MOXI_APP_ACTION, 133, 0, 0);
    for (int i = 0; i < 10 && svg_staging; ++i) frame(0);
    assert(!svg_staging && moxi_host_test_last_file_export(svg, sizeof svg) > 0 && strstr(svg,"C135"));
    ink_records = import_cursor = ink_cursor = 0;
    assert(moxi_app_import_drawing(42) && ink_records == 3 && ink_journal[2][2] == 1);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 1 && cubic_count == 2);
    // Pressure can purge the visibility index without losing an authored
    // path or breaking direct hit testing, editing, undo or replay.
    moxi_app_input(MOXI_APP_MEMORY_PRESSURE, 0, 0, 0);
    assert(!frame(0) && gold_shapes == 1 && cubic_count == 2 && ink_records == 3);
    // A split on the closing segment survives undo, redo and cold replay.
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 39, 305, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 39, 305, 350);
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 142, 0, 0);
    assert(!frame(0) && cubic_count == 3 && ink_records == 4 && ink_journal[3][0] == 12);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_count == 2 && cubic_handle_x == 135);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && cubic_count == 3);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 1 && cubic_count == 3);
    ink_cursor = ink_records = 0;
    // Decode one translucent pixel through the same short-read transfer as SVG.
    const uint8_t png[] = {
        137,80,78,71,13,10,26,10,0,0,0,13,73,72,
        68,82,0,0,0,1,0,0,0,1,8,6,0,0,
        0,31,21,196,137,0,0,0,13,73,68,65,84,120,
        156,99,184,36,82,209,0,0,4,249,1,223,96,104,
        27,147,0,0,0,0,73,69,78,68,174,66,96,130
    };
    assert(moxi_app_import_kind(png, sizeof png, sizeof png) == MOXI_IMPORT_IMAGE);
    assert(moxi_app_import_kind(png, sizeof png, 64 * 1024 * 1024 + 1) == MOXI_IMPORT_TOO_LARGE);
    memcpy(streamed_svg, png, sizeof png);
    import_cursor = 0;
    streamed_size = sizeof png - 1;
    assert(!moxi_app_import_image(42) && !ink_records);
    import_cursor = 0;
    streamed_size = sizeof png;
    assert(moxi_app_import_image(42) && ink_records == 3 && import_cursor == streamed_size);
    assert(ink_journal[1][0] == 87 && ink_journal[2][0] == 89);
    // Export a recovered pixel document. Block and queue a competing PNG
    // before redraw, cancel, then force a partial write failure and retry.
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0));
    int offers = moxi_host_test_file_export_offer_count();
    int last_png = png_width, cancelled = svg_cancelled, failed = stream_failed;
    svg_blocked = 1;
    moxi_app_input(MOXI_APP_ACTION, 100, 0, 0);
    assert(svg_staging && stream_format == MOXI_DOCUMENT_OPENRASTER);
    moxi_app_input(MOXI_APP_ACTION, 131, 0, 0);
    assert(png_width == last_png && !frame(0) && !streamed_size);
    moxi_app_input(MOXI_APP_ACTION, 130, 0, 0);
    assert(!svg_staging && svg_cancelled == cancelled + 1);
    svg_blocked = 0;
    stream_short = stream_reject = 1;
    moxi_app_input(MOXI_APP_ACTION, 100, 0, 0);
    for (int i=0; svg_staging && i<100; i++) frame(0);
    assert(!svg_staging && stream_failed == failed + 1 && streamed_size == 7);
    assert(moxi_host_test_file_export_offer_count() == offers);
    stream_reject = 0;
    moxi_app_input(MOXI_APP_ACTION, 100, 0, 0);
    for (int i=0; svg_staging && i<100; i++) frame(0);
    assert(!svg_staging && moxi_host_test_file_export_offer_count() == offers + 1);
    assert(streamed_size > 22 && !memcmp(streamed_svg, "PK\003\004", 4));
    assert(!memcmp(streamed_svg + streamed_size - 22, "PK\005\006", 4));
    assert(!frame(0));
    stream_short = 0;
    memcpy(streamed_svg, png, sizeof png);
    streamed_size = sizeof png;
    ink_cursor = ink_records = 0;
    // Placement borrows a read-only worker transfer, then consumes it once
    // on the live window. Closing the picker must not publish any edits.
    moxi_app_reset();
    assert(!frame(0) && !moxi_app_image_budget());
    moxi_app_input(MOXI_APP_ACTION, 108, 0, 0);
    assert(!frame(0));
    intptr_t budget = moxi_app_image_budget();
    assert(budget > 0);
    moxi_app_input(MOXI_APP_ACTION, 903, 0, 0);
    assert(import_request == MOXI_DRAWINGS_PLACE);
    import_cursor = 0;
    assert(!moxi_app_prepare_image(42, 1) && !ink_records);
    import_cursor = 0;
    intptr_t pending = moxi_app_prepare_image(42, budget);
    assert(pending && !moxi_app_finish_image(pending, 0) && !ink_records);
    import_cursor = 0;
    pending = moxi_app_prepare_image(42, budget);
    ink_room = 1;
    assert(pending && !moxi_app_finish_image(pending, 1) && !ink_records);
    ink_room = INT64_MAX;
    import_cursor = 0;
    pending = moxi_app_prepare_image(42, budget);
    assert(pending && moxi_app_finish_image(pending, 1));
    assert(ink_records == 2 && ink_journal[1][0] == 90 && !moxi_app_image_budget());
    ink_cursor = 0;
    moxi_app_reset();
    // A rejected active image must draw directly and retry on the next
    // frame. A successful publication permits a zero-upload cache hit.
    active_generation = active_committed = 0;
    cache_enabled = fail_publish = 1;
    assert(!frame(0) && scene_bitmaps == 2 && !active_committed);
    fail_publish = 0;
    assert(!frame(0) && scene_bitmaps == 1 && active_committed == 1);
    assert(!frame(0) && scene_bitmaps == 0);
    active_committed = 0;
    assert(!frame(0) && scene_bitmaps == 1);
    cache_enabled = 0;
    assert(!frame(0) && scene_bitmaps == 1);
    // Events queued before opening Zoom cannot start a mask edit.
    moxi_app_input(MOXI_APP_ACTION, 108, 0, 0);  // Layers
    moxi_app_input(MOXI_APP_ACTION, 1420, 0, 0); // Zoom
    zoom_fields = 0;
    assert(!frame(0) && zoom_fields == 1);
    moxi_app_input(MOXI_APP_ACTION, 1011, 0, 0); // White mask
    moxi_app_input(MOXI_APP_ACTION, 1230, 0, 0); // Quick Mask
    zoom_fields = 0;
    assert(!frame(0) && zoom_fields == 1 && ink_records == 2);
    moxi_app_input(MOXI_APP_ACTION, 1423, 0, 0); // 1:1
    zoom_fields = 0;
    assert(!frame(0) && !zoom_fields && ink_records == 2);
    // Zoom through every reduced source size and return to full resolution.
    check_pixel_zoom(MOXI_INK_COMMAND_ACTUAL, 64);
    for (int i = 0; i <= 6; i++) {
        float extent = 32.f / (1 << i);
        check_pixel_zoom(MOXI_INK_COMMAND_SMALLER, extent);
        if (i == 3) {
            // A host may redraw immediately after releasing all surfaces.
            moxi_app_input(MOXI_APP_MEMORY_PRESSURE, 0, 0, 0);
            expected_tile_extent = extent;
            assert(!frame(0) && scene_bitmaps == 1 && !expected_tile_extent && ink_records == 2);
        }
    }
    check_pixel_zoom(MOXI_INK_COMMAND_ACTUAL, 64);
    assert(!frame(0) && ink_cursor == 2);
    const uint8_t original_rgba[] = {210, 20, 120, 128};
    // This PNG has one color. Each channel occupies the last rank.
    const uint8_t equalized_rgba[] = {255, 255, 255, 128};
    const uint8_t half_rank_rgba[] = {233, 138, 188, 128};
    moxi_app_input(MOXI_APP_ACTION, 115, 0, 0);  // Pixel brush
    moxi_app_input(MOXI_APP_ACTION, 916, 0, 0);  // Adjust
    const uint8_t cyan_rgba[] = {34, 102, 102, 128};
    const uint8_t red_rgba[] = {136, 0, 0, 128};
    moxi_app_input(MOXI_APP_ACTION, 1512, 0, 0); // Colorize, luma 68
    check_effect_pixel(cyan_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1514, 0, 0); // Hue zero
    moxi_app_input(MOXI_APP_ACTION, 1515, 1, 0); // Full saturation
    check_effect_pixel(red_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1517, 0, 0); // Lower hue, already at zero
    moxi_app_input(MOXI_APP_ACTION, 1519, 0, 0); // One point darker
    const uint8_t darker_rgba[] = {135, 0, 0, 128};
    check_effect_pixel(darker_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 910, 0, 0);  // Cancel
    check_effect_pixel(original_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 916, 0, 0);  // Adjust
    moxi_app_input(MOXI_APP_ACTION, 1119, 0, 0); // Equalize
    frame(0); // Collect the histogram before mapping the image.
    check_effect_pixel(equalized_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 918, .5f, 0);
    check_effect_pixel(half_rank_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 910, 0, 0);  // Cancel
    check_effect_pixel(original_rgba, 2);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && ink_cursor == 2);

    // The effect slider previews without journaling. Half an inversion
    // yields gray on all three channels and preserves the PNG alpha.
    const uint8_t faded_rgba[] = {128, 128, 128, 128};
    moxi_app_input(MOXI_APP_ACTION, 108, 0, 0);  // Layers
    moxi_app_input(MOXI_APP_ACTION, 1280, 0, 0); // Effects
    const uint8_t poster_rgba[] = {170, 0, 85, 128};
    const uint8_t five_rgba[] = {191, 0, 128, 128};
    moxi_app_input(MOXI_APP_ACTION, 1513, 0, 0); // Colorize entire layer
    check_effect_pixel(cyan_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1290, 0, 0); // Edit
    moxi_app_input(MOXI_APP_ACTION, 1514, 1, 0); // Hue 360
    moxi_app_input(MOXI_APP_ACTION, 1515, 1, 0);
    check_effect_pixel(red_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1288, 0, 0); // Revert to empty
    check_effect_pixel(original_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1309, 0, 0); // Posterize at four levels
    check_effect_pixel(poster_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1290, 0, 0); // Edit
    moxi_app_input(MOXI_APP_ACTION, 1294, 0, 0); // One more level
    check_effect_pixel(five_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1288, 0, 0); // Revert to empty
    check_effect_pixel(original_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1297, 0, 0); // Invert RGB
    moxi_app_input(MOXI_APP_ACTION, 1308, .5f, 0);
    check_effect_pixel(faded_rgba, 2);
    // Multiply the inversion by its input, then mix at 50% once.
    const uint8_t multiplied_rgba[] = {124, 19, 92, 128};
    moxi_app_input(MOXI_APP_ACTION, 1460, 0, 0); // Blend
    moxi_app_input(MOXI_APP_ACTION, 1462, 0, 0); // Multiply
    check_effect_pixel(multiplied_rgba, 2);
    // Each entry rounds once, after both blend and opacity. For this
    // inversion the next channel is round(c * (510 - c) / 510).
    const uint8_t twice_rgba[] = {94, 18, 75, 128};
    moxi_app_input(MOXI_APP_ACTION, 1477, 0, 0); // Reuse
    moxi_app_input(MOXI_APP_ACTION, 1479, 0, 0); // Copy one
    moxi_app_input(MOXI_APP_ACTION, 1477, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 1478, 0, 0); // Duplicate
    check_effect_pixel(twice_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1288, 0, 0); // Revert to empty
    check_effect_pixel(original_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 1481, 0, 0); // Paste the saved settings
    check_effect_pixel(multiplied_rgba, 2);
    moxi_app_input(MOXI_APP_ACTION, 917, 0, 0);  // Apply
    check_effect_pixel(multiplied_rgba, 3);
    assert(ink_lengths[2] == 11 && ink_journal[2][0] == 99 &&
           ink_journal[2][5] == 50 && ink_journal[2][6] == 1);
    ink_cursor = 0;
    moxi_app_reset();
    check_effect_pixel(multiplied_rgba, 3);
    assert(ink_cursor == 3);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);  // Undo effect
    check_effect_pixel(original_rgba, 4);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);  // Undo placement
    assert(!frame(0) && ink_records == 5 && ink_journal[4][0] == 1);
    import_cursor = ink_cursor = ink_records = 0;
    streamed_size = snprintf(streamed_svg, sizeof streamed_svg,
        "<svg xmlns='http://www.w3.org/2000/svg' width='402' height='662'>"
        "<image x='120' y='160' width='4' height='6' href='data:image/png;base64,"
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADUlEQVR4nGP4z8AARgAO+gL+9R5MqQAAAABJRU5ErkJggg=='/></svg>");
    assert(moxi_app_import_paths(42) && ink_records > 0);
    ink_cursor = 0;
    moxi_app_reset();
    expected_fitted_image = 1;
    assert(!frame(0) && scene_bitmaps == 1 && !expected_fitted_image && ink_cursor == ink_records);
    // One 8x8 grayscale block from tests/jpeg_fixtures.py with DC -32.
    import_cursor = ink_cursor = ink_records = 0;
    streamed_size = snprintf(streamed_svg, sizeof streamed_svg,
        "<svg xmlns='http://www.w3.org/2000/svg' width='402' height='662'>"
        "<image width='8' height='8' href='data:image/jpeg;base64,"
        "/9j/2wBDAAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI"
        "CAgICAgICAgICAgICAgICAj/wAALCAAIAAgBAREA/8QAMwAAAAAMAAAAAAAAAAAAAAAAAAEC"
        "AwQFBgcICQoLEAADAAAAAAAAAAAAAAAAAAAAAfD/2gAIAQEAAD8AZ8//2Q=="
        "'/></svg>");
    assert(moxi_app_import_paths(42) && ink_records > 0);
    ink_cursor = 0;
    moxi_app_reset();
    const uint8_t jpeg_pixel[] = {96, 96, 96, 255};
    check_effect_pixel(jpeg_pixel, ink_records);
    assert(ink_cursor == ink_records);
    check_speed_brush();
    ink_cursor = ink_records = 0;
    const char *ordinary = "<svg xmlns='http://www.w3.org/2000/svg' width='402' height='662'>"
        "<path fill='#E69D23' transform='translate(100 100)' d='M0 0 q60 60 110 0 l-25 35 Z'/>";
    import_cursor = 0;
    streamed_size = snprintf((char *)streamed_svg, sizeof streamed_svg, "%s<path d='M3 4 C5'/></svg>", ordinary);
    assert(!moxi_app_import_paths(42) && ink_records == 0);
    import_cursor = 0;
    streamed_size = snprintf((char *)streamed_svg, sizeof streamed_svg, "%s</svg>", ordinary);
    assert(moxi_app_import_paths(42) && ink_records == 3 && ink_journal[2][0] == 10);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 1 && cubic_count == 1);
    moxi_app_input(MOXI_APP_ACTION, 143, 0xFE258D, 0);
    assert(!frame(0) && well_color == 0xFE258DFF);
    moxi_app_input(MOXI_APP_ACTION, 143, 0x1000000, 0);
    assert(!frame(0) && well_color == 0xFE258DFF);
    ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    // Twist keeps the same five tips and five valleys. Preview and
    // journal replay both include the curved closing edge.
    moxi_app_input(MOXI_APP_ACTION, 126, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 147, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 1510, 1, 0);
    moxi_app_input(MOXI_APP_ACTION, 1511, .75f, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 39, 80, 180);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 39, 320, 420);
    assert(!frame(0) && !ink_records && cubic_count == 10 && path_closures == 1);
    moxi_app_input(MOXI_HOST_TOUCH_END, 39, 320, 420);
    assert(!frame(0) && ink_records == 2 && cubic_count == 10 && gold_shapes == 1);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 10 && path_closures == 1 && gold_shapes == 1);
    ink_cursor = ink_records = 0;
    moxi_app_reset();
    assert(!frame(0));
    // A live spiral is a path preview only. Escape also has to invalidate
    // the captured contact, so the subsequent lift cannot commit the path.
    moxi_app_input(MOXI_APP_ACTION, 126, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 786, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 788, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 793, 1, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 40, 201, 345);
    const int preview_count = getenv("MOXI_BENCH_SPIRAL") ? 4096 : 1;
    clock_t spiral_start = clock();
    for (int i=0; i<preview_count; ++i) {
        moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 40, 341+i%16, 345);
        (void)frame(0);
        assert(!ink_records && cubic_count >= 96 && cubic_count <= 1024 && !path_closures);
        assert(ink_keys == moxi_ink_command_mask(MOXI_INK_COMMAND_ESCAPE));
    }
    if (preview_count > 1)
        printf("%d spiral previews CPU ms %.3f\n",preview_count,
               1000.0*(clock()-spiral_start)/CLOCKS_PER_SEC);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_END, 40, 341, 345);
    assert(!frame(0) && !ink_records && !cubic_count);
    moxi_app_reset();
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 126, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 41, 60, 170);
    moxi_app_input(MOXI_HOST_TOUCH_END, 41, 60, 170);
    assert(!frame(0) && !ink_records);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 42, 300, 350);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 42, 80, 200);
    assert(!frame(0) && !ink_records && cubic_count == 8);
    moxi_app_input(MOXI_HOST_TOUCH_END, 42, 80, 200);
    assert(!frame(0) && gold_shapes == 1 && ink_records == 2 && cubic_count == 8);
    assert(ink_journal[1][0] == 10 && ink_journal[1][2] == 1);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && !cubic_count);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && cubic_count == 8);
    moxi_app_input(MOXI_APP_ACTION, 147, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 148, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 149, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 43, 90, 450);
    moxi_app_input(MOXI_HOST_TOUCH_END, 43, 220, 455);
    assert(!frame(0) && ink_records == 5 && ink_journal[4][2] == 0);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 8 && gold_shapes == 1);
    // Spectrum scrubbing stages a color. Apply is one reversible command.
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 44, 190, 275);
    moxi_app_input(MOXI_HOST_TOUCH_END, 44, 190, 275);
    assert(!frame(0) && well_color == 0xE69D23FF);
    moxi_app_input(MOXI_APP_ACTION, 150, 0x003344, 0);
    moxi_app_input(MOXI_APP_ACTION, 150, 0x004477, 0);
    assert(!frame(0) && well_color == 0x004477FF && gold_shapes == 1 && ink_records == 5);
    moxi_app_input(MOXI_APP_ACTION, 151, 0, 0);
    assert(!frame(0) && gold_shapes == 0 && ink_records == 6 && ink_journal[5][0] == 13);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && gold_shapes == 1);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && gold_shapes == 0);
    moxi_app_input(MOXI_APP_ACTION, 118, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 45, 30, 140);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 45, 350, 140);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 45, 350, 610);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 45, 30, 610);
    moxi_app_input(MOXI_HOST_TOUCH_END, 45, 30, 140);
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 150, 0xE69D23, 0);
    moxi_app_input(MOXI_APP_ACTION, 151, 0, 0);
    assert(!frame(0) && gold_shapes == 1 && ink_records == 9 && ink_journal[8][0] == 13);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && gold_shapes == 1);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && gold_shapes == 0);
    // Right-to-left box deletes both shapes as one history step.
    assert(!(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DELETE)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_BOX, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 46, 350, 610);
    moxi_app_input(MOXI_HOST_TOUCH_UPDATE, 46, 330, 580);
    moxi_app_input(MOXI_HOST_TOUCH_END, 46, 30, 140);
    assert(!frame(0) && (ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DELETE)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_DELETE, 0, 0);
    assert(!frame(0) && !cubic_count && ink_records == 11 && ink_journal[10][0] == 3 && ink_lengths[10] == 9);
    moxi_app_input(MOXI_APP_ACTION, 153, 0, 0);
    assert(!frame(0) && ink_records == 11);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && !cubic_count);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_count == 8);
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 47, 190, 275);
    moxi_app_input(MOXI_HOST_TOUCH_END, 47, 190, 275);
    moxi_app_input(MOXI_APP_ACTION, 153, 0, 0);
    assert(!frame(0) && !cubic_count && ink_records == 13 && ink_lengths[12] == 5);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_count == 8);
    moxi_app_input(MOXI_APP_ACTION, 152, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 48, 30, 140);
    moxi_app_input(MOXI_HOST_TOUCH_END, 48, 350, 610);
    assert(!frame(0));
    moxi_app_input(MOXI_APP_ACTION, 155, 0, 0);
    assert(!frame(0) && cubic_count == 16 && ink_records == 15 && ink_journal[14][0] == 15);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == 16);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_count == 8);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && cubic_count == 16);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_BOX, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 49, 30, 140);
    moxi_app_input(MOXI_HOST_TOUCH_END, 49, 350, 610);
    assert(!frame(0) && (ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DUPLICATE)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_DUPLICATE, 0, 0);
    assert(!frame(0) && cubic_count == 32 && ink_records == 18);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    assert(!frame(0) && !(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DELETE)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_PEN, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 50, 220, 245);
    moxi_app_input(MOXI_HOST_TOUCH_END, 50, 220, 245);
    assert(!frame(0) && ink_records == 18 && (ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_ESCAPE)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    assert(!frame(0) && ink_records == 18 && !(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_ESCAPE)));
    // Transforming only previews the selection. Identity and cancel do
    // not consume history. Copy records the new author paths in one group.
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_BOX, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 51, 30, 140);
    moxi_app_input(MOXI_HOST_TOUCH_END, 51, 350, 610);
    assert(!frame(0) && (ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DUPLICATE)));
    moxi_app_input(MOXI_APP_ACTION, 159, 0, 0);
    assert(!frame(0) && ink_records == 18 && ink_keys == moxi_ink_command_mask(MOXI_INK_COMMAND_ESCAPE));
    // Preview an angled mirror on the touch surface. Leaving it must
    // preserve the rotation pivot, selection, and available history.
    moxi_app_input(MOXI_APP_ACTION, 709, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 51, 145, 280);
    moxi_app_input(MOXI_HOST_TOUCH_END, 51, 145, 280);
    moxi_app_input(MOXI_APP_ACTION, 718, .25f, 0);
    assert(!frame(0) && ink_records == 18 && cubic_count > 32);
    moxi_app_input(MOXI_APP_ACTION, 170, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 165, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 164, 0, 0);
    assert(!frame(0) && ink_records == 18);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    assert(!frame(0) && cubic_count == 32);
    moxi_app_input(MOXI_APP_ACTION, 159, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 160, .625f, 0);
    moxi_app_input(MOXI_APP_ACTION, 167, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 162, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 164, 0, 0);
    assert(!frame(0) && ink_records == 19 && ink_journal[18][0] == 15);
    int after_turn = cubic_count;
    assert(after_turn > 32);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && cubic_count == after_turn);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_count == 32);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && cubic_count == after_turn);
    // Admission happens before mutation. A refused copy, delete, drag and
    // history command must leave both the selected objects and redo intact.
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && cubic_count == 32);
    int saved_count = ink_records;
    ink_room = 24;
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && cubic_count == 32 && ink_records == saved_count);
    assert(strstr(ink_notice, "Edit too large"));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_BOX, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 52, 30, 140);
    moxi_app_input(MOXI_HOST_TOUCH_END, 52, 350, 610);
    assert(!frame(0) && (ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DUPLICATE)));
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_DUPLICATE, 0, 0);
    assert(!frame(0) && cubic_count == 32 && ink_records == saved_count);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_DELETE, 0, 0);
    assert(!frame(0) && cubic_count == 32 && ink_records == saved_count);
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DUPLICATE));
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 53, 190, 360);
    moxi_app_input(MOXI_HOST_TOUCH_END, 53, 170, 320);
    assert(!frame(0) && cubic_count == 32 && ink_records == saved_count);
    ink_room = 25;
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && cubic_count == after_turn && ink_records == saved_count+1);
    assert(strstr(ink_notice, "Drawing nearly full"));
    ink_records = ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0));
    // Initial header 32+24, two xy pairs and a flat nib 11+16+4+24.
    ink_room = 110;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 54, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_END, 54, 109, 199);
    assert(!frame(0) && !ink_points && !ink_records && strstr(ink_notice, "Edit too large"));
    ink_room = 111;
    ink_admission = MIQ_BUSY;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 55, 100, 180);
    moxi_app_input(MOXI_HOST_TOUCH_END, 55, 109, 199);
    assert(!frame(0) && !ink_points && !ink_records && strstr(ink_notice, "Retry"));
    ink_admission = MIQ_ACCEPTED;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 56, 100, 380);
    moxi_app_input(MOXI_HOST_TOUCH_END, 56, 109, 399);
    assert(!frame(0) && ink_points == 2 && ink_records == 2);
    assert(ink_lengths[1] == 31 && ink_journal[1][0] == 81 && ink_journal[1][2] == 30);
    moxi_app_input(MOXI_APP_ACTION, 130, 0, 0);
    assert(!frame(0) && !strcmp(ink_counts, "1 mark · 1 layer"));
    assert(!strcmp(ink_capacity, "Journal <1 KiB left"));
    ink_room = INT64_MAX;
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && ink_points == 2 && ink_records == 2);
    // Refusing a replacement stroke after Undo must preserve Redo.
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && !ink_points && ink_records == 3);
    ink_room = 54;
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 56, 120, 380);
    moxi_app_input(MOXI_HOST_TOUCH_END, 56, 129, 399);
    assert(!frame(0) && !ink_points && ink_records == 3 && strstr(ink_notice, "Edit too large"));
    ink_room = INT64_MAX;
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && ink_points == 2 && ink_records == 4 && first_ink_x == 100);
    // Restore the two-record fixture for the following history checks.
    ink_records = 2;
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && ink_points == 2);
    // Radial preview never changes history. A queued slider event cannot
    // mutate a building draft. Cancel discards every staged rotation.
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_BOX, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 57, 70, 350);
    moxi_app_input(MOXI_HOST_TOUCH_END, 57, 140, 435);
    assert(!frame(0) && ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DUPLICATE));
    moxi_app_input(MOXI_APP_ACTION, 159, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 171, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 60, 220, 255);
    moxi_app_input(MOXI_HOST_TOUCH_END, 60, 220, 255);
    moxi_app_input(MOXI_APP_ACTION, 704, .5f, 0);
    moxi_app_input(MOXI_APP_ACTION, 705, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 706, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 172, 1, 0);
    assert(!frame(0) && ink_records == 2 && ink_keys == moxi_ink_command_mask(MOXI_INK_COMMAND_ESCAPE));
    moxi_app_input(MOXI_APP_ACTION, 164, 0, 0);
    assert(frame(0) && ink_records == 2);
    moxi_app_input(MOXI_APP_SHORTCUT, MOXI_INK_COMMAND_ESCAPE, 0, 0);
    assert(!frame(0) && ink_records == 2 && ink_points == 2);
    moxi_app_input(MOXI_APP_ACTION, 159, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 171, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 172, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 174, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 164, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 172, 1, 0);
    assert(frame(0) && ink_records == 2);
    assert(frame(0) && ink_records == 2);
    assert(!frame(0) && ink_records == 3 && ink_points == 8 && ink_journal[2][0] == 15);
    ink_cursor = 0;
    moxi_app_reset();
    assert(!frame(0) && ink_points == 8);
    moxi_app_input(MOXI_APP_ACTION, 101, 0, 0);
    assert(!frame(0) && ink_points == 2);
    moxi_app_input(MOXI_APP_ACTION, 102, 0, 0);
    assert(!frame(0) && ink_points == 8);
#ifndef moxi_host_begin_ink_layer
    // A middle path changes while both sides of the stack stay cached.
    // Compare cold, warm, abandoned publication and direct rendering.
    import_cursor = ink_cursor = ink_records = 0;
    streamed_size = snprintf(streamed_svg, sizeof streamed_svg,
        "<svg xmlns='http://www.w3.org/2000/svg' width='402' height='662'>"
        "<path fill='#E69D23' d='M20 20h5v5h-5Z'/>"
        "<path fill='#E69D23' d='M60 150h280v250h-280Z'/></svg>");
    assert(moxi_app_import_paths(42) && ink_records == 4);
    surround_path = 1;
    ink_records = 1003;
    ink_cursor = 0;
    moxi_app_reset();
    ticks = 0;
    while (frame(0)) assert(++ticks <= 128);
    assert(gold_shapes == 1001);
    moxi_app_input(MOXI_APP_ACTION, 117, 0, 0);
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 41, 60, 268);
    moxi_app_input(MOXI_HOST_TOUCH_END, 41, 60, 268);
    frame(0);
    moxi_app_input(MOXI_APP_ACTION, 175, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 323, 0, 0);
    moxi_app_input(MOXI_APP_ACTION, 489, 0, 0);
    cache_enabled = 1;
    ticks = 0;
    while (frame(0)) assert(++ticks <= 16);
    assert(cache_position == 500 && active_committed == 500);
    // No force from a pressure-capable tablet differs from a missing axis.
    moxi_app_input(MOXI_APP_ACTION, 500, 0, 0);
    for (int measured = 0; measured <= 1; ++measured) {
        MoxiInkSample contact = {.pointer_id=81,.sample_id=10,.timestamp=2,.x=160,.y=268,
            .phase=MOXI_INK_BEGIN,.pressure=0,.flags=MOXI_INK_PENCIL | (measured ? MOXI_INK_PRESSURE : 0)};
        moxi_app_ink_input(&contact);
        contact.phase=MOXI_INK_UPDATE;
        contact.y=328;
        contact.sample_id++;
        moxi_app_ink_input(&contact);
        contact.pressure=1;
        contact.flags |= MOXI_INK_PREDICTED;
        moxi_app_ink_input(&contact);
        contact.flags &= ~MOXI_INK_PREDICTED;
        contact.phase=MOXI_INK_END;
        moxi_app_ink_input(&contact);
        assert(!frame(0) && (cubic_count > 0) == !measured);
    }
    moxi_app_input(MOXI_HOST_TOUCH_BEGIN, 43, 160, 268);
    moxi_app_input(MOXI_HOST_TOUCH_END, 43, 160, 328);
    assert(!frame(0) && gold_shapes == 1 && cubic_count > 0);
    fail_publish = 1;
    assert(!frame(0) && gold_shapes == 501 && cubic_count > 0);
    cache_enabled = fail_publish = 0;
    moxi_app_input(MOXI_APP_MEMORY_PRESSURE, 0, 0, 0);
    assert(!frame(0) && gold_shapes == 1001 && cubic_count > 0);
    moxi_app_input(MOXI_APP_ACTION, 324, 0, 0);
    assert(!frame(0) && gold_shapes == 1001 && cubic_count == 0);
    surround_path = 0;
    ink_cursor = ink_records = 0;
    puts("Passed isolated warp cache, failed publication, direct drawing and cancellation");
#endif
    puts("Portable drawing ABI, capacity, radial, transform, Pen copy, keyboard, mirror, box, delete, recolor, shapes, ordinary SVG, Bezier, fills, layers, shortcuts, lasso, culling, replay and damaged-tail tests passed");
#elif MOXI_TEST_FORM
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
#if MOXI_TEST_COUNTER || MOXI_TEST_SPRING
#if MOXI_TEST_COUNTER
    expected_value_height = 52;
#endif
    moxi_app_frame(568, 320, 0, 21, 0);
    assert(action_bottom > 0 && action_bottom <= 320 - 21 && screen_extent == 320);
    moxi_app_frame(568, 240, 10, 21, 0);
    assert(screen_extent > 240 && screen_extent >= action_bottom + 21);
#if MOXI_TEST_COUNTER
    expected_value_height = 84;
#endif
    frame(0);
    assert(screen_extent == 874);
#endif
    for (selected = 0; selected < 2; selected++) {
        moxi_app_destroy();
        moxi_app_destroy();
        assert(frame(0) == 0);
    }
    return 0;
}
