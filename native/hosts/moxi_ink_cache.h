#ifndef MOXI_INK_CACHE_H
#define MOXI_INK_CACHE_H

#include <CoreGraphics/CoreGraphics.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MoxiInkCache MoxiInkCache;
/* Zero-initialize at a stable address once per window. All surfaces use the same viewport.
 * Primary holds the bottom of the stack. Auxiliary holds either a separate
 * active layer or the upper stack. Overlay is only needed for both at once.
 * Split can hold a prefix inside a group while auxiliary holds its suffix.
 * All slots share 96 MiB. An idle slot can keep only its published image.
 * Slots belong to the set. Do not move it or destroy its slots separately. */
typedef enum {
    MOXI_INK_PRIMARY, MOXI_INK_AUXILIARY, MOXI_INK_OVERLAY, MOXI_INK_SPLIT, MOXI_INK_SURFACE_COUNT
} MoxiInkSurface;
typedef struct {
    MoxiInkCache *slots[MOXI_INK_SURFACE_COUNT];
    double width, height, scale;
    uint64_t epoch;
    int disable_overlay;
} MoxiInkSurfaces;

/* Acquire immediately before begin, outside any open cache pair. NULL means
 * draw directly. A pressure warning disables the third and fourth images.
 * Reacquire after a change of viewport or epoch. Only one pair per set. */
MoxiInkCache *moxi_ink_surface(MoxiInkSurfaces *set, MoxiInkSurface role,
    double width, double height, double scale, uint64_t epoch);
void moxi_ink_surfaces_purge(MoxiInkSurfaces *set);
void moxi_ink_surfaces_pressure(MoxiInkSurfaces *set);
void moxi_ink_surfaces_destroy(MoxiInkSurfaces *set);

typedef void (*MoxiInkDrawRangeFn)(void *context, CGContextRef target,
                                 uint64_t first, uint64_t count);

typedef enum {
    MOXI_INK_CACHE_INVALID = -1,
    MOXI_INK_CACHE_EMPTY = 0,
    MOXI_INK_CACHE_HIT = 1,
    MOXI_INK_CACHE_APPENDED = 2,
    MOXI_INK_CACHE_REBUILT = 3,
    MOXI_INK_CACHE_BYPASS = 4
} MoxiInkCacheResult;

typedef struct {
    uint64_t pixel_bytes;
    uint64_t reserved_bytes;
    uint64_t peak_reserved_bytes;
    uint64_t committed_count;
    uint64_t rebuilds;
    uint64_t appends;
    uint64_t hits;
    uint64_t bypasses;
} MoxiInkCacheStats;

typedef struct {
    CGContextRef context;
    uint64_t first;
    uint64_t count;
} MoxiInkCacheUpdate;

/* One cache per retained range per window; caller serializes access. Byte limit covers owned pixel
 * storage plus a conservative equal-sized image snapshot reserve. It excludes
 * CoreGraphics metadata, destination backing storage and document geometry.
 * Zero limit is a supported repaint-only baseline. No document is retained. */
MoxiInkCache *moxi_ink_cache_create(uint64_t byte_limit);
void moxi_ink_cache_destroy(MoxiInkCache *cache);
void moxi_ink_cache_purge(MoxiInkCache *cache);
MoxiInkCacheStats moxi_ink_cache_stats(const MoxiInkCache *cache);
/* Closed, valid image only. Caller has finished all display work and changes
 * ordinal units, preserving pixels. Epoch+expected count guard stale owners.
 * A rejected relabel makes no change. Access remains serialized per cache. */
int moxi_ink_cache_relabel(MoxiInkCache *cache, uint64_t epoch,
    uint64_t expected, uint64_t logical_count);

/* Always pair a successful begin with end, including HIT/EMPTY/BYPASS. Render
 * only update.first..first+count into update.context between them. Its graphics
 * state is saved/restored by the pair. When count is zero, context can be
 * NULL. The target must remain alive until end.
 * begin returns INVALID without opening a pair on invalid/nested calls.
 * end returns INVALID on image snapshot allocation failure after purging; the
 * caller must repaint the full committed range directly in that rare case.
 * Do not purge or destroy inside a pair. These functions never reenter clients.
 */
MoxiInkCacheResult moxi_ink_cache_begin(MoxiInkCache *cache, CGContextRef target,
    double width, double height, double scale, uint64_t content_epoch,
    uint64_t committed_count, MoxiInkCacheUpdate *update);
MoxiInkCacheResult moxi_ink_cache_end(MoxiInkCache *cache);
/* Publish a partial prefix after drawing through completed (exclusive).
 * A later begin at the same epoch resumes at that ordinal. Never split a
 * transparency group. Invalid completion invalidates the whole cache. */
MoxiInkCacheResult moxi_ink_cache_end_prefix(MoxiInkCache *cache, uint64_t completed);

/* Points use a top-left origin with y increasing downward. Destination must
 * already have that coordinate system, at the supplied pixel scale. The
 * viewport starts at (0,0). Draw transformed viewport geometry in the returned
 * context; do not rely on an extra camera CTM installed only on the target.
 * width/height/scale form an exact cache signature. Bump content_epoch whenever
 * an existing committed stroke changes (including undo/redo, camera pan/zoom,
 * paper offset/fit, style or document changes). Count shrink also invalidates.
 * Append preserves the prefix. This applies to both the paired and wrapper API.
 * draw_range must render each requested range independently and balance its
 * graphics state. It receives a transparent layer, never the paper background.
 * Paint active/predicted ink AFTER this function; never include it in count.
 * A budget/allocation miss purges the cache and draws all strokes directly.
 * Pixel equality is with repainting into an equivalent transparent layer;
 * compositing onto opaque paper can introduce normal premultiplication rounding.
 * Raster storage uses premultiplied RGBA8 DeviceRGB; a different destination
 * color space may introduce color conversion. No physical display is implied.
 */
MoxiInkCacheResult moxi_ink_cache_draw(MoxiInkCache *cache, CGContextRef target,
    double width, double height, double scale, uint64_t content_epoch,
    uint64_t committed_count, MoxiInkDrawRangeFn draw_range, void *context);

#ifdef __cplusplus
}
#endif
#endif
