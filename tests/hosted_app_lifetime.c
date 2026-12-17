#include "../native/hosts/moxi_app.h"
#include <assert.h>
#include <stdalign.h>
#include <stdio.h>
#include <string.h>

/* Wrap the actual Apple runtime bridge so the test checks that managed fields
 * release their allocations as well as invoking the App destructor. */
#define KGEN_CompilerRT_AlignedAlloc test_runtime_alloc
#define KGEN_CompilerRT_AlignedFree test_runtime_free
#include "../native/hosts/mojo_apple_runtime.c"
#undef KGEN_CompilerRT_AlignedAlloc
#undef KGEN_CompilerRT_AlignedFree

enum { MAX_GENERATIONS = 100, STORAGE_EXTRA = 64 };
static const char payload[] =
    "Owned app payload long enough to require heap storage, retained until reset or teardown.";
/* Deliberately offset the host's minimum alignment to exercise the Mojo
 * adapter's extra padding for a SIMD-aligned managed App. */
static alignas(STORAGE_EXTRA) unsigned char storage[2][MOXI_APP_STATE_BYTES + STORAGE_EXTRA];
static int selected, constructed, destroyed, observed;
static int dropped[MAX_GENERATIONS], updates[MAX_GENERATIONS];
static int last_generation;
static int allocations, live_allocations;
static char last_value[256];

void *KGEN_CompilerRT_AlignedAlloc(size_t alignment, size_t size) {
    void *result = test_runtime_alloc(alignment, size);
    assert(result);
    allocations++;
    live_allocations++;
    return result;
}

void KGEN_CompilerRT_AlignedFree(void *pointer) {
    if (pointer) assert(--live_allocations >= 0);
    test_runtime_free(pointer);
}

void *moxi_host_app_state(void) { return storage[selected] + MOXI_APP_STATE_ALIGNMENT; }

int32_t moxi_test_constructed(void) {
    assert(constructed + 1 < MAX_GENERATIONS);
    return ++constructed;
}

void moxi_test_destroyed(int32_t generation, const char *value) {
    assert(generation > 0 && generation <= constructed);
    assert(dropped[generation]++ == 0);
    char expected[sizeof last_value];
    snprintf(expected, sizeof expected, "%s%s", payload, updates[generation] ? " updated" : "");
    assert(!strcmp(value, expected));
    destroyed++;
}

void moxi_test_observed(uintptr_t state, int64_t alignment, int32_t generation,
                        const char *value, int32_t count) {
    assert(alignment >= MOXI_APP_STATE_ALIGNMENT);
    assert(state % alignment == 0);
    assert(generation > 0 && generation <= constructed && !dropped[generation]);
    assert(count == 1 + updates[generation]);
    assert(strlen(value) < sizeof last_value);
    strcpy(last_value, value);
    last_generation = generation;
    observed++;
}

static void frame(void) { assert(moxi_app_frame(402, 874, 62, 34, 0) == 0); }

static void mutate(void) {
    updates[last_generation]++;
    moxi_app_input(MOXI_APP_ACTION, 7, 0, 0);
    frame();
    assert(strstr(last_value, " updated"));
}

int main(void) {
    /* Destroy and callbacks are harmless before the first construction. */
    moxi_app_destroy();
    moxi_app_destroy();
    moxi_app_input(MOXI_APP_ACTION, 7, 0, 0);
    frame();
    assert(constructed == 0 && destroyed == 0 && observed == 0);

    moxi_app_reset();
    frame();
    assert(constructed == 1 && destroyed == 0 && !strcmp(last_value, payload));
    mutate();

    selected = 1;
    moxi_app_reset();
    frame();
    assert(last_generation == 2 && !strcmp(last_value, payload));
    selected = 0;
    frame();
    assert(last_generation == 1 && strstr(last_value, " updated"));

    /* Repeated reset destroys the old owned fields exactly once. */
    moxi_app_reset();
    frame();
    assert(last_generation == 3 && destroyed == 1 && !strcmp(last_value, payload));
    moxi_app_destroy();
    moxi_app_destroy();
    int frames_before = observed;
    frame();
    moxi_app_input(MOXI_APP_ACTION, 7, 0, 0);
    assert(observed == frames_before && destroyed == 2);
    moxi_app_reset();
    frame();
    assert(last_generation == 4 && !strcmp(last_value, payload));

    selected = 1;
    frame();
    assert(last_generation == 2 && !strcmp(last_value, payload));
    moxi_app_destroy();
    selected = 0;
    moxi_app_destroy();
    assert(constructed == 4 && destroyed == 4);

    for (int i = 0; i < 64; i++) {
        selected = i % 2;
        moxi_app_reset();
        frame();
        assert(!strcmp(last_value, payload));
        mutate();
    }
    for (selected = 0; selected < 2; selected++) {
        moxi_app_destroy();
        moxi_app_destroy();
    }
    assert(constructed == 68 && destroyed == constructed);
    for (int generation = 1; generation <= constructed; generation++)
        assert(dropped[generation] == 1);
    assert(allocations > constructed && live_allocations == 0);
    puts("Portable managed app lifetime C ABI tests passed");
}
