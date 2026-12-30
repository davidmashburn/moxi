"""HarfBuzz shaping smoke demo; link it with scripts/harfbuzz_check.sh."""

from moxi_demo.text_shaping_lesson import harfbuzz_lesson_sample, inspect_harfbuzz_sample


def main() raises:
    var inspection = inspect_harfbuzz_sample(harfbuzz_lesson_sample())
    if not inspection[1]:
        print("Moxi HarfBuzz unavailable, portable width: ", inspection[0].measurement.size.width)
        return
    ref result = inspection[0]
    print("Moxi HarfBuzz glyphs: ", result.glyph_count())
    print("Moxi HarfBuzz width: ", result.measurement.size.width)
    print("Moxi HarfBuzz approximate: ", result.approximate)
