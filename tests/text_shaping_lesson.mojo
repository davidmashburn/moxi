"""Desktop/mobile lesson metrics for CoreText and HarfBuzz catalog demos."""

from moxi import MacOSTextShaper, HarfBuzzTextShaper, default_label_style, test_check
from moxi_demo.scenarios import canonical_text_coretext_fixture
from moxi.font_collection import FontCollection
from moxi.host_text import inspected_result
from moxi_demo.text_shaping_lesson import (
    CORETEXT_LESSON_DIRECTION,
    HARFBUZZ_LESSON_DIRECTION,
    format_coretext_lesson_summary,
    format_harfbuzz_lesson_summary,
    harfbuzz_lesson_sample,
    validate_lesson_shaped_text,
)


def main() raises:
    var style = default_label_style()

    var coretext = MacOSTextShaper()
    var coretext_ready = coretext.available()
    var core_sample = canonical_text_coretext_fixture()
    var core_result = coretext.shape(core_sample, style, 0.0, CORETEXT_LESSON_DIRECTION)
    var core_summary = format_coretext_lesson_summary(core_result, coretext_ready)
    test_check("CoreText glyphs:" in core_summary or "CoreText unavailable" in core_summary)
    if coretext_ready:
        test_check(validate_lesson_shaped_text(core_result, True, core_sample))
        test_check(not core_result.approximate)
        test_check(core_result.glyph_count() > 0)

    var harfbuzz = HarfBuzzTextShaper()
    if not harfbuzz.available():
        var fonts = FontCollection()
        fonts.add_file("tests/fixtures/fonts/MoxiTestPrimary.ttf")
        fonts.add_file("tests/fixtures/fonts/MoxiTestFallback.ttf")
        fonts.add_file("tests/fixtures/fonts/MoxiTestWide.ttf")
        harfbuzz = HarfBuzzTextShaper(fonts)
    var hb_ready = harfbuzz.available()
    var hb_sample = harfbuzz_lesson_sample()
    var hb_result = harfbuzz.shape(hb_sample, style, 0.0, HARFBUZZ_LESSON_DIRECTION)
    # An empty collection produces an approximate result with no measurement.
    var unavailable = HarfBuzzTextShaper(FontCollection())
    test_check(not unavailable.available())
    var failed = unavailable.shape(hb_sample, style, 0.0, HARFBUZZ_LESSON_DIRECTION)
    var estimate = inspected_result(failed^, hb_sample, style, 0.0, HARFBUZZ_LESSON_DIRECTION)
    test_check(not estimate[1])
    test_check(validate_lesson_shaped_text(estimate[0], False, hb_sample))
    test_check("portable estimate" in format_harfbuzz_lesson_summary(estimate[0], estimate[1]))
    var hb_summary = format_harfbuzz_lesson_summary(hb_result, hb_ready)
    test_check("HarfBuzz glyphs:" in hb_summary or "HarfBuzz unavailable" in hb_summary)
    if hb_ready:
        test_check(validate_lesson_shaped_text(hb_result, True, hb_sample))
        test_check(not hb_result.approximate)
        test_check(hb_result.glyph_count() > 0)
        var exact = inspected_result(hb_result^, hb_sample, style, 0.0, HARFBUZZ_LESSON_DIRECTION)
        test_check(exact[1])
        test_check(validate_lesson_shaped_text(exact[0], True, hb_sample))

    print("Moxi text-shaping lesson test passed")