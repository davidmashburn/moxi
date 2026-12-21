/* CoreGraphics scene-path replay for the portable app host paint cycle. */

#include "moxi_app.h"
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>

__attribute__((weak)) void moxi_host_math_flush(void) {}
__attribute__((weak)) void moxi_math_semantics_reset(void) {}
__attribute__((weak)) uint32_t moxi_math_semantic_count(void) { return 0; }
__attribute__((weak)) void moxi_math_semantic_rect(
    uint32_t index,
    const char **label,
    const char **value,
    float *x,
    float *y,
    float *w,
    float *h
) {
    (void)index;
    if (label) *label = "";
    if (value) *value = "";
    if (x) *x = 0.f;
    if (y) *y = 0.f;
    if (w) *w = 0.f;
    if (h) *h = 0.f;
}

/* Host supplies the active immediate-mode graphics context (UIKit/AppKit). */
extern CGContextRef moxi_host_paint_context(void);

static CGMutablePathRef moxi_scene_path;

static void scene_release_path(void) {
    if (moxi_scene_path) {
        CGPathRelease(moxi_scene_path);
        moxi_scene_path = NULL;
    }
}

static double rgba_channel(uint32_t rgba, int shift) {
    return ((rgba >> shift) & 255) / 255.0;
}

void moxi_host_path_begin(void) {
    scene_release_path();
    moxi_scene_path = CGPathCreateMutable();
}

void moxi_host_path_move(float x, float y) {
    if (!moxi_scene_path) return;
    CGPathMoveToPoint(moxi_scene_path, NULL, x, y);
}

void moxi_host_path_line(float x, float y) {
    if (!moxi_scene_path) return;
    CGPathAddLineToPoint(moxi_scene_path, NULL, x, y);
}

void moxi_host_path_quad(float cx, float cy, float x, float y) {
    if (!moxi_scene_path) return;
    CGPathAddQuadCurveToPoint(moxi_scene_path, NULL, cx, cy, x, y);
}

void moxi_host_path_cubic(float c1x, float c1y, float c2x, float c2y, float x, float y) {
    if (!moxi_scene_path) return;
    CGPathAddCurveToPoint(moxi_scene_path, NULL, c1x, c1y, c2x, c2y, x, y);
}

void moxi_host_path_close(void) {
    if (!moxi_scene_path) return;
    CGPathCloseSubpath(moxi_scene_path);
}

void moxi_host_path_paint(uint32_t fill_rgba, float fill_alpha, uint32_t stroke_rgba,
                          float stroke_width, float stroke_alpha) {
    CGContextRef context = moxi_host_paint_context();
    if (!context || !moxi_scene_path) {
        scene_release_path();
        return;
    }
    if (fill_alpha > 0.0001f && (fill_rgba & 255)) {
        CGContextAddPath(context, moxi_scene_path);
        CGContextSetRGBFillColor(
            context, rgba_channel(fill_rgba, 24), rgba_channel(fill_rgba, 16),
            rgba_channel(fill_rgba, 8), fminf(1.f, fmaxf(0.f, fill_alpha)));
        CGContextFillPath(context);
    }
    if (stroke_width > 0.f && stroke_alpha > 0.0001f && (stroke_rgba & 255)) {
        CGContextAddPath(context, moxi_scene_path);
        CGContextSetRGBStrokeColor(
            context, rgba_channel(stroke_rgba, 24), rgba_channel(stroke_rgba, 16),
            rgba_channel(stroke_rgba, 8), fminf(1.f, fmaxf(0.f, stroke_alpha)));
        CGContextSetLineWidth(context, stroke_width);
        CGContextStrokePath(context);
    }
    scene_release_path();
}

void moxi_host_stroke_rounded_rect(float x, float y, float w, float h, float radius,
                                   float width, uint32_t rgba) {
    CGContextRef context = moxi_host_paint_context();
    if (!context || w <= 0.f || h <= 0.f || width <= 0.f) return;
    CGRect rect = CGRectMake(x, y, w, h);
    CGContextSetRGBStrokeColor(
        context, rgba_channel(rgba, 24), rgba_channel(rgba, 16), rgba_channel(rgba, 8),
        rgba_channel(rgba, 0));
    CGContextSetLineWidth(context, width);
    if (radius > 0.f) {
        CGPathRef path = CGPathCreateWithRoundedRect(rect, radius, radius, NULL);
        CGContextAddPath(context, path);
        CGPathRelease(path);
    } else {
        CGContextAddRect(context, rect);
    }
    CGContextStrokePath(context);
}

void moxi_host_linear_gradient(float x, float y, float w, float h, float x1, float y1,
                               float x2, float y2, uint32_t start_rgba, uint32_t end_rgba,
                               float opacity) {
    CGContextRef context = moxi_host_paint_context();
    if (!context || w <= 0.f || h <= 0.f) return;
    CGFloat components[] = {
        rgba_channel(start_rgba, 24), rgba_channel(start_rgba, 16),
        rgba_channel(start_rgba, 8), rgba_channel(start_rgba, 0) * opacity,
        rgba_channel(end_rgba, 24), rgba_channel(end_rgba, 16),
        rgba_channel(end_rgba, 8), rgba_channel(end_rgba, 0) * opacity,
    };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGContextSaveGState(context);
    CGContextClipToRect(context, CGRectMake(x, y, w, h));
    CGContextDrawLinearGradient(context, gradient, CGPointMake(x1, y1), CGPointMake(x2, y2), 0);
    CGContextRestoreGState(context);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}