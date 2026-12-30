#include "../native/hosts/moxi_ink_cache.h"
#include <assert.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

_Static_assert(sizeof(MoxiInkCacheUpdate) == 24, "Mojo update size");
_Static_assert(offsetof(MoxiInkCacheUpdate, context) == 0, "context offset");
_Static_assert(offsetof(MoxiInkCacheUpdate, first) == 8, "first offset");
_Static_assert(offsetof(MoxiInkCacheUpdate, count) == 16, "count offset");

typedef struct {
    CGContextRef cg;
    unsigned char *pixels;
    size_t width, height, bytes;
    double scale;
} Surface;

typedef struct {
    double width, height;
    unsigned palette;
    uint64_t calls, drawn;
} Fixture;

static Surface surface(double width, double height, double scale) {
    Surface s = {.width = (size_t)ceil(width * scale), .height = (size_t)ceil(height * scale), .scale = scale};
    s.bytes = s.width * s.height * 4;
    s.pixels = calloc(1, s.bytes);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    s.cg = CGBitmapContextCreate(s.pixels, s.width, s.height, 8, s.width * 4,
        space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    assert(s.cg);
    CGContextTranslateCTM(s.cg, 0, s.height);
    CGContextScaleCTM(s.cg, scale, -scale);
    return s;
}

static void clear(Surface *s) {
    CGContextClearRect(s->cg, CGRectMake(0, 0, s->width / s->scale, s->height / s->scale));
}

static void dispose(Surface *s) {
    CGContextRelease(s->cg);
    free(s->pixels);
}

static void strokes(void *context, CGContextRef cg, uint64_t first, uint64_t count) {
    Fixture *f = context;
    ++f->calls;
    f->drawn += count;
    CGContextSetLineCap(cg, kCGLineCapRound);
    CGContextSetLineJoin(cg, kCGLineJoinRound);
    for (uint64_t i = first; i < first + count; ++i) {
        double x = 12 + ((i * 73) % 997) / 997.0 * (f->width - 40);
        double y = 12 + ((i * 127) % 991) / 991.0 * (f->height - 40);
        double r = ((i * 13 + f->palette * 31) % 251) / 250.0;
        double g = ((i * 37 + f->palette * 67) % 251) / 250.0;
        double b = ((i * 53 + f->palette * 19) % 251) / 250.0;
        double alpha = 0.15 + (i % 7) * 0.1;
        CGContextSetRGBStrokeColor(cg, r, g, b, alpha);
        CGContextSetLineWidth(cg, 0.5 + (i % 9) * 0.25);
        CGContextBeginPath(cg);
        CGContextMoveToPoint(cg, x, y);
        for (unsigned p = 1; p < 20; ++p)
            CGContextAddLineToPoint(cg, x + p * 0.8, y + sin(p * 0.7 + i) * 4);
        CGContextStrokePath(cg);
    }
}

static void equal(const Surface *a, const Surface *b, const char *label) {
    assert(a->bytes == b->bytes);
    if (memcmp(a->pixels, b->pixels, a->bytes)) {
        for (size_t i = 0; i < a->bytes; ++i) if (a->pixels[i] != b->pixels[i]) {
            fprintf(stderr, "%s differs at pixel %zu,%zu channel %zu: %u vs %u\n", label,
                (i / 4) % a->width, i / (a->width * 4), i % 4, a->pixels[i], b->pixels[i]);
            break;
        }
        abort();
    }
}

static void reference(Surface *s, Fixture *f, uint64_t count) {
    clear(s);
    CGContextSaveGState(s->cg);
    strokes(f, s->cg, 0, count);
    CGContextRestoreGState(s->cg);
}

static void paired(MoxiInkCache *cache, Surface *s, Fixture *f, uint64_t epoch,
    uint64_t count, MoxiInkCacheResult expected, uint64_t first, uint64_t requested) {
    clear(s);
    MoxiInkCacheUpdate update;
    assert(moxi_ink_cache_begin(cache, s->cg, f->width, f->height, s->scale,
        epoch, count, &update) == expected);
    assert(update.first == first && update.count == requested);
    if (update.count) strokes(f, update.context, update.first, update.count);
    assert(moxi_ink_cache_end(cache) == expected);
}

static double now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec * 1e-9;
}

