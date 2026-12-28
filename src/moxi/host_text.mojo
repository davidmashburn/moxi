"""Inspect linked shaping engines, with deterministic portable measurements."""

from std.collections import List
from .host_capabilities import CANVAS_ONLY
from .apple_bundle import ios_bundle_resource_path
from .coretext import MacOSTextShaper
from .font_collection import FontCollection
from .harfbuzz import HarfBuzzTextShaper
from .text_shaping import PortableTextShaper, ShapedText
from .style import Style


def inspect_system_text(text: String, style: Style, width: Float32, direction: Int) -> Tuple[ShapedText, Bool]:
    comptime if CANVAS_ONLY:
        return (PortableTextShaper().shape(text, style, width, direction), False)
    else:
        var shaper = MacOSTextShaper()
        return (shaper.shape(text, style, width, direction), shaper.available())


def inspect_font_text(text: String, style: Style, width: Float32, direction: Int,
                      fonts: List[String], directory: String) -> Tuple[ShapedText, Bool]:
    comptime if CANVAS_ONLY:
        return (PortableTextShaper().shape(text, style, width, direction), False)
    else:
        var shaper = _collection_shaper(fonts, directory)
        return (shaper.shape(text, style, width, direction), shaper.available())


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
    try:
        var bundled = ios_bundle_resource_path(stem)
        if bundled:
            fonts.add_file(bundled)
            return True
    except:
        pass
    return False
