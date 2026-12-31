"""CoreText shaping smoke demo using the shared shaped-run contract."""

from moxi.host_text import inspect_system_text
from moxi import default_label_style
from moxi_demo.scenarios import canonical_text_coretext_fixture


def main() raises:
    var inspection = inspect_system_text(
        canonical_text_coretext_fixture(),
        default_label_style(),
        0.0,
        1,
    )
    if not inspection[1]:
        print("Moxi CoreText unavailable")
        return
    ref result = inspection[0]
    print("Moxi CoreText glyphs: ", result.glyph_count())
    print("Moxi CoreText width: ", result.measurement.size.width)