static double median(double *values, unsigned count) {
    for (unsigned i = 1; i < count; ++i) for (unsigned j = i; j && values[j] < values[j - 1]; --j) {
        double tmp = values[j]; values[j] = values[j - 1]; values[j - 1] = tmp;
    }
    return values[count / 2];
}

static void verify(double scale, double width, double height) {
    Fixture f = {.width = width, .height = height};
    Surface cached = surface(width, height, scale), full = surface(width, height, scale);
    uint64_t limit = (uint64_t)cached.bytes * 2;
    MoxiInkCache *cache = moxi_ink_cache_create(limit);
    assert(cache);
    paired(cache, &cached, &f, 1, 0, MOXI_INK_CACHE_EMPTY, 0, 0);
    assert(moxi_ink_cache_stats(cache).reserved_bytes == 0);
    equal(&cached, &full, "empty transparent");
    reference(&full, &f, 999);
    paired(cache, &cached, &f, 1, 999, MOXI_INK_CACHE_REBUILT, 0, 999);
    equal(&cached, &full, "cold 999");
    reference(&full, &f, 1000);
    paired(cache, &cached, &f, 1, 1000, MOXI_INK_CACHE_APPENDED, 999, 1);
    equal(&cached, &full, "append 1000");
    uint64_t before = f.drawn;
    paired(cache, &cached, &f, 1, 1000, MOXI_INK_CACHE_HIT, 0, 0);
    assert(f.drawn == before);
    equal(&cached, &full, "hit 1000");
    // Active ink is composited after committed ink and never enters the cache.
    CGContextSaveGState(cached.cg); strokes(&f, cached.cg, 1000, 1); CGContextRestoreGState(cached.cg);
    reference(&full, &f, 1001);
    equal(&cached, &full, "active overlay");
    assert(moxi_ink_cache_stats(cache).committed_count == 1000);
    reference(&full, &f, 1000);
    paired(cache, &cached, &f, 1, 1000, MOXI_INK_CACHE_HIT, 0, 0);
    equal(&cached, &full, "active overlay removed");
    reference(&full, &f, 400);
    paired(cache, &cached, &f, 1, 400, MOXI_INK_CACHE_REBUILT, 0, 400);
    equal(&cached, &full, "undo count shrink");
    f.palette = 3;
    reference(&full, &f, 400);
    paired(cache, &cached, &f, 2, 400, MOXI_INK_CACHE_REBUILT, 0, 400);
    equal(&cached, &full, "epoch content change");
    MoxiInkCacheStats stats = moxi_ink_cache_stats(cache);
    assert(stats.pixel_bytes == cached.bytes && stats.reserved_bytes == limit);
    assert(stats.peak_reserved_bytes <= limit);
    moxi_ink_cache_purge(cache);
    assert(moxi_ink_cache_stats(cache).reserved_bytes == 0);
    paired(cache, &cached, &f, 2, 400, MOXI_INK_CACHE_REBUILT, 0, 400);
    equal(&cached, &full, "purge rebuild");
    moxi_ink_cache_destroy(cache);
    cache = moxi_ink_cache_create(limit - 1);
    paired(cache, &cached, &f, 2, 400, MOXI_INK_CACHE_BYPASS, 0, 400);
    equal(&cached, &full, "budget bypass");
    clear(&cached);
    assert(moxi_ink_cache_draw(cache, cached.cg, width, height, scale, 2, 400,
        strokes, &f) == MOXI_INK_CACHE_BYPASS);
    equal(&cached, &full, "callback wrapper bypass");
    assert(moxi_ink_cache_stats(cache).reserved_bytes == 0);
    assert(moxi_ink_cache_stats(cache).peak_reserved_bytes == 0);
    moxi_ink_cache_destroy(cache);
    dispose(&cached); dispose(&full);
    printf("PASS pixels %.2fx %.2fx%.2f: empty, cold, append, hit, active, undo, epoch, purge, budget\n", scale, width, height);
}

