#include "vector_shortcuts.h"
#include <assert.h>
#include <stdio.h>

static void bindings(void) {
    unsigned matched = 0;
    for (uint32_t key = 0; key < 128; ++key) {
        for (uint32_t modifiers = 0; modifiers < 32; ++modifiers) {
            MoxiInkCommand actual = moxi_ink_command_resolve(key, modifiers);
            MoxiInkCommand expected = MOXI_INK_COMMAND_NONE;
            /* Independent expected chord table: key, modifier mask, command. */
            static const unsigned chords[][3] = {
                {'z', 2, 1}, {'z', 3, 2}, {'b', 0, 3}, {'e', 0, 4},
                {'n', 0, 5}, {'0', 2, 6}, {'l', 0, 7}, {9, 0, 8}, {'e', 3, 9},
                {'p', 0, 10}, {'v', 0, 11}, {'d', 2, 12}, {127, 0, 13}, {27, 0, 14},
                {'h', 0, 15}, {'=', 0, 16}, {'-', 0, 17}, {'1', 0, 18}, {'3', 0, 19}, {'t', 0, 20}
            };
            uint32_t lower = key >= 'A' && key <= 'Z' ? key + 32 : key;
            for (unsigned i = 0; i < sizeof(chords)/sizeof(chords[0]); ++i)
                if (lower == chords[i][0] && modifiers == chords[i][1]) expected = (MoxiInkCommand)chords[i][2];
            assert(actual == expected);
            matched += actual != MOXI_INK_COMMAND_NONE;
        }
    }
    assert(matched == 32); /* Twelve letter chords have upper/lower spellings. */
    assert(moxi_ink_command_resolve(0x10062, 0) == MOXI_INK_COMMAND_NONE);
    assert(moxi_ink_command_resolve('b', UINT32_MAX) == MOXI_INK_COMMAND_NONE);
    assert(!moxi_ink_command_mask((MoxiInkCommand)-1));
    assert(moxi_ink_command_mask(32) == UINT32_C(0x80000000));
    assert(!moxi_ink_command_mask(33));
}
static void gates(void) {
    for (uint32_t mask = 0; mask <= MOXI_INK_COMMAND_ALL; ++mask)
        for (int c = 1; c < MOXI_INK_COMMAND_COUNT; ++c)
            for (unsigned flags = 0; flags < 16; ++flags) {
                int focused = (flags & 1) != 0, text = (flags & 2) != 0;
                int active = (flags & 4) != 0, foreground = (flags & 8) != 0;
                int expected = (mask & (1u << (c-1))) && focused && !text && !active && foreground;
                assert(moxi_ink_command_allowed((MoxiInkCommand)c, mask, focused, text, active, foreground) == expected);
            }
    assert(!moxi_ink_command_allowed(MOXI_INK_COMMAND_NONE, UINT32_MAX, 1, 0, 0, 1));
}
static void releases_and_repeats(void) {
    MoxiInkKeyLatch state = {0};
    _Static_assert(sizeof(state) == 64, "bounded latch ABI");
    for (uint32_t physical = 0; physical < 256; ++physical) {
        assert(moxi_ink_key_begin(&state, physical, MOXI_INK_COMMAND_BRUSH, 1) == MOXI_INK_KEY_ACTIVATE);
        for (int repeat = 0; repeat < 5; ++repeat)
            assert(moxi_ink_key_begin(&state, physical, MOXI_INK_COMMAND_ERASER, 0) == MOXI_INK_KEY_CONSUME);
    }
    for (uint32_t physical = 0; physical < 256; ++physical) {
        assert(moxi_ink_key_end(&state, physical) == MOXI_INK_KEY_CONSUME);
        assert(moxi_ink_key_end(&state, physical) == MOXI_INK_KEY_PASS);
        /* A press beginning in a text field cannot turn into a shortcut on repeat. */
        assert(moxi_ink_key_begin(&state, physical, MOXI_INK_COMMAND_BRUSH, 0) == MOXI_INK_KEY_PASS);
        assert(moxi_ink_key_begin(&state, physical, MOXI_INK_COMMAND_BRUSH, 1) == MOXI_INK_KEY_PASS);
        assert(moxi_ink_key_end(&state, physical) == MOXI_INK_KEY_PASS);
    }
    assert(moxi_ink_key_begin(&state, 256, MOXI_INK_COMMAND_UNDO, 1) == MOXI_INK_KEY_PASS);
    assert(moxi_ink_key_end(&state, UINT32_MAX) == MOXI_INK_KEY_PASS);
    assert(moxi_ink_key_begin(NULL, 1, MOXI_INK_COMMAND_UNDO, 1) == MOXI_INK_KEY_PASS);
    assert(moxi_ink_key_end(NULL, 1) == MOXI_INK_KEY_PASS);
    assert(moxi_ink_key_begin(&state, 4, MOXI_INK_COMMAND_NONE, 1) == MOXI_INK_KEY_PASS);
    assert(moxi_ink_key_end(&state, 4) == MOXI_INK_KEY_PASS);
    (void)moxi_ink_key_begin(&state, 4, MOXI_INK_COMMAND_UNDO, 1);
    moxi_ink_key_reset(&state);
    for (unsigned i = 0; i < 4; ++i) assert(!state.down[i] && !state.consumed[i]);
    moxi_ink_key_reset(NULL);
}
int main(void) {
    bindings(); gates(); releases_and_repeats();
    printf("PASS 4096 logical chords, %llu gate combinations, all 256 physical keys/repeats/releases/cancel-reset\n",
           (MOXI_INK_COMMAND_ALL + 1ULL) * (MOXI_INK_COMMAND_COUNT - 1) * 16);
    return 0;
}
