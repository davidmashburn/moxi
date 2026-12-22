#ifndef MOXI_MATH_SCENE_PAINT_H
#define MOXI_MATH_SCENE_PAINT_H

#include <CoreGraphics/CoreGraphics.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Replay the current math scene command list into an immediate CGContext. */
void moxi_math_paint_scene(CGContextRef context);

/* Portable host: paint into moxi_host_paint_context() after Mojo fills commands. */
void moxi_host_math_flush(void);

/* Hosted iOS: math editor semantics collected during scene replay. */
void moxi_math_semantics_reset(void);
uint32_t moxi_math_semantic_count(void);
void moxi_math_semantic_rect(
    uint32_t index,
    const char **label,
    const char **value,
    float *x,
    float *y,
    float *w,
    float *h
);

#ifdef __cplusplus
}
#endif

#endif