static void benchmark(double scale) {
    Fixture f = {.width = 320, .height = 240};
    Surface s = surface(f.width, f.height, scale);
    MoxiInkCache *cache = moxi_ink_cache_create((uint64_t)s.bytes * 2);
    double repaint[9], hit[9], append[9], empty[9], empty_repaint[9];
    for (unsigned i = 0; i < 9; ++i) {
        double start = now(); reference(&s, &f, 1000); repaint[i] = now() - start;
        moxi_ink_cache_purge(cache);
        paired(cache, &s, &f, 1, 999, MOXI_INK_CACHE_REBUILT, 0, 999);
        start = now(); paired(cache, &s, &f, 1, 1000, MOXI_INK_CACHE_APPENDED, 999, 1); append[i] = now() - start;
        start = now(); paired(cache, &s, &f, 1, 1000, MOXI_INK_CACHE_HIT, 0, 0); hit[i] = now() - start;
        paired(cache, &s, &f, 1, 0, MOXI_INK_CACHE_EMPTY, 0, 0);
        start = now(); paired(cache, &s, &f, 1, 0, MOXI_INK_CACHE_EMPTY, 0, 0); empty[i] = now() - start;
        start = now(); reference(&s, &f, 0); empty_repaint[i] = now() - start;
    }
    printf("TIMING %.0fx median9 repaint1000=%.3fms append1+composite=%.3fms hit=%.3fms empty_cache=%.3fms empty_repaint=%.3fms reserve=%llu bytes\n",
        scale, median(repaint, 9) * 1e3, median(append, 9) * 1e3, median(hit, 9) * 1e3,
        median(empty, 9) * 1e3, median(empty_repaint, 9) * 1e3,
        (unsigned long long)((uint64_t)s.bytes * 2));
    moxi_ink_cache_destroy(cache); dispose(&s);
}

static void signature_and_isolation(void) {
    Fixture first = {.width = 160, .height = 120, .palette = 1};
    Fixture second = {.width = 160, .height = 120, .palette = 2};
    Surface one = surface(160, 120, 1), two = surface(160, 120, 2);
    Surface ref_one = surface(160, 120, 1), ref_two = surface(160, 120, 2);
    MoxiInkCache *a = moxi_ink_cache_create(4 * 1024 * 1024);
    MoxiInkCache *b = moxi_ink_cache_create(4 * 1024 * 1024);
    paired(a, &one, &first, 1, 1000, MOXI_INK_CACHE_REBUILT, 0, 1000);
    reference(&ref_one, &first, 1000); equal(&one, &ref_one, "window one");
    paired(b, &two, &second, 1, 1000, MOXI_INK_CACHE_REBUILT, 0, 1000);
    reference(&ref_two, &second, 1000); equal(&two, &ref_two, "window two");
    // Same cache, same point dimensions and epoch, different backing scale.
    paired(a, &two, &first, 1, 1000, MOXI_INK_CACHE_REBUILT, 0, 1000);
    reference(&ref_two, &first, 1000); equal(&two, &ref_two, "scale invalidation");
    paired(b, &two, &second, 1, 1000, MOXI_INK_CACHE_HIT, 0, 0);
    reference(&ref_two, &second, 1000); equal(&two, &ref_two, "window isolation hit");
    Surface resized = surface(178.25, 130.5, 2), ref_resized = surface(178.25, 130.5, 2);
    first.width = 178.25; first.height = 130.5;
    paired(a, &resized, &first, 1, 1000, MOXI_INK_CACHE_REBUILT, 0, 1000);
    reference(&ref_resized, &first, 1000); equal(&resized, &ref_resized, "resize invalidation");
    clear(&resized);
    MoxiInkCacheUpdate update;
    assert(moxi_ink_cache_begin(a, resized.cg, first.width, first.height, 2, 1, 1000,
        &update) == MOXI_INK_CACHE_HIT);
    assert(moxi_ink_cache_begin(a, resized.cg, first.width, first.height, 2, 1, 1000,
        &update) == MOXI_INK_CACHE_INVALID);
    assert(moxi_ink_cache_end(a) == MOXI_INK_CACHE_HIT);
    assert(moxi_ink_cache_end(a) == MOXI_INK_CACHE_INVALID);
    equal(&resized, &ref_resized, "nested call rejection");
    assert(moxi_ink_cache_begin(a, resized.cg, NAN, 120, 2, 1, 1000,
        &update) == MOXI_INK_CACHE_INVALID);
    clear(&resized);
    assert(moxi_ink_cache_begin(a, resized.cg, first.width, first.height, 2, 2, 1000,
        &update) == MOXI_INK_CACHE_REBUILT);
    strokes(&first, update.context, 0, 219);
    assert(moxi_ink_cache_end_prefix(a, 219) == MOXI_INK_CACHE_REBUILT);
    reference(&ref_resized, &first, 219);
    equal(&resized, &ref_resized, "partial presentation");
    paired(a, &resized, &first, 2, 1000, MOXI_INK_CACHE_APPENDED, 219, 781);
    reference(&ref_resized, &first, 1000);
    equal(&resized, &ref_resized, "resumed presentation");
    assert(moxi_ink_cache_begin(a, resized.cg, first.width, first.height, 2, 2, 1000,
        &update) == MOXI_INK_CACHE_HIT);
    assert(!moxi_ink_cache_relabel(a, 2, 1000, 12));
    assert(moxi_ink_cache_end_prefix(a, 999) == MOXI_INK_CACHE_INVALID);
    paired(a, &resized, &first, 2, 1000, MOXI_INK_CACHE_REBUILT, 0, 1000);
    assert(!moxi_ink_cache_relabel(NULL, 2, 1000, 12));
    assert(!moxi_ink_cache_relabel(a, 1, 1000, 12));
    assert(!moxi_ink_cache_relabel(a, 2, 999, 12));
    assert(!moxi_ink_cache_relabel(a, 2, 1000, 1001));
    assert(!moxi_ink_cache_relabel(a, 2, 1000, 0));
    assert(moxi_ink_cache_relabel(a, 2, 1000, 12));
    assert(moxi_ink_cache_stats(a).committed_count == 12);
    moxi_ink_cache_purge(a);
    assert(!moxi_ink_cache_relabel(a, 2, 12, 1));
    moxi_ink_cache_destroy(a); moxi_ink_cache_destroy(b);
    dispose(&one); dispose(&two); dispose(&ref_one); dispose(&ref_two);
    dispose(&resized); dispose(&ref_resized);
    puts("PASS same-cache scale/resize invalidation, per-window isolation, paired API rejection");
}

#ifdef MOXI_TEST_CACHE_ALLOCATION
static int refuse_bitmap, refuse_snapshot;

CGContextRef test_create_bitmap(void *data, size_t width, size_t height, size_t bits,
                               size_t row, CGColorSpaceRef space, uint32_t flags) {
    if (refuse_bitmap) { refuse_bitmap = 0; return NULL; }
    return CGBitmapContextCreate(data, width, height, bits, row, space, flags);
}

CGImageRef test_create_snapshot(CGContextRef context) {
    if (refuse_snapshot) { refuse_snapshot = 0; return NULL; }
    return CGBitmapContextCreateImage(context);
}

static void allocation_fallback(void) {
    Surface target = surface(64, 64, 1);
    Fixture art = {.width = 64, .height = 64};
    MoxiInkCache *cache = moxi_ink_cache_create(1024*1024);
    MoxiInkCacheUpdate update;
    refuse_bitmap = 1;
    paired(cache, &target, &art, 1, 20, MOXI_INK_CACHE_BYPASS, 0, 20);
    assert(!refuse_bitmap);
    paired(cache, &target, &art, 1, 30, MOXI_INK_CACHE_BYPASS, 0, 30);
    assert(!moxi_ink_cache_stats(cache).reserved_bytes);
    paired(cache, &target, &art, 2, 30, MOXI_INK_CACHE_REBUILT, 0, 30);
    refuse_snapshot = 1;
    assert(moxi_ink_cache_begin(cache, target.cg, 64, 64, 1, 2, 40, &update)
        == MOXI_INK_CACHE_APPENDED);
    assert(moxi_ink_cache_end_prefix(cache, 35) == MOXI_INK_CACHE_INVALID);
    assert(!refuse_snapshot && !moxi_ink_cache_stats(cache).reserved_bytes);
    paired(cache, &target, &art, 2, 40, MOXI_INK_CACHE_BYPASS, 0, 40);
    art.width = 63;
    paired(cache, &target, &art, 2, 40, MOXI_INK_CACHE_REBUILT, 0, 40);
    moxi_ink_cache_destroy(cache);
    dispose(&target);
    puts("PASS sticky allocation and publication fallback, epoch and viewport retries");
}
#endif

static uint64_t reserved(const MoxiInkSurfaces *set) {
    uint64_t total = 0;
    for (size_t i = 0; i < MOXI_INK_SURFACE_COUNT; ++i)
        total += moxi_ink_cache_stats(set->slots[i]).reserved_bytes;
    return total;
}

static const uint64_t cap = UINT64_C(96) * 1024 * 1024;

static void compact_layers(double w, double h, unsigned roles, unsigned buffers) {
    MoxiInkSurfaces set = {0};
    Surface displayed = surface(w, h, 2), full = surface(w, h, 2);
    Fixture art = {.width=w, .height=h};
    uint64_t count[MOXI_INK_SURFACE_COUNT] = {0};
    MoxiInkCacheUpdate update;
    for (unsigned i = 0; i < roles; ++i) {
        MoxiInkCache *cache = moxi_ink_surface(&set, (MoxiInkSurface)i, w, h, 2, 3);
        assert(cache);
        art.palette = i;
        count[i] = 80 + i;
        clear(&displayed);
        assert(moxi_ink_cache_begin(cache, displayed.cg, w, h, 2, 3, 200, &update)
               == MOXI_INK_CACHE_REBUILT);
        assert(reserved(&set) <= cap);
        // Neither a resize nor a second role may disturb this open pair.
        assert(!moxi_ink_surface(&set, MOXI_INK_PRIMARY, 128, 128, 1, 4));
        MoxiInkCacheUpdate nested;
        assert(moxi_ink_cache_begin(set.slots[0], displayed.cg, w, h, 2, 3, 1, &nested)
               == MOXI_INK_CACHE_INVALID);
        strokes(&art, update.context, 0, count[i]);
        assert(moxi_ink_cache_end_prefix(cache, count[i]) == MOXI_INK_CACHE_REBUILT);
        assert(reserved(&set) <= cap);
    }
    assert(reserved(&set) == buffers * displayed.bytes);
    double hits[9], thaw[9], append[9];
    for (unsigned run = 0; run < 9; ++run) {
        unsigned i = 0;
        while (i < roles && moxi_ink_cache_stats(set.slots[i]).reserved_bytes != displayed.bytes) ++i;
        assert(i < roles);
        art.palette = i;
        MoxiInkCache *cache = moxi_ink_surface(&set, (MoxiInkSurface)i, w, h, 2, 3);
        double t = now();
        paired(cache, &displayed, &art, 3, count[i], MOXI_INK_CACHE_HIT, 0, 0);
        hits[run] = now()-t;
        assert(moxi_ink_cache_stats(cache).reserved_bytes == displayed.bytes);
        reference(&full, &art, count[i]);
        equal(&displayed, &full, "retained snapshot");
        for (unsigned pass = 0; pass < 2; ++pass) {
            clear(&displayed);
            t = now();
            assert(moxi_ink_cache_begin(cache, displayed.cg, w, h, 2, 3, count[i]+2, &update)
                   == MOXI_INK_CACHE_APPENDED);
            assert(update.first == count[i] && update.count == 2 && reserved(&set) <= cap);
            strokes(&art, update.context, update.first, 1);
            ++count[i];
            assert(moxi_ink_cache_end_prefix(cache, count[i]) == MOXI_INK_CACHE_APPENDED);
            (pass ? append : thaw)[run] = now()-t;
            assert(reserved(&set) == buffers * displayed.bytes);
            reference(&full, &art, count[i]);
            equal(&displayed, &full, "resumed partial transparent strokes");
        }
    }
    printf("COMPACT %.2fx%.2f@2 %u layers %llu bytes median9 hit+clear=%.3fms "
           "restore+append=%.3fms writable+append=%.3fms\n", w, h, roles,
           (unsigned long long)reserved(&set), median(hits, 9)*1e3,
           median(thaw, 9)*1e3, median(append, 9)*1e3);

    // Even roles that have not been written since setup must still compose.
    for (unsigned role = 0; role < roles; ++role) {
        art.palette = role;
        paired(set.slots[role], &displayed, &art, 3, count[role], MOXI_INK_CACHE_HIT, 0, 0);
        reference(&full, &art, count[role]);
        equal(&displayed, &full, "all retained roles");
    }

    // Relabel a compact prefix without allocating or changing pixels.
    unsigned i = 0;
    while (i < roles && moxi_ink_cache_stats(set.slots[i]).reserved_bytes != displayed.bytes) ++i;
    assert(i < roles);
    art.palette = i;
    MoxiInkCache *cache = set.slots[i];
    assert(moxi_ink_cache_relabel(cache, 3, count[i], 20));
    paired(cache, &displayed, &art, 3, 20, MOXI_INK_CACHE_HIT, 0, 0);
    reference(&full, &art, count[i]);
    equal(&displayed, &full, "relabel without bitmap");
    paired(cache, &displayed, &art, 3, 10, MOXI_INK_CACHE_REBUILT, 0, 10);
    reference(&full, &art, 10);
    equal(&displayed, &full, "shrink after relabel");
#ifdef MOXI_TEST_CACHE_ALLOCATION
    for (i = 0; i < roles; ++i)
        if (moxi_ink_cache_stats(set.slots[i]).reserved_bytes == displayed.bytes) break;
    assert(i < roles);
    art.palette = i;
    cache = set.slots[i];
    refuse_snapshot = 1;
    assert(moxi_ink_cache_begin(cache, displayed.cg, w, h, 2, 3, count[i]+1, &update)
           == MOXI_INK_CACHE_APPENDED);
    assert(reserved(&set) <= cap && update.first == count[i]);
    strokes(&art, update.context, update.first, 1);
    assert(moxi_ink_cache_end(cache) == MOXI_INK_CACHE_INVALID);
    assert(!refuse_snapshot && !moxi_ink_cache_stats(cache).reserved_bytes);
    paired(cache, &displayed, &art, 3, count[i]+1, MOXI_INK_CACHE_BYPASS, 0, count[i]+1);
    reference(&full, &art, count[i]+1);
    equal(&displayed, &full, "publication fallback");
    moxi_ink_cache_purge(cache);
    paired(cache, &displayed, &art, 3, 20, MOXI_INK_CACHE_REBUILT, 0, 20);
    for (i = 0; i < roles; ++i)
        if (moxi_ink_cache_stats(set.slots[i]).reserved_bytes == displayed.bytes) break;
    assert(i < roles);
    art.palette = i;
    cache = set.slots[i];
    assert(moxi_ink_cache_relabel(cache, 3, moxi_ink_cache_stats(cache).committed_count, 5));
    refuse_bitmap = 1;
    paired(cache, &displayed, &art, 3, 5, MOXI_INK_CACHE_HIT, 0, 0);
    assert(refuse_bitmap);
    paired(cache, &displayed, &art, 3, 21, MOXI_INK_CACHE_BYPASS, 0, 21);
    assert(!refuse_bitmap && !moxi_ink_cache_stats(cache).reserved_bytes);
    reference(&full, &art, 21);
    equal(&displayed, &full, "allocation fallback");
    paired(cache, &displayed, &art, 3, 22, MOXI_INK_CACHE_BYPASS, 0, 22);
    moxi_ink_cache_purge(cache);
    paired(cache, &displayed, &art, 3, 10, MOXI_INK_CACHE_REBUILT, 0, 10);
    reference(&full, &art, 10);
    equal(&displayed, &full, "rebuild");
#endif
    assert(reserved(&set) <= cap);
    MoxiInkCache *overlay = set.slots[MOXI_INK_OVERLAY];
    moxi_ink_surfaces_pressure(&set);
    assert(!reserved(&set));
    assert(moxi_ink_cache_begin(overlay, displayed.cg, w, h, 2, 3, 10, &update)
           == MOXI_INK_CACHE_INVALID);
    assert(moxi_ink_surface(&set, MOXI_INK_PRIMARY, 100, 100, 1, 4));
    assert(moxi_ink_cache_begin(set.slots[0], displayed.cg, w, h, 2, 3, 10, &update)
           == MOXI_INK_CACHE_INVALID);
    moxi_ink_surfaces_destroy(&set);
    assert(!reserved(&set));
    dispose(&displayed);
    dispose(&full);
}

