#include "moxi_ink_cache.h"

#include <math.h>
#include <stddef.h>
#include <stdlib.h>

static const uint64_t window_budget = UINT64_C(96) * 1024 * 1024;

struct MoxiInkCache {
    MoxiInkSurfaces *owner;
    MoxiInkSurface role;
    CGContextRef bitmap;
    CGImageRef published_image;
    void *pixels;
    size_t pixel_width;
    size_t pixel_height;
    double width;
    double height;
    double scale;
    uint64_t epoch;
    uint64_t byte_limit;
    CGContextRef pending_target;
    CGContextRef pending_context;
    uint64_t pending_count;
    uint64_t pending_epoch;
    MoxiInkCacheResult pending_result;
    int valid_prefix;
    int failed;
    MoxiInkCacheStats stats;
};

MoxiInkCache *moxi_ink_cache_create(uint64_t byte_limit) {
    MoxiInkCache *cache = calloc(1, sizeof(*cache));
    if (cache) cache->byte_limit = byte_limit;
    return cache;
}

// Identical cache hits reuse one image. Creating a fresh CGImage on every
// frame can grow Core Graphics' own image caches even when pixels never change.
static void release_snapshot(MoxiInkCache *cache) {
    if (cache->published_image) CGImageRelease(cache->published_image);
    cache->published_image = NULL;
}

// A published snapshot survives its bitmap. Only drop writable storage
// between pairs. A later append can resume from the snapshot's pixels.
static void release_bitmap(MoxiInkCache *cache) {
    if (cache->bitmap) CGContextRelease(cache->bitmap);
    free(cache->pixels);
    cache->bitmap = NULL;
    cache->pixels = NULL;
    cache->stats.reserved_bytes = cache->published_image ? cache->stats.pixel_bytes : 0;
}

void moxi_ink_cache_purge(MoxiInkCache *cache) {
    if (!cache) return;
    release_snapshot(cache);
    release_bitmap(cache);
    cache->pixel_width = 0;
    cache->pixel_height = 0;
    cache->width = cache->height = cache->scale = 0;
    cache->valid_prefix = 0;
    cache->failed = 0;
    cache->stats.pixel_bytes = 0;
    cache->stats.committed_count = 0;
}

// Once a full direct frame has been shown, restarting a progressive fill
// could make committed marks disappear. Retry on a viewport or epoch change,
// or when the owner explicitly purges this cache.
static void remember_failure(MoxiInkCache *cache, double width, double height,
                             double scale, uint64_t epoch) {
    moxi_ink_cache_purge(cache);
    cache->width = width;
    cache->height = height;
    cache->scale = scale;
    cache->epoch = epoch;
    cache->failed = 1;
}

void moxi_ink_cache_destroy(MoxiInkCache *cache) {
    moxi_ink_cache_purge(cache);
    free(cache);
}

MoxiInkCacheStats moxi_ink_cache_stats(const MoxiInkCache *cache) {
    return cache ? cache->stats : (MoxiInkCacheStats){0};
}

void moxi_ink_surfaces_purge(MoxiInkSurfaces *set) {
    for (size_t i = 0; i < MOXI_INK_SURFACE_COUNT; ++i)
        moxi_ink_cache_purge(set->slots[i]);
}

void moxi_ink_surfaces_pressure(MoxiInkSurfaces *set) {
    set->disable_overlay = 1;
    moxi_ink_surfaces_purge(set);
}

void moxi_ink_surfaces_destroy(MoxiInkSurfaces *set) {
    for (size_t i = 0; i < MOXI_INK_SURFACE_COUNT; ++i)
        moxi_ink_cache_destroy(set->slots[i]);
    *set = (MoxiInkSurfaces){0};
}

static int pair_open(const MoxiInkSurfaces *set) {
    for (unsigned i = 0; i < MOXI_INK_SURFACE_COUNT; ++i)
        if (set->slots[i] && set->slots[i]->pending_target) return 1;
    return 0;
}

