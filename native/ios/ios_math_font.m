/* Portable CoreText + HarfBuzz MATH adapter for iOS hosts. UI-thread confined. */
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>
#include <hb.h>
#include <hb-ot.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include "../math/math_scene_paint.h"

static CTFontRef math_font;
static hb_font_t *hb_font;
static unsigned upem;
static NSMutableArray<NSDictionary *> *commands;
static NSMutableArray<NSDictionary *> *semantics;
static NSMutableArray<NSDictionary *> *scene_regions;
static int scene_region;
static NSString *composition = @"";
static CGRect composition_rect;
static NSMutableArray<NSDictionary *> *input_events;
static NSDictionary *current_event;

static NSDictionary *scene_region_dict(NSUInteger index) {
    return index < scene_regions.count ? scene_regions[index] : scene_regions.lastObject;
}

static void scene_region_transform(NSDictionary *region, CGRect *clip_out, float *ox, float *oy,
                                   float *scale) {
    *clip_out =
        CGRectMake([region[@"x"] floatValue], [region[@"y"] floatValue], [region[@"w"] floatValue],
                   [region[@"h"] floatValue]);
    *ox = [region[@"ox"] floatValue];
    *oy = [region[@"oy"] floatValue];
    *scale = [region[@"scale"] floatValue];
}

static void set_fill(CGContextRef ctx, int tone) {
    CGFloat r = 0.12, g = 0.17, b = 0.24, a = 1;
    if (tone == 4)
        r = 0.13, g = 0.53, b = 0.42, a = 0.17;
    else if (tone == 1)
        r = 0.20, g = 0.55, b = 0.96, a = 0.23;
    else if (tone == 2)
        r = 0.85, g = 0.18, b = 0.18, a = 1;
    else if (tone == 3)
        r = 0.12, g = 0.45, b = 0.85, a = 1;
    CGContextSetRGBFillColor(ctx, r, g, b, a);
    CGContextSetRGBStrokeColor(ctx, r, g, b, a);
}

void moxi_math_paint_scene(CGContextRef ctx) {
    if (!ctx || !commands) return;
    NSUInteger region_count = scene_regions.count ? scene_regions.count : 1;
    for (NSUInteger region_index = 0; region_index < region_count; region_index++) {
        NSDictionary *region = scene_region_dict(region_index);
        float ox, oy, scale;
        CGRect region_clip;
        scene_region_transform(region, &region_clip, &ox, &oy, &scale);
        CGContextSaveGState(ctx);
        CGContextClipToRect(ctx, region_clip);
        if ([region[@"opaque"] boolValue]) {
            CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
            CGContextFillRect(ctx, region_clip);
        }
        CGContextTranslateCTM(ctx, ox, oy);
        CGContextScaleCTM(ctx, scale, scale);
        for (NSDictionary *d in commands) {
            if ([d[@"region"] unsignedIntValue] != region_index) continue;
            int kind = [d[@"kind"] intValue];
            float x = [d[@"x"] floatValue], y = [d[@"y"] floatValue];
            float w = [d[@"w"] floatValue], h = [d[@"h"] floatValue];
            int tone = [d[@"tone"] intValue];
            set_fill(ctx, tone);
            if (kind == 0 && math_font) {
                CGFloat pt = h > 0.f ? h : (w > 0.f ? w : 32.f);
                CTFontRef font = CTFontCreateCopyWithAttributes(math_font, pt, NULL, NULL);
                CGGlyph glyph = (CGGlyph)[d[@"glyph"] unsignedIntValue];
                CGPoint zero = CGPointZero;
                CGContextSaveGState(ctx);
                CGContextTranslateCTM(ctx, x, y);
                CGContextScaleCTM(ctx, 1, -1);
                CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
                CTFontDrawGlyphs(font, &glyph, &zero, 1, ctx);
                CGContextRestoreGState(ctx);
                CFRelease(font);
            } else if (kind == 1) {
                CGContextFillRect(ctx, CGRectMake(x, y, w, h));
            } else {
                CGContextSetLineWidth(ctx, 1);
                CGContextStrokeRect(ctx, CGRectMake(x, y, w, h));
            }
        }
        if (region_index == 0 && composition.length) {
            UIFont *font = [UIFont systemFontOfSize:20];
            NSDictionary *attrs = @{
                NSFontAttributeName : font,
                NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle),
                NSForegroundColorAttributeName : [UIColor systemBlueColor]
            };
            [composition drawInRect:composition_rect withAttributes:attrs];
        }
        CGContextRestoreGState(ctx);
    }
}

