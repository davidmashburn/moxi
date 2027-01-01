/* Independent expectations for the portable editor, never linked into a presenter. */
#pragma once
#include "../native/hosts/moxi_ink_commands.h"
enum {
    MOXI_INK_COMMAND_UNDO = 1,
    MOXI_INK_COMMAND_REDO = 2,
    MOXI_INK_COMMAND_BRUSH = 3,
    MOXI_INK_COMMAND_ERASER = 4,
    MOXI_INK_COMMAND_NODE = 5,
    MOXI_INK_COMMAND_FIT = 6,
    MOXI_INK_COMMAND_LAYERS = 7,
    MOXI_INK_COMMAND_HIDE_UI = 8,
    MOXI_INK_COMMAND_EXPORT_SVG = 9,
    MOXI_INK_COMMAND_PEN = 10,
    MOXI_INK_COMMAND_BOX = 11,
    MOXI_INK_COMMAND_DUPLICATE = 12,
    MOXI_INK_COMMAND_DELETE = 13,
    MOXI_INK_COMMAND_ESCAPE = 14,
    MOXI_INK_COMMAND_HAND = 15,
    MOXI_INK_COMMAND_LARGER = 16,
    MOXI_INK_COMMAND_SMALLER = 17,
    MOXI_INK_COMMAND_ACTUAL = 18,
    MOXI_INK_COMMAND_SELECTION = 19,
    MOXI_INK_COMMAND_AGAIN = 20,
    MOXI_INK_COMMAND_COUNT = 21
};
enum { MOXI_INK_COMMAND_ALL = (1u << (MOXI_INK_COMMAND_COUNT - 1)) - 1 };
static inline MoxiInkBinding moxi_ink_command_binding(MoxiInkCommand command) {
    switch (command) {
        case MOXI_INK_COMMAND_UNDO: return (MoxiInkBinding){'z', MOXI_INK_KEY_COMMAND, command};
        case MOXI_INK_COMMAND_REDO: return (MoxiInkBinding){'z', MOXI_INK_KEY_COMMAND | MOXI_INK_KEY_SHIFT, command};
        case MOXI_INK_COMMAND_BRUSH: return (MoxiInkBinding){'b', 0, command};
        case MOXI_INK_COMMAND_ERASER: return (MoxiInkBinding){'e', 0, command};
        case MOXI_INK_COMMAND_NODE: return (MoxiInkBinding){'n', 0, command};
        case MOXI_INK_COMMAND_FIT: return (MoxiInkBinding){'0', MOXI_INK_KEY_COMMAND, command};
        case MOXI_INK_COMMAND_LAYERS: return (MoxiInkBinding){'l', 0, command};
        case MOXI_INK_COMMAND_HIDE_UI: return (MoxiInkBinding){'\t', 0, command};
        case MOXI_INK_COMMAND_EXPORT_SVG: return (MoxiInkBinding){'e', MOXI_INK_KEY_COMMAND | MOXI_INK_KEY_SHIFT, command};
        case MOXI_INK_COMMAND_PEN: return (MoxiInkBinding){'p', 0, command};
        case MOXI_INK_COMMAND_BOX: return (MoxiInkBinding){'v', 0, command};
        case MOXI_INK_COMMAND_DUPLICATE: return (MoxiInkBinding){'d', MOXI_INK_KEY_COMMAND, command};
        case MOXI_INK_COMMAND_DELETE: return (MoxiInkBinding){127, 0, command};
        case MOXI_INK_COMMAND_ESCAPE: return (MoxiInkBinding){27, 0, command};
        case MOXI_INK_COMMAND_HAND: return (MoxiInkBinding){'h', 0, command};
        case MOXI_INK_COMMAND_LARGER: return (MoxiInkBinding){'=', 0, command};
        case MOXI_INK_COMMAND_SMALLER: return (MoxiInkBinding){'-', 0, command};
        case MOXI_INK_COMMAND_ACTUAL: return (MoxiInkBinding){'1', 0, command};
        case MOXI_INK_COMMAND_SELECTION: return (MoxiInkBinding){'3', 0, command};
        case MOXI_INK_COMMAND_AGAIN: return (MoxiInkBinding){'t', 0, command};
        default: return (MoxiInkBinding){0, 0, MOXI_INK_COMMAND_NONE};
    }
}
/* Logical ASCII character, not HID code. Additional modifiers never match.
 * UIKey callers convert UIKit modifier bits and use charactersIgnoringModifiers,
 * not characters; physical identity for the latch is separately keyCode. */
static inline MoxiInkCommand moxi_ink_command_resolve(uint32_t key, uint32_t modifiers) {
    if (key >= 'A' && key <= 'Z') key += 'a' - 'A';
    for (int i = 1; i < MOXI_INK_COMMAND_COUNT; ++i) {
        MoxiInkBinding b = moxi_ink_command_binding((MoxiInkCommand)i);
        if (key == b.key && modifiers == b.modifiers) return b.command;
    }
    return MOXI_INK_COMMAND_NONE;
}
