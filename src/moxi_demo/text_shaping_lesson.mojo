"""Shared CoreText/HarfBuzz lesson metrics aligned with desktop smoke demos."""

from moxi.style import Style
from moxi.text_shaping import ShapedText


comptime CORETEXT_LESSON_DIRECTION = 1
comptime HARFBUZZ_LESSON_SAMPLE = "office • مرحبا • नमस्ते"
comptime HARFBUZZ_LESSON_DIRECTION = 0


def harfbuzz_lesson_sample() -> String:
    return HARFBUZZ_LESSON_SAMPLE


def format_coretext_lesson_summary(result: ShapedText, engine_available: Bool) -> String:
    if not engine_available:
        return String(
            "CoreText unavailable on this host (link native CoreText shaping adapter)",
        )
    return String(
        "CoreText glyphs: ",
        result.glyph_count(),
        " · width: ",
        result.measurement.size.width,
        " · approximate: ",
        result.approximate,
    )


def format_harfbuzz_lesson_summary(result: ShapedText, engine_available: Bool) -> String:
    if not engine_available:
        return String(
            "HarfBuzz unavailable on this host (ordered FontCollection + host-linked HarfBuzz)",
        )
    return String(
        "HarfBuzz glyphs: ",
        result.glyph_count(),
        " · width: ",
        result.measurement.size.width,
        " · approximate: ",
        result.approximate,
    )


def coretext_lesson_status_host_label(engine_available: Bool) -> String:
    if engine_available:
        return "Host: CoreText (native shaping adapter)"
    return "Host: CoreText adapter not linked"


def harfbuzz_lesson_status_host_label(engine_available: Bool) -> String:
    if engine_available:
        return "Host: HarfBuzz (FontCollection + OpenType shaping)"
    return "Host: HarfBuzz adapter not linked"


def validate_lesson_shaped_text(result: ShapedText, engine_available: Bool, text: String) -> Bool:
    if not engine_available:
        return result.glyph_count() == 0 and result.approximate
    if result.glyph_count() <= 0:
        return False
    if result.approximate:
        return False
    if result.measurement.size.width <= 0.0 or result.measurement.size.height <= 0.0:
        return False
    if text:
        for index in range(result.glyph_count()):
            var cluster = result.glyph(index).cluster
            if cluster < 0 or cluster >= text.count_codepoints():
                return False
    return True