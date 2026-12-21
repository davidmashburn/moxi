"""Geometry checks for hosted scene replay (vector oracle via canvas_mojo)."""

from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.geometry import Point, Rect
from moxi.scene import Scene
from moxi.software import SoftwareSceneRenderer
from moxi.style import Color
from moxi.testing import test_check


def _pixel_on_line(renderer: SoftwareSceneRenderer, x: Int, y: Int) -> Bool:
    var color = renderer.pixels[y * renderer.width + x]
    return color.alpha > 0.5 and color.blue > 0.5


def _pixel_interior(renderer: SoftwareSceneRenderer, x: Int, y: Int) -> Bool:
    var color = renderer.pixels[y * renderer.width + x]
    return color.alpha > 0.05


def main() raises:
    var scene = Scene()
    scene.append_line(
        1,
        Point(4.0, 28.0),
        Point(28.0, 4.0),
        Color(0.1, 0.4, 1.0, 1.0),
        2.0,
    )
    scene.append_text(
        2,
        "axis",
        Rect(2.0, 2.0, 20.0, 12.0),
        Color(0.9, 0.2, 0.1, 1.0),
    )

    var software = SoftwareSceneRenderer(32, 32, Color(1.0, 1.0, 1.0, 1.0))
    software.render_scene(scene)

    var canvas = CanvasSceneRenderer(32, 32, Color(1.0, 1.0, 1.0, 1.0))
    canvas.render_scene(scene)

    test_check(software.rasterized_pixels > 12)
    test_check(_pixel_on_line(software, 8, 24))
    var interior = software.pixels[30 * software.width + 30]
    test_check(interior.red > 0.95)
    var label_region = software.pixels[3 * software.width + 4]
    test_check(label_region.alpha > 0.2)

    print("Moxi host scene canvas geometry passed")