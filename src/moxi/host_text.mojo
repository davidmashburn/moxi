"""Inspect linked shaping engines, with deterministic portable measurements."""

from std.collections import List
from std.sys.defines import get_defined_int
from .host_capabilities import CANVAS_ONLY, HAS_CORETEXT
from .apple_bundle import ios_bundle_resource_path
from .coretext import MacOSTextShaper
from .font_collection import FontCollection
from .harfbuzz import HarfBuzzTextShaper
from .text_shaping import PortableTextShaper, ShapedText
from .style import Style


def inspected_result(var result: ShapedText, text: String, style: Style,
                     width: Float32, direction: Int) -> Tuple[ShapedText, Bool]:
    """An engine can load successfully and still fail to shape this sample."""
    if result.approximate or (text and result.glyph_count() == 0):
        return (PortableTextShaper().shape(text, style, width, direction), False)
    return (result^, True)


def inspect_system_text(text: String, style: Style, width: Float32, direction: Int) -> Tuple[ShapedText, Bool]:
    comptime if not HAS_CORETEXT:
        return (PortableTextShaper().shape(text, style, width, direction), False)
    else:
        var shaper = MacOSTextShaper()
        if not shaper.available():
            return (PortableTextShaper().shape(text, style, width, direction), False)
        return inspected_result(shaper.shape(text, style, width, direction),
                                text, style, width, direction)


def inspect_font_text(text: String, style: Style, width: Float32, direction: Int,
                      fonts: List[String], directory: String) -> Tuple[ShapedText, Bool]:
    comptime if CANVAS_ONLY:
        return (PortableTextShaper().shape(text, style, width, direction), False)
    else:
        var shaper = _collection_shaper(fonts, directory)
        if not shaper.available():
            return (PortableTextShaper().shape(text, style, width, direction), False)
        return inspected_result(shaper.shape(text, style, width, direction),
                                text, style, width, direction)


def _collection_shaper(stems: List[String], directory: String) -> HarfBuzzTextShaper:
    var primary = HarfBuzzTextShaper()
    if primary.available():
        return primary^
    var fonts = FontCollection()
    for stem in stems:
        _ = _try_add_font(fonts, stem, directory)
    return HarfBuzzTextShaper(fonts)


def _try_add_font(mut fonts: FontCollection, stem: String, directory: String) -> Bool:
    var fixture = String(directory, "/", stem, ".ttf")
    try:
        fonts.add_file(fixture)
        return True
    except:
        pass
    comptime if get_defined_int["MOXI_PORTABLE_HOST", 0]() and not CANVAS_ONLY:
        try:
            var bundled = ios_bundle_resource_path(stem)
            if bundled:
                fonts.add_file(bundled)
                return True
        except:
            pass
    return False