extern CGContextRef moxi_host_paint_context(void);

void moxi_host_math_flush(void) {
    CGContextRef ctx = moxi_host_paint_context();
    if (ctx) moxi_math_paint_scene(ctx);
}

static hb_buffer_t *shape_buffer;

int32_t moxi_math_font_is_open(void) { return (math_font && hb_font) ? 1 : 0; }

static int32_t open_math_font_at_path(const char *path) {
    if (path == NULL || path[0] == '\0') return 0;
    NSString *resolved = [NSString stringWithUTF8String:path];
    if (resolved == nil || resolved.length == 0) return 0;
    NSURL *url = [NSURL fileURLWithPath:resolved];
    CGDataProviderRef provider = CGDataProviderCreateWithURL((__bridge CFURLRef)url);
    if (!provider) return 0;
    CGFontRef cg = CGFontCreateWithDataProvider(provider);
    CGDataProviderRelease(provider);
    if (!cg) return 0;
    math_font = CTFontCreateWithGraphicsFont(cg, 1000, NULL, NULL);
    CGFontRelease(cg);
    hb_blob_t *blob = hb_blob_create_from_file_or_fail(path);
    if (!blob) {
        CFRelease(math_font);
        math_font = NULL;
        return 0;
    }
    hb_face_t *face = hb_face_create(blob, 0);
    hb_blob_destroy(blob);
    if (!hb_ot_math_has_data(face)) {
        hb_face_destroy(face);
        CFRelease(math_font);
        math_font = NULL;
        return 0;
    }
    upem = hb_face_get_upem(face);
    hb_font = hb_font_create(face);
    hb_face_destroy(face);
    hb_ot_font_set_funcs(hb_font);
    hb_font_set_scale(hb_font, upem, upem);
    commands = [NSMutableArray array];
    semantics = [NSMutableArray array];
    scene_regions = [NSMutableArray array];
    input_events = [NSMutableArray array];
    return 1;
}

int32_t moxi_math_font_open(const char *path) {
    if (math_font && hb_font) return 1;
    if (open_math_font_at_path(path)) return 1;
    @autoreleasepool {
        NSString *bundled =
            [[NSBundle mainBundle] pathForResource:@"STIXTwoMath-Regular" ofType:@"otf"];
        if (bundled.length > 0 && open_math_font_at_path(bundled.UTF8String)) return 1;
    }
    return 0;
}

void moxi_math_font_close(void) {
    if (shape_buffer) {
        hb_buffer_destroy(shape_buffer);
        shape_buffer = NULL;
    }
    commands = nil;
    scene_regions = nil;
    input_events = nil;
    current_event = nil;
    composition = @"";
    if (hb_font) hb_font_destroy(hb_font);
    if (math_font) CFRelease(math_font);
    hb_font = NULL;
    math_font = NULL;
}

float moxi_math_constant(int32_t index, float size) {
    if (!hb_font || index < 0 || index > 55) return 0;
    int value = hb_ot_math_get_constant(hb_font, (hb_ot_math_constant_t)index);
    if (index == 0 || index == 1 || index == 55) return value / 100.f;
    return value * size / upem;
}

int32_t moxi_math_glyph(int32_t codepoint) {
    hb_codepoint_t glyph = 0;
    if (hb_font) hb_font_get_nominal_glyph(hb_font, (hb_codepoint_t)codepoint, &glyph);
    return (int32_t)glyph;
}

float moxi_math_metric(int32_t glyph, float size, int32_t metric) {
    if (!hb_font) return 0;
    hb_glyph_extents_t e = {0};
    hb_font_get_glyph_extents(hb_font, (hb_codepoint_t)glyph, &e);
    float value = 0;
    switch (metric) {
    case 0:
        value = hb_font_get_glyph_h_advance(hb_font, (hb_codepoint_t)glyph);
        break;
    case 1:
        value = e.y_bearing;
        break;
    case 2:
        value = -e.y_bearing - e.height;
        break;
    case 3:
        value = e.x_bearing;
        break;
    case 4:
        value = e.width;
        break;
    case 5:
        value = hb_ot_math_get_glyph_italics_correction(hb_font, (hb_codepoint_t)glyph);
        break;
    }
    return value * size / upem;
}

