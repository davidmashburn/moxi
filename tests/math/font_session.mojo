"""Owned math font session: open state, glyph access, close/reopen, duplicate open."""
from std.testing import assert_true

from moxi_math import MathFont, close_math_font, math_font_is_open, open_math_font

comptime _FONT = "assets/math/STIXTwoMath-Regular.otf"


def main() raises:
    assert_true(not math_font_is_open())
    open_math_font(_FONT)
    assert_true(math_font_is_open())
    var font = MathFont()
    assert_true(font.glyph(0x78) > 0)
    var dup_failed = False
    try:
        open_math_font(_FONT)
    except:
        dup_failed = True
    assert_true(not dup_failed)
    assert_true(math_font_is_open())
    close_math_font()
    assert_true(not math_font_is_open())
    open_math_font(_FONT)
    assert_true(math_font_is_open())
    assert_true(font.glyph(0x221A) > 0)
    close_math_font()
    var missing = False
    try:
        open_math_font("missing-font.otf")
    except:
        missing = True
    assert_true(missing)
    assert_true(not math_font_is_open())
    print("PASS math font owned session")