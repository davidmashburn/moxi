#ifndef MOXI_INK_COMMANDS_H
#define MOXI_INK_COMMANDS_H
#include <stdint.h>
#include <string.h>

/* Opaque, window-local shortcut slots. Applications supply all bindings. */
typedef int32_t MoxiInkCommand;
enum { MOXI_INK_COMMAND_NONE = 0, MOXI_SHORTCUT_LIMIT = 32 };
enum {
    /* Match moxi/event.mojo, not UIKit's UIKeyModifierFlags bit positions. */
    MOXI_INK_KEY_SHIFT = 1, MOXI_INK_KEY_COMMAND = 2,
    MOXI_INK_KEY_CONTROL = 4, MOXI_INK_KEY_OPTION = 8,
    MOXI_INK_KEY_OTHER = 16
};
typedef struct { uint32_t key, modifiers; MoxiInkCommand command; } MoxiInkBinding;
static inline uint32_t moxi_ink_command_mask(MoxiInkCommand command) {
    return command > MOXI_INK_COMMAND_NONE && command <= MOXI_SHORTCUT_LIMIT
        ? UINT32_C(1) << ((uint32_t)command - 1) : 0;
}
static inline int moxi_ink_command_allowed(MoxiInkCommand command, uint32_t enabled_mask,
    int canvas_focused, int text_input, int interaction_active, int foreground) {
    return (enabled_mask & moxi_ink_command_mask(command)) != 0 && canvas_focused &&
        !text_input && !interaction_active && foreground;
}

/* Optional RAW press adapter, separate from UIKit semantic UIKeyCommands.
 * 64 bytes, no allocation. Use physical HID usage < 256, not logical ASCII.
 * Feed every began/end/cancel, including keys that currently pass through.
 * A held key that began outside the canvas never activates on a later repeat.
 * Always forward PASS to super; consume ACTIVATE/CONSUME. Do not also register
 * UIKeyCommand for the same chords. End/cancel tracked presses, then reset on
 * focus/window/background loss. A reset cannot identify a later orphan repeat;
 * raw event delivery must supply a new began only for a new physical press.
 * This latch does not decide UIKit/system shortcut priority; resolve ownership
 * before passing allowed = 1. The UIKit helper is the default integration.
 * The legacy MoxiHostKeyFn alone cannot drive this adapter: it has no key-up. */
typedef struct { uint64_t down[4], consumed[4]; } MoxiInkKeyLatch;
typedef enum {
    MOXI_INK_KEY_PASS = 0, MOXI_INK_KEY_ACTIVATE = 1, MOXI_INK_KEY_CONSUME = 2
} MoxiInkKeyDisposition;
static inline void moxi_ink_key_reset(MoxiInkKeyLatch *latch) {
    if (latch) memset(latch, 0, sizeof(*latch));
}
static inline MoxiInkKeyDisposition moxi_ink_key_begin(MoxiInkKeyLatch *latch,
    uint32_t physical_key, MoxiInkCommand command, int allowed) {
    if (!latch || physical_key >= 256) return MOXI_INK_KEY_PASS;
    uint32_t word = physical_key / 64; uint64_t bit = UINT64_C(1) << (physical_key % 64);
    if (latch->down[word] & bit)
        return latch->consumed[word] & bit ? MOXI_INK_KEY_CONSUME : MOXI_INK_KEY_PASS;
    latch->down[word] |= bit;
    if (!allowed || !moxi_ink_command_mask(command)) return MOXI_INK_KEY_PASS;
    latch->consumed[word] |= bit;
    return MOXI_INK_KEY_ACTIVATE;
}
static inline MoxiInkKeyDisposition moxi_ink_key_end(MoxiInkKeyLatch *latch,
    uint32_t physical_key) {
    if (!latch || physical_key >= 256) return MOXI_INK_KEY_PASS;
    uint32_t word = physical_key / 64; uint64_t bit = UINT64_C(1) << (physical_key % 64);
    int consumed = (latch->consumed[word] & bit) != 0;
    latch->down[word] &= ~bit; latch->consumed[word] &= ~bit;
    return consumed ? MOXI_INK_KEY_CONSUME : MOXI_INK_KEY_PASS;
}
#endif