int32_t moxi_math_shape(const char *text) {
    if (!hb_font || text == NULL) return 0;
    if (shape_buffer) hb_buffer_destroy(shape_buffer);
    shape_buffer = hb_buffer_create();
    hb_buffer_add_utf8(shape_buffer, text, -1, 0, -1);
    hb_buffer_set_direction(shape_buffer, HB_DIRECTION_LTR);
    hb_buffer_guess_segment_properties(shape_buffer);
    hb_shape(hb_font, shape_buffer, NULL, 0);
    return (int32_t)hb_buffer_get_length(shape_buffer);
}

float moxi_math_shaped(int32_t index, int32_t field, float size) {
    unsigned count = 0;
    hb_glyph_info_t *info = hb_buffer_get_glyph_infos(shape_buffer, &count);
    hb_glyph_position_t *pos = hb_buffer_get_glyph_positions(shape_buffer, &count);
    if (index < 0 || (unsigned)index >= count) return 0;
    switch (field) {
    case 0:
        return (float)info[index].codepoint;
    case 1:
        return pos[index].x_advance * size / upem;
    case 2:
        return pos[index].x_offset * size / upem;
    case 3:
        return -pos[index].y_offset * size / upem;
    case 4:
        return (float)info[index].cluster;
    }
    return 0;
}

static hb_codepoint_t pieces[1024];
static float offsets[1024];
static unsigned piece_count;
static float stretch_height;

int32_t moxi_math_stretch(int32_t glyph, float size, float target) {
    piece_count = 0;
    stretch_height = 0;
    hb_ot_math_glyph_variant_t variants[128];
    unsigned count = 128;
    hb_ot_math_get_glyph_variants(hb_font, (hb_codepoint_t)glyph, HB_DIRECTION_TTB, 0, &count,
                                  variants);
    for (unsigned i = 0; i < count; i++) {
        float height = variants[i].advance * size / upem;
        if (height >= target) {
            pieces[0] = variants[i].glyph;
            offsets[0] = 0;
            piece_count = 1;
            stretch_height = height;
            return 1;
        }
    }
    hb_ot_math_glyph_part_t parts[128];
    count = 128;
    hb_position_t italic;
    hb_ot_math_get_glyph_assembly(hb_font, (hb_codepoint_t)glyph, HB_DIRECTION_TTB, 0, &count, parts,
                                  &italic);
    if (!count) {
        pieces[0] = glyph;
        offsets[0] = 0;
        piece_count = 1;
        stretch_height = moxi_math_metric(glyph, size, 1) + moxi_math_metric(glyph, size, 2);
        return 1;
    }
    float overlap = hb_ot_math_get_min_connector_overlap(hb_font, HB_DIRECTION_TTB) * size / upem;
    unsigned repeats = 1;
    for (; repeats < 128; repeats++) {
        float length = 0;
        unsigned n = 0;
        for (unsigned j = 0; j < count; j++) {
            unsigned times = (parts[j].flags & HB_OT_MATH_GLYPH_PART_FLAG_EXTENDER) ? repeats : 1;
            length += times * parts[j].full_advance * size / upem;
            n += times;
        }
        length -= (n - 1) * overlap;
        if (length >= target) {
            stretch_height = length;
            break;
        }
    }
    if (repeats == 128) return 0;
    float cursor = stretch_height;
    for (unsigned j = 0; j < count; j++) {
        unsigned times = (parts[j].flags & HB_OT_MATH_GLYPH_PART_FLAG_EXTENDER) ? repeats : 1;
        for (unsigned k = 0; k < times; k++) {
            if (piece_count >= 1024) return 0;
            float advance = parts[j].full_advance * size / upem;
            pieces[piece_count] = parts[j].glyph;
            offsets[piece_count] = cursor - advance;
            piece_count++;
            cursor -= advance - overlap;
        }
    }
    return (int32_t)piece_count;
}

float moxi_math_piece(int32_t index, int32_t field) {
    if (index < 0 || (unsigned)index >= piece_count) return 0;
    return field == 0 ? (float)pieces[index] : field == 1 ? offsets[index] : stretch_height;
}