static int eligible(const MoxiInkSurfaces *set, MoxiInkSurface role) {
    if (role < MOXI_INK_OVERLAY) return 1;
    // Each retained range needs a snapshot. Only one can be written at
    // a time, so its bitmap can share the remaining space with other roles.
    unsigned buffers = role == MOXI_INK_SPLIT ? 5 : 4;
    return !set->disable_overlay &&
        ceil(set->width * set->scale) * ceil(set->height * set->scale)
            <= window_budget / (4 * buffers);
}

MoxiInkCache *moxi_ink_surface(MoxiInkSurfaces *set, MoxiInkSurface role,
        double width, double height, double scale, uint64_t epoch) {
    if (!set || pair_open(set) || (unsigned)role >= MOXI_INK_SURFACE_COUNT ||
        !isfinite(width) || !isfinite(height) ||
        !isfinite(scale) || width <= 0 || height <= 0 || scale <= 0) return NULL;
    // Discard all old-size bitmaps before creating even the first new one.
    if (set->width != width || set->height != height || set->scale != scale) {
        moxi_ink_surfaces_purge(set);
        set->width = width;
        set->height = height;
        set->scale = scale;
    } else if (set->epoch != epoch) {
        // When layers change, old work may no longer have a consumer.
        moxi_ink_cache_purge(set->slots[MOXI_INK_AUXILIARY]);
        moxi_ink_cache_purge(set->slots[MOXI_INK_OVERLAY]);
        moxi_ink_cache_purge(set->slots[MOXI_INK_SPLIT]);
    }
    set->epoch = epoch;
    if (!eligible(set, role)) return NULL;
    if (!set->slots[role]) set->slots[role] = moxi_ink_cache_create(window_budget / 2);
    MoxiInkCache *cache = set->slots[role];
    if (cache) {
        cache->owner = set;
        cache->role = role;
    }
    return cache;
}

static void draw_range_saved(CGContextRef target, MoxiInkDrawRangeFn draw_range,
    void *context, uint64_t first, uint64_t count) {
    if (!count) return;
    CGContextSaveGState(target);
    draw_range(context, target, first, count);
    CGContextRestoreGState(target);
}

// Charge the incoming pair for a complete bitmap and snapshot, replacing
// any snapshot it already owns. Prefer keeping the primary writable for ink.
static int make_room(MoxiInkCache *cache, uint64_t bytes) {
    MoxiInkSurfaces *set = cache->owner;
    if (!set) return 1;
    uint64_t total = 2 * bytes;
    for (unsigned i = 0; i < MOXI_INK_SURFACE_COUNT; ++i) {
        MoxiInkCache *other = set->slots[i];
        if (other && other != cache) total += other->stats.reserved_bytes;
    }
    for (int i = MOXI_INK_SURFACE_COUNT - 1; i >= 0 && total > window_budget; --i) {
        MoxiInkCache *other = set->slots[i];
        if (!other || other == cache || !other->bitmap || !other->published_image) continue;
        release_bitmap(other);
        total -= other->stats.pixel_bytes;
    }
    return total <= window_budget;
}

