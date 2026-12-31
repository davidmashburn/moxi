"""Project the two shared upper-wing colors through Ink's editable model."""

from moxi_vector.drawing_svg import DrawingSvgDocument, DrawingSvgSource
from moxi_vector.studio import Studio, plain_svg
from moxi_vector.svg_document import read_ordinary
from moxi_vector.svg_import import import_svg_path


@fieldwise_init
struct SvgSource(DrawingSvgSource):
    var data: String
    var offset: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var size = min(len(dest), self.data.byte_length() - self.offset)
        for i in range(size):
            dest[i] = self.data.as_bytes()[self.offset + i]
        self.offset += size
        return size


# The fixture has no path IDs. Bind slots to the actual cubic contours so
# that reordering or replacing a wing cannot silently recolor another shape.
comptime _LEFT = "M418 401C418 401 242 194 140 200C38 206 89 387 159 460C229 533 405 505 405 505Z"
comptime _RIGHT = "M418 401C418 401 592 194 694 200C796 206 745 387 675 460C605 533 429 505 429 505Z"


def _paint_wing(mut studio: Studio, slot: Int, contour: String, rgb: Int) raises:
    if not 0 <= rgb <= 0xFFFFFF:
        raise Error("Expected a 24-bit wing color")
    var row = Int(studio.marks[slot].curve)
    if row < 0:
        raise Error("Expected an editable moth wing")
    var paint = studio.path_paint(slot)
    var expected = import_svg_path(contour, filled=True)
    ref path = studio.curves[row]
    if (not paint.filled or paint.ramp.end or paint.outline or not path.closed
            or path.even_odd or path.count() != expected.count()):
        raise Error("Expected a solid upper wing")
    for i in range(path.count()):
        if path.knot(i) != expected.knot(i):
            raise Error("Moth wing geometry or order changed")
    var rgba = UInt32((rgb << 8) | 0xFF)
    if paint.color != rgba:
        paint.color = rgba
        studio.set_path_paint(slot, paint)


def read_moth(svg: String) raises -> DrawingSvgDocument:
    var doc = read_ordinary(SvgSource(svg, 0))
    if doc.width != 834 or doc.height != 1042 or len(doc.studio.marks) != 19:
        raise Error("Expected Ink's 19-path moth fixture")
    return doc^


def project_moth(svg: String, left: Int, right: Int) raises -> String:
    """Apply opaque 0xRRGGBB fills to the moth fixture and return plain SVG."""
    var doc = read_moth(svg)
    _paint_wing(doc.studio, 0, _LEFT, left)
    _paint_wing(doc.studio, 1, _RIGHT, right)
    return plain_svg(doc.studio, doc.width, doc.height)
