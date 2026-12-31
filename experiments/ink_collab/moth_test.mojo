"""Exercise the shared wing projection on Ink's real editable fixture."""

from moxi_vector.studio import plain_svg
from moxi_vector.svg_document import read_ordinary
from moth import SvgSource, project_moth


def reject(svg: String, left: Int = 0, right: Int = 0) raises:
    try:
        _ = project_moth(svg, left, right)
    except:
        return
    raise Error("Accepted an invalid moth projection")


def main() raises:
    with open("examples/vector_editor/fixtures/moth.svg", "r") as f:
        var svg = f.read()
        var original = read_ordinary(SvgSource(svg, 0))
        var result = project_moth(svg, 0x012345, 0xFEDCBA)
        var edited = read_ordinary(SvgSource(result, 0))
        assert original.width == edited.width and original.height == edited.height
        assert len(original.studio.marks) == len(edited.studio.marks) == 19
        for slot in range(19):
            var paint = original.studio.path_paint(slot)
            if slot < 2:
                assert paint.color == 0xE69D23FF
                paint.color = 0x012345FF if slot == 0 else 0xFEDCBAFF
            assert edited.studio.path_paint(slot) == paint
        # Arc circles export as cubics. On reimport a closing cubic can
        # acquire a coincident end knot. Compare the complete canonical
        # geometry after undoing just the two paint changes.
        var baseline = plain_svg(original.studio, original.width, original.height)
        assert project_moth(result, 0xE69D23, 0xE69D23) == baseline
        assert project_moth(result, 0x012345, 0xFEDCBA) == result
        reject(svg, -1, 0)
        reject(svg, 0, 0x1000000)
        reject("<svg>")
        reject(svg.replace("834.0 1042.0", "500 500"))
        reject(svg.replace("242.0 194.0", "243.0 194.0"))
        reject(svg.replace("592.0 194.0", "242.0 194.0"))
    print("Passed moth projection, unchanged paint and geometry, replay and rejection")