static int allocate_bitmap(MoxiInkCache *cache, double width, double height, double scale) {
    double pixel_width = ceil(width * scale), pixel_height = ceil(height * scale);
    // Keep casts and byte products defined even for malformed viewport sizes.
    if (!isfinite(pixel_width) || !isfinite(pixel_height) ||
        pixel_width < 1 || pixel_height < 1 ||
        pixel_width > (double)(SIZE_MAX / 8) || pixel_height > (double)(SIZE_MAX / 8)) return 0;
    size_t pw = (size_t)pixel_width, ph = (size_t)pixel_height;
    size_t row = pw * 4;
    if (ph > SIZE_MAX / row) return 0;
    size_t bytes = row * ph;
    if (bytes > cache->byte_limit / 2 || !make_room(cache, bytes)) return 0;
    void *pixels = calloc(1, bytes);
    if (!pixels) return 0;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    if (!space) { free(pixels); return 0; }
    CGContextRef bitmap = CGBitmapContextCreate(pixels, pw, ph, 8, row, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!bitmap) { free(pixels); return 0; }
    cache->bitmap = bitmap;
    cache->pixels = pixels;
    cache->pixel_width = pw;
    cache->pixel_height = ph;
    cache->width = width;
    cache->height = height;
    cache->scale = scale;
    cache->stats.pixel_bytes = bytes;
    cache->stats.reserved_bytes = bytes * UINT64_C(2);
    if (cache->stats.reserved_bytes > cache->stats.peak_reserved_bytes)
        cache->stats.peak_reserved_bytes = cache->stats.reserved_bytes;
    if (cache->published_image) {
        // Restore before installing the top-left transform, including any
        // fractional viewport padding. Copy replaces alpha instead of blending.
        CGContextSaveGState(bitmap);
        CGContextSetBlendMode(bitmap, kCGBlendModeCopy);
        CGContextSetInterpolationQuality(bitmap, kCGInterpolationNone);
        CGContextDrawImage(bitmap, CGRectMake(0, 0, pw, ph), cache->published_image);
        CGContextRestoreGState(bitmap);
    }
    CGContextTranslateCTM(bitmap, 0, ph);
    CGContextScaleCTM(bitmap, scale, -scale);
    return 1;
}

MoxiInkCacheResult moxi_ink_cache_begin(MoxiInkCache *cache, CGContextRef target,
    double width, double height, double scale, uint64_t epoch,
    uint64_t count, MoxiInkCacheUpdate *update) {
    if (!cache || cache->pending_target || !target || !update ||
        !isfinite(width) || !isfinite(height) ||
        !isfinite(scale) || width <= 0 || height <= 0 || scale <= 0)
        return MOXI_INK_CACHE_INVALID;
    MoxiInkSurfaces *set = cache->owner;
    if (set && (pair_open(set) || set->width != width || set->height != height ||
                set->scale != scale || set->epoch != epoch || !eligible(set, cache->role)))
        return MOXI_INK_CACHE_INVALID;
    *update = (MoxiInkCacheUpdate){0};
    MoxiInkCacheResult result;
    if (!count) {
        moxi_ink_cache_purge(cache);
        result = MOXI_INK_CACHE_EMPTY;
        goto ready;
    }
    int signature_changed = cache->width != width || cache->height != height || cache->scale != scale;
    if (signature_changed || (cache->failed && cache->epoch != epoch))
        moxi_ink_cache_purge(cache);
    int rebuild = !cache->valid_prefix || cache->epoch != epoch ||
                  count < cache->stats.committed_count;
    if (!rebuild && count == cache->stats.committed_count) {
        ++cache->stats.hits;
        result = MOXI_INK_CACHE_HIT;
        goto ready;
    }
    if (rebuild) release_snapshot(cache);
    if (cache->failed || (!cache->bitmap && !allocate_bitmap(cache, width, height, scale))) {
        if (!cache->failed) remember_failure(cache, width, height, scale, epoch);
        ++cache->stats.bypasses;
        result = MOXI_INK_CACHE_BYPASS;
        update->context = target;
        update->count = count;
        goto ready;
    }
    update->context = cache->bitmap;
    if (rebuild) {
        CGContextClearRect(cache->bitmap, CGRectMake(0, 0,
            cache->pixel_width / scale, cache->pixel_height / scale));
        update->count = count;
        ++cache->stats.rebuilds;
        result = MOXI_INK_CACHE_REBUILT;
    } else {
        release_snapshot(cache);
        update->first = cache->stats.committed_count;
        update->count = count - cache->stats.committed_count;
        ++cache->stats.appends;
        result = MOXI_INK_CACHE_APPENDED;
    }
ready:
    cache->pending_target = target;
    cache->pending_context = update->context;
    cache->pending_count = count;
    cache->pending_epoch = epoch;
    cache->pending_result = result;
    if (update->context) CGContextSaveGState(update->context);
    return result;
}

