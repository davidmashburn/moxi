/* Weak Metal bridge stubs for portable hosts that do not link macos_metal.o. */

#include <stdint.h>

#define MOXI_METAL_WEAK __attribute__((weak))

MOXI_METAL_WEAK int moxi_metal_available(void) { return 0; }
MOXI_METAL_WEAK int moxi_metal_init(int width, int height) {
    (void)width;
    (void)height;
    return 0;
}
MOXI_METAL_WEAK int moxi_metal_resize(int width, int height) {
    (void)width;
    (void)height;
    return 0;
}
MOXI_METAL_WEAK void moxi_metal_shutdown(void) {}
MOXI_METAL_WEAK void moxi_metal_begin(float r, float g, float b, float a) {
    (void)r;
    (void)g;
    (void)b;
    (void)a;
}
MOXI_METAL_WEAK void moxi_metal_end(void) {}
MOXI_METAL_WEAK int moxi_metal_copy_rgba(uint8_t *dst, int width, int height) {
    (void)dst;
    (void)width;
    (void)height;
    return 0;
}
MOXI_METAL_WEAK int64_t moxi_metal_checksum(void) { return 0; }
MOXI_METAL_WEAK int moxi_metal_frame_count_value(void) { return 0; }
MOXI_METAL_WEAK int moxi_metal_vertex_count_value(void) { return 0; }