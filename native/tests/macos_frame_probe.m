// Compile this in place of the normal host object so the probe can inspect
// the exact command stream consumed by every AppKit draw, including mid-frame.
#import "../macos_window.m"
#import <objc/runtime.h>

static IMP probe_original_draw;
static int probe_draws;
static int probe_blank_draws;
static int probe_min_lines, probe_min_rects;

static void probe_draw(id canvas, SEL selector, NSRect dirty) {
    probe_draws++;
    if (moxi_custom_line_count < probe_min_lines || moxi_custom_rect_count < probe_min_rects)
        probe_blank_draws++;
    ((void (*)(id, SEL, NSRect))probe_original_draw)(canvas, selector, dirty);
}

void moxi_draw_probe_install(int min_lines, int min_rects) {
    Method method = class_getInstanceMethod(MoxiCanvasView.class, @selector(drawRect:));
    if (!probe_original_draw)
        probe_original_draw = method_setImplementation(method, (IMP)probe_draw);
    probe_min_lines = min_lines;
    probe_min_rects = min_rects;
    probe_draws = 0;
    probe_blank_draws = 0;
}

int moxi_draw_probe_draw_count(void) { return probe_draws; }
int moxi_draw_probe_blank_count(void) { return probe_blank_draws; }
int moxi_draw_probe_pending(void) { return moxi_canvas.needsDisplay ? 1 : 0; }
