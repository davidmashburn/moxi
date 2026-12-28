#include "../native/hosts/moxi_ink_input.h"
#include "../native/hosts/moxi_host.h"
#include <assert.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>

_Static_assert(sizeof(MoxiInkSample) == 48, "Mojo sample layout");
_Static_assert(_Alignof(MoxiInkSample) == 8, "Mojo sample alignment");
_Static_assert(offsetof(MoxiInkSample, sample_id) == 0, "sample id offset");
_Static_assert(offsetof(MoxiInkSample, timestamp) == 8, "timestamp offset");
_Static_assert(offsetof(MoxiInkSample, pointer_id) == 16, "pointer offset");
_Static_assert(offsetof(MoxiInkSample, phase) == 20, "phase offset");
_Static_assert(offsetof(MoxiInkSample, x) == 24, "x offset");
_Static_assert(offsetof(MoxiInkSample, y) == 28, "y offset");
_Static_assert(offsetof(MoxiInkSample, pressure) == 32, "pressure offset");
_Static_assert(offsetof(MoxiInkSample, altitude) == 36, "altitude offset");
_Static_assert(offsetof(MoxiInkSample, azimuth) == 40, "azimuth offset");
_Static_assert(offsetof(MoxiInkSample, flags) == 44, "flags offset");
_Static_assert(sizeof(MoxiHostCallbacks) == 7 * sizeof(void (*)(void)), "legacy ABI");

int main(void) {
    MoxiInkSequence sequence = {0};
    uint64_t id = 0;
    assert(moxi_ink_sequence_accept(&sequence, 1, MOXI_INK_BEGIN, &id) && id == 1);
    // Two overlapping coalesced move batches and their repeated event touches.
    const double batches[][4] = {{1, 1.01, 1.02, 1.02}, {1.02, 1.03, 1.04, 1.04}};
    unsigned actual = 1;
    for (unsigned b = 0; b < 2; ++b) {
        for (unsigned p = 0; p < 4; ++p) {
            if (moxi_ink_sequence_accept(&sequence, batches[b][p], MOXI_INK_UPDATE, &id)) {
                assert(id == ++actual);
            }
        }
    }
    assert(actual == 5); // Existing route emits only begin + two moves (3).
    assert(!moxi_ink_sequence_accept(&sequence, 1.01, MOXI_INK_UPDATE, &id));
    assert(!moxi_ink_sequence_accept(&sequence, NAN, MOXI_INK_UPDATE, &id));
    assert(moxi_ink_sequence_accept(&sequence, 1.04, MOXI_INK_END, &id) && id == 5);
    assert(moxi_ink_sequence_accept(&sequence, 1.04, MOXI_INK_CANCEL, &id) && id == 5);
    sequence = (MoxiInkSequence){0};
    assert(moxi_ink_sequence_accept(&sequence, 2, MOXI_INK_BEGIN, &id) && id == 1);
    assert(moxi_ink_sequence_accept(&sequence, 2.01, MOXI_INK_END, &id) && id == 2);
    assert(moxi_ink_requested_fps(0, 1, 120) == 60);
    assert(moxi_ink_requested_fps(1, 0, 120) == 60);
    assert(moxi_ink_requested_fps(1, 1, 120) == 120);
    assert(moxi_ink_requested_fps(1, 1, 60) == 60);
    assert(moxi_ink_requested_fps(1, 1, 0) == 60);
    puts("vector input: legacy ABI + all sample offsets, coalesced 5 vs legacy 3, dedup, terminal, next stroke, cadence passed");
}