MoxiInkCacheResult moxi_ink_cache_end(MoxiInkCache *cache) {
    return moxi_ink_cache_end_prefix(cache, cache ? cache->pending_count : 0);
}

MoxiInkCacheResult moxi_ink_cache_end_prefix(MoxiInkCache *cache, uint64_t completed) {
    if (!cache || !cache->pending_target) return MOXI_INK_CACHE_INVALID;
    CGContextRef target = cache->pending_target;
    MoxiInkCacheResult result = cache->pending_result;
    cache->pending_target = NULL;
    if (cache->pending_context) CGContextRestoreGState(cache->pending_context);
    cache->pending_context = NULL;
    if (result == MOXI_INK_CACHE_EMPTY || result == MOXI_INK_CACHE_BYPASS) return result;
    uint64_t first = result == MOXI_INK_CACHE_REBUILT ? 0 : cache->stats.committed_count;
    if (completed < first || completed > cache->pending_count) {
        moxi_ink_cache_purge(cache);
        return MOXI_INK_CACHE_INVALID;
    }
    cache->epoch = cache->pending_epoch;
    cache->stats.committed_count = completed;
    cache->valid_prefix = 1;
    if (!cache->published_image) cache->published_image = CGBitmapContextCreateImage(cache->bitmap);
    CGImageRef image = cache->published_image;
    if (!image) {
        remember_failure(cache, cache->width, cache->height, cache->scale, cache->epoch);
        return MOXI_INK_CACHE_INVALID;
    }
    CGContextSaveGState(target);
    CGContextSetAlpha(target, 1);
    CGContextSetBlendMode(target, kCGBlendModeNormal);
    CGContextSetInterpolationQuality(target, kCGInterpolationNone);
    double image_width = cache->pixel_width / cache->scale;
    double image_height = cache->pixel_height / cache->scale;
    CGContextTranslateCTM(target, 0, image_height);
    CGContextScaleCTM(target, 1, -1);
    CGContextDrawImage(target, CGRectMake(0, 0, image_width, image_height), image);
    CGContextRestoreGState(target);
    return result;
}


int moxi_ink_cache_relabel(MoxiInkCache *cache, uint64_t epoch,
        uint64_t expected, uint64_t logical_count) {
    if (!cache || cache->pending_target || !cache->valid_prefix || cache->failed ||
        cache->epoch != epoch || cache->stats.committed_count != expected ||
        !logical_count || logical_count > expected) return 0;
    cache->stats.committed_count = logical_count;
    return 1;
}

MoxiInkCacheResult moxi_ink_cache_draw(MoxiInkCache *cache, CGContextRef target,
    double width, double height, double scale, uint64_t epoch,
    uint64_t count, MoxiInkDrawRangeFn draw_range, void *context) {
    if (!draw_range || !target) return MOXI_INK_CACHE_INVALID;
    if (!cache) {
        draw_range_saved(target, draw_range, context, 0, count);
        return MOXI_INK_CACHE_BYPASS;
    }
    MoxiInkCacheUpdate update;
    MoxiInkCacheResult result = moxi_ink_cache_begin(cache, target, width, height,
        scale, epoch, count, &update);
    if (result == MOXI_INK_CACHE_INVALID) return result;
    if (update.count) draw_range(context, update.context, update.first, update.count);
    result = moxi_ink_cache_end(cache);
    if (result == MOXI_INK_CACHE_INVALID) {
        draw_range_saved(target, draw_range, context, 0, count);
        return MOXI_INK_CACHE_BYPASS;
    }
    return result;
}
