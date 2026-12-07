#include <inttypes.h>
#include <stdio.h>
#include <string.h>

/* Single-threaded Mojo probe. Reset immediately before each measured dispatch. */
static int64_t counts[NUM_COUNTS];

int64_t probe_reset(void) {
    memset(counts, 0, sizeof counts);
    return 0;
}

int64_t probe_add(int64_t counter, int64_t amount) {
    counts[counter] += amount;
    return 0;
}

int64_t probe_report(int64_t rows) {
    printf("work %" PRId64, rows);
    for (int i = 0; i < NUM_COUNTS; ++i) printf(" %" PRId64, counts[i]);
    puts("");
    return 0;
}