static void scene_push_region(float x, float y, float w, float h, float ox, float oy, float scale,
                              int32_t opaque) {
    if (!scene_regions) scene_regions = [NSMutableArray array];
    [scene_regions addObject:@{
        @"x" : @(x),
        @"y" : @(y),
        @"w" : @(w),
        @"h" : @(h),
        @"ox" : @(ox),
        @"oy" : @(oy),
        @"scale" : @(scale),
        @"opaque" : @(opaque != 0)
    }];
    scene_region = (int)scene_regions.count - 1;
}

void moxi_math_semantics_reset(void) {
    if (!semantics) semantics = [NSMutableArray array];
    [semantics removeAllObjects];
}

void moxi_math_scene_begin(float x, float y, float w, float h, float ox, float oy, float scale) {
    [commands removeAllObjects];
    composition = @"";
    if (!scene_regions) scene_regions = [NSMutableArray array];
    [scene_regions removeAllObjects];
    /* Chrome already painted the canvas well; avoid an opaque clear that can
     * disturb CoreText replay on UIKit bitmap contexts. */
    scene_push_region(x, y, w, h, ox, oy, scale, 0);
}

void moxi_math_scene_region(float x, float y, float w, float h, float ox, float oy, float scale,
                            int32_t opaque) {
    scene_push_region(x, y, w, h, ox, oy, scale, opaque);
}

void moxi_math_scene_item(int32_t kind, int32_t glyph, float x, float y, float w, float h,
                          int32_t tone) {
    @autoreleasepool {
        [commands addObject:@{
            @"kind" : @(kind),
            @"glyph" : @(glyph),
            @"x" : @(x),
            @"y" : @(y),
            @"w" : @(w),
            @"h" : @(h),
            @"tone" : @(tone),
            @"region" : @(scene_region)
        }];
    }
}

void moxi_math_semantic(const char *label, const char *value, float x, float y, float w, float h) {
    if (label == NULL || strncmp(label, "empty slot", 10) != 0) return;
    if (!semantics) semantics = [NSMutableArray array];
    NSDictionary *region = scene_region_dict((NSUInteger)scene_region);
    float ox, oy, scale;
    CGRect region_clip;
    scene_region_transform(region, &region_clip, &ox, &oy, &scale);
    CGRect r = CGRectMake(x, y, w, h);
    r.origin.x = ox + r.origin.x * scale;
    r.origin.y = oy + r.origin.y * scale;
    r.size.width *= scale;
    r.size.height *= scale;
    @autoreleasepool {
        [semantics addObject:@{
            @"label" : [NSString stringWithUTF8String:label],
            @"value" : [NSString stringWithUTF8String:value],
            @"rect" : [NSValue valueWithCGRect:r],
        }];
    }
}

uint32_t moxi_math_semantic_count(void) { return (uint32_t)semantics.count; }

void moxi_math_semantic_rect(
    uint32_t index,
    const char **label,
    const char **value,
    float *x,
    float *y,
    float *w,
    float *h
) {
    if (label) *label = "";
    if (value) *value = "";
    if (x) *x = 0.f;
    if (y) *y = 0.f;
    if (w) *w = 0.f;
    if (h) *h = 0.f;
    if (index >= semantics.count) return;
    NSDictionary *semantic = semantics[index];
    if (label) *label = [semantic[@"label"] UTF8String];
    if (value) *value = [semantic[@"value"] UTF8String];
    CGRect r = [semantic[@"rect"] CGRectValue];
    if (x) *x = (float)r.origin.x;
    if (y) *y = (float)r.origin.y;
    if (w) *w = (float)r.size.width;
    if (h) *h = (float)r.size.height;
}

void moxi_math_composition(const char *text, float x, float y) {
    composition = [NSString stringWithUTF8String:text];
    composition_rect = CGRectMake(x, y, 250, 40);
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

int32_t moxi_math_input_poll(void) {
    if (!input_events.count) {
        current_event = nil;
        return 0;
    }
    current_event = input_events[0];
    [input_events removeObjectAtIndex:0];
    return [current_event[@"kind"] intValue];
}

int32_t moxi_math_input_field(int32_t field) {
    if (!current_event) return 0;
    NSString *key = field == 0 ? @"key" : field == 1 ? @"modifiers" : field == 2 ? @"start"
                                                          : field == 3 ? @"end"
                                                                       : @"repeat";
    return [current_event[key] intValue];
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