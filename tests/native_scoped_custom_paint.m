/* Python scenes retain primitive order and clip independently of controls. */
#import "../native/macos_window.m"
#include <assert.h>

static NSBitmapImageRep *render(void) {
    NSBitmapImageRep *image = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:100 pixelsHigh:100
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSDeviceRGBColorSpace bitmapFormat:0 bytesPerRow:0 bitsPerPixel:0];
    memset(image.bitmapData, 0, image.bytesPerRow * image.pixelsHigh);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:image]];
    moxi_draw_custom_commands_uncached();
    [NSGraphicsContext restoreGraphicsState];
    return image;
}

static NSColor *pixel(NSBitmapImageRep *image, int x, int y) {
    return [[image colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
}

int main(void) {
    @autoreleasepool {
        moxi_window_begin_scoped_custom_paint();
        moxi_window_set_custom_clip(0, 0, 40, 100);
        moxi_window_add_custom_line(0, 50, 100, 50, 1, 0, 0, 1, 8);
        moxi_window_seal_custom_paint();
        moxi_window_add_custom_rect(20, 0, 80, 100, 0, 1, 0, 1, 0, 0, 0, 0, 0);
        moxi_window_seal_custom_paint();
        moxi_window_set_custom_clip(60, 0, 30, 100);
        moxi_window_add_custom_rect(0, 0, 100, 100, 0, 0, 1, 1, 0, 0, 0, 0, 0);
        moxi_window_seal_custom_paint();
        NSBitmapImageRep *image = render();
        assert(pixel(image, 10, 50).redComponent > .9);
        assert(pixel(image, 30, 50).greenComponent > .9 && pixel(image, 30, 50).redComponent < .1);
        assert(pixel(image, 50, 50).alphaComponent < .1);
        assert(pixel(image, 70, 50).blueComponent > .9);
        assert(pixel(image, 95, 50).alphaComponent < .1);
        assert(moxi_current_context()->scopedCustomSlices.length / sizeof(MoxiCustomSlice) == 3);

        moxi_window_begin_scoped_custom_paint();
        for (int i = 0; i < 200; i++) {
            moxi_window_set_custom_clip(i % 2 ? 0 : 10, 0, 90, 100);
            moxi_window_add_custom_rect(0, 0, 100, 100, 1, 0, 0, 1, 0, 0, 0, 0, 0);
            moxi_window_seal_custom_paint();
        }
        assert(moxi_current_context()->scopedCustomSlices.length / sizeof(MoxiCustomSlice) == 200);
        moxi_window_add_custom_rect(0, 0, 100, 100, 1, 0, 0, 1, 0, 0, 0, 0, 0);
        moxi_window_seal_custom_paint();
        assert(moxi_current_context()->scopedCustomSlices.length / sizeof(MoxiCustomSlice) == 200);
        assert(moxi_command_overflow_count == 0);
        moxi_window_begin_custom_paint();
        assert(!moxi_current_context()->scopedCustomPaint);
        assert(moxi_current_context()->scopedCustomSlices.length == 0);
        puts("Native custom paint order, per-node clipping, dynamic slice capacity and legacy reset: PASS");
    }
}
