"""Compare point selection to a separate Canvas rendering of labeled wing fills."""

from std.testing import assert_equal, assert_raises, assert_true
from moxi.geometry import Point, Rect
from moxi.raster import RasterImage
from moth import project_moth
from moth_scene import moth_bitmap
from picking import MothPicker, NO_WING
from replica import LEFT_WING, RIGHT_WING


def _visible(image: RasterImage, x: Int, y: Int) -> Int:
    var i = 4 * (image.width * y + x)
    if image.pixels[i + 3] == 255 and image.pixels[i + 1] == 0:
        if image.pixels[i] == 255 and image.pixels[i + 2] == 0:
            return LEFT_WING
        if image.pixels[i] == 0 and image.pixels[i + 2] == 255:
            return RIGHT_WING
    return NO_WING


def _uniform(image: RasterImage, x: Int, y: Int, label: Int) -> Bool:
    for j in range(max(0, y - 1), min(image.height, y + 2)):
        for i in range(max(0, x - 1), min(image.width, x + 2)):
            if _visible(image, i, j) != label:
                return False
    return True


@no_inline
def _check(svg: String, scale: Float32, bounds: Rect) raises:
    var picker = MothPicker(svg, scale)
    var image = moth_bitmap(project_moth(svg, 0xFF0000, 0x0000FF), scale)
    var left = 0
    var right = 0
    var fringe = 0
    var interior = 0
    var mismatch = 0
    for y in range(image.height):
        for x in range(image.width):
            # Window coordinates obtained directly from the rendered image.
            var point = Point(bounds.x + (Float32(x) + 0.5) * bounds.width / Float32(image.width),
                              bounds.y + (Float32(y) + 0.5) * bounds.height / Float32(image.height))
            var hit = picker.hit(point, bounds)
            var visible = _visible(image, x, y)
            left += Int(visible == LEFT_WING)
            right += Int(visible == RIGHT_WING)
            if _uniform(image, x, y, visible):
                interior += 1
                mismatch += Int(hit != visible)
            elif hit != visible:
                assert_true(hit == NO_WING or visible == NO_WING)
                fringe += 1
    print(image.width, "x", image.height, "left", left, "right", right,
          "uniform", interior, "uniform differences", mismatch, "edge differences", fringe)
    assert_true(left > 1000 and right > 1000)
    assert_equal(mismatch, 0)
    assert_equal(picker.hit(Point(bounds.x - 1, bounds.y), bounds), NO_WING)
    assert_equal(picker.hit(Point(bounds.x + bounds.width, bounds.y), bounds), NO_WING)
    assert_equal(picker.hit(Point(1, 1), Rect(1, 1, 0, 10)), NO_WING)


def main() raises:
    with open("examples/vector_editor/fixtures/moth.svg", "r") as file:
        var svg = file.read()
        var picker = MothPicker(svg, 1)
        var page = Rect(0, 0, 834, 1042)
        assert_equal(picker.hit(Point(300, 400), page), LEFT_WING)
        assert_equal(picker.hit(Point(536, 400), page), RIGHT_WING)
        # Dark eyes, white glints, body, lower wing, star, dot, blank page.
        for p in [Point(190, 340), Point(644, 340), Point(170, 315), Point(664, 315),
                  Point(395, 450), Point(417, 510), Point(250, 620), Point(364, 90),
                  Point(109, 818), Point(100, 450), Point(0, 0)]:
            assert_equal(picker.hit(p, page), NO_WING)
        with assert_raises():
            _ = MothPicker(svg, 0)
        with assert_raises():
            _ = MothPicker(svg.replace("242.0 194.0", "243.0 194.0"))
        _check(svg, 0.60, Rect(162, 110, 216, 270))
        _check(svg, 0.30, Rect(32.5, 63.25, 350, 400))
    print("PASS exposed upper wings, covered paint, background and scaled placement")
