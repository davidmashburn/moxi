/* Deterministic streaming host adapter: no filesystem or allocation. */
#include <stdint.h>
#include <stddef.h>
static uint64_t hash_value, count_value, calls_value, largest_value;
static intptr_t mode_value, short_value, failure_value;
void moxi_svg_test_reset(intptr_t mode, intptr_t short_limit, intptr_t fail_after) {
    hash_value = UINT64_C(14695981039346656037);
    count_value = calls_value = largest_value = 0;
    mode_value=mode; short_value=short_limit; failure_value=fail_after;
}
intptr_t moxi_svg_sink_write(intptr_t context, const uint8_t *bytes, intptr_t count) {
    if(context != 0 || count <= 0 || !bytes) return -1;
    ++calls_value;
    if((uint64_t)count > largest_value) largest_value=(uint64_t)count;
    if(failure_value >= 0 && count_value >= (uint64_t)failure_value) {
        if(mode_value == 1) return 0;
        if(mode_value == 2) return count+1;
        return -1;
    }
    intptr_t n=count;
    if(short_value > 0 && n > short_value) n=short_value;
    if(failure_value >= 0 && n > failure_value-(intptr_t)count_value) n=failure_value-(intptr_t)count_value;
    for(intptr_t i=0;i<n;++i) { hash_value ^= bytes[i]; hash_value *= UINT64_C(1099511628211); }
    count_value+=(uint64_t)n;
    return n;
}
uint64_t moxi_svg_test_hash(void) { return hash_value; }
uint64_t moxi_svg_test_count(void) { return count_value; }
uint64_t moxi_svg_test_calls(void) { return calls_value; }
uint64_t moxi_svg_test_largest(void) { return largest_value; }