static void surface_budget(void) {
    MoxiInkSurfaces set = {0};
    Surface canvas = surface(128, 64, 2);
    MoxiInkCacheUpdate update;
    for (int i = 0; i < MOXI_INK_SURFACE_COUNT; ++i) {
        MoxiInkCache *cache = moxi_ink_surface(&set, (MoxiInkSurface)i, 128, 64, 2, 7);
        assert(cache);
        assert(moxi_ink_cache_begin(cache, canvas.cg, 128, 64, 2, 7, 1, &update) == MOXI_INK_CACHE_REBUILT);
        assert(moxi_ink_cache_end(cache) != MOXI_INK_CACHE_INVALID);
    }
    assert(reserved(&set) == 4 * 256 * 128 * 8);
    assert(moxi_ink_surface(&set, MOXI_INK_PRIMARY, 128, 64, 2, 8));
    assert(reserved(&set) == 256 * 128 * 8);
    assert(moxi_ink_surface(&set, MOXI_INK_OVERLAY, 834, 1210, 2, 8));
    assert(reserved(&set) == 0);
    assert(moxi_ink_surface(&set, MOXI_INK_SPLIT, 768, 1024, 2, 9));
    assert(moxi_ink_surface(&set, MOXI_INK_SPLIT, 1228.5, 1024, 2, 9));
    assert(!moxi_ink_surface(&set, MOXI_INK_SPLIT, 1228.51, 1024, 2, 9));
    assert(moxi_ink_surface(&set, MOXI_INK_OVERLAY, 1536, 1024, 2, 9));
    assert(!moxi_ink_surface(&set, MOXI_INK_OVERLAY, 1536.1, 1024, 2, 9));
    assert(moxi_ink_surface(&set, MOXI_INK_OVERLAY, 1032, 1376, 2, 10));
    assert(!moxi_ink_surface(&set, MOXI_INK_SPLIT, 1032, 1376, 2, 10));
    assert(!moxi_ink_surface(&set, MOXI_INK_OVERLAY, INFINITY, 64, 2, 10));
    assert(moxi_ink_surface(&set, MOXI_INK_AUXILIARY, 1032, 1376, 2, 10));
    moxi_ink_surfaces_pressure(&set);
    moxi_ink_surfaces_purge(&set);
    assert(moxi_ink_surface(&set, MOXI_INK_AUXILIARY, 128, 64, 2, 11));
    assert(!moxi_ink_surface(&set, MOXI_INK_SPLIT, 128, 64, 2, 11));
    assert(!moxi_ink_surface(&set, MOXI_INK_OVERLAY, 128, 64, 2, 11));
    assert(reserved(&set) == 0);
    moxi_ink_surfaces_destroy(&set);
    dispose(&canvas);
}

int main(int argc, char **argv) {
    surface_budget();
    compact_layers(834, 1210, 4, 6);
    compact_layers(960.25, 1280.25, 4, 5);
    compact_layers(1032, 1376, 3, 4);
#ifdef MOXI_TEST_CACHE_ALLOCATION
    allocation_fallback();
#endif
    (void)argv;
    verify(1, 320, 240);
    verify(2, 320, 240);
    verify(2, 127.25, 99.25);
    signature_and_isolation();
    if (argc == 1) { benchmark(1); benchmark(2); }
}
