// Linked only into this single-threaded trial. Count calls from the executable,
// leaving the compiler runtime and its internal allocations alone.
#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <time.h>

int64_t replay_time_ns(void) { return (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static _Thread_local int64_t calls;

int64_t replay_allocations(void) { return calls; }

void *KGEN_CompilerRT_AlignedAlloc(uint64_t alignment, uint64_t size) {
    typedef void *(*Allocate)(uint64_t, uint64_t);
    static _Thread_local Allocate allocate;
    if (!allocate) {
        allocate = (Allocate)dlsym(RTLD_NEXT, "KGEN_CompilerRT_AlignedAlloc");
        if (!allocate) abort();
    }
    ++calls;
    return allocate(alignment, size);
}
