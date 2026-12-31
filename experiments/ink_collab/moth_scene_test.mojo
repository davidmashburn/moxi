"""Check path replay and actual wing pixels with Moxi's portable renderer."""

from moxi.scene import Scene, SCENE_PATH
from moxi.scene_path import SCENE_PATH_MOVE_TO, SCENE_PATH_CUBIC_TO, SCENE_PATH_CLOSE
from moxi.canvas_renderer import CanvasSceneRenderer
from moth import project_moth
from moth_scene import draw_moth, moth_bitmap


def main() raises:
    with open("examples/vector_editor/fixtures/moth.svg", "r") as f:
        var svg = project_moth(f.read(), 0xFF0000, 0x0000FF)
        var scene = Scene()
        draw_moth(scene, svg, 10, 20, 0.25)
        assert scene.count() == 19
        for command in scene.commands:
            assert command.kind == SCENE_PATH and command.has_typed_path
            assert command.typed_path.valid and command.typed_path.count() > 1
        ref wing = scene.commands[0].typed_path
        assert wing.command(0).kind == SCENE_PATH_MOVE_TO
        assert wing.command(0).point1.x == 114.5 and wing.command(0).point1.y == 120.25
        assert wing.command(1).kind == SCENE_PATH_CUBIC_TO
        assert wing.command(1).point2.x == 70.5 and wing.command(1).point2.y == 68.5
        assert wing.command(wing.count() - 1).kind == SCENE_PATH_CLOSE
        ref antenna = scene.commands[5]
        assert antenna.fill.alpha == 0 and antenna.stroke.alpha == 1
        assert antenna.stroke_width == 0.75 and antenna.typed_path.count() == 2

        var renderer = CanvasSceneRenderer(240, 300)
        renderer.render_scene(scene)
        assert renderer.error_count() == 0 and renderer.fallback_count == 0
        # Page coordinates (300,400) and (536,400) avoid spots and body.
        var left = renderer.pixel(85, 120)
        var right = renderer.pixel(144, 120)
        assert left.red == 1 and left.blue == 0 and left.alpha == 1
        assert right.red == 0 and right.blue == 1 and right.alpha == 1
        assert renderer.pixel(5, 10).alpha == 0

        var image = moth_bitmap(svg, 0.25)
        assert image.width == 209 and image.height == 261
        assert len(image.pixels) == image.width * image.height * 4
        var l = 4 * (100 * image.width + 75)
        var r = 4 * (100 * image.width + 134)
        assert image.pixels[l] == 255 and image.pixels[l + 2] == 0
        assert image.pixels[r] == 0 and image.pixels[r + 2] == 255
        assert image.pixels[l + 3] == 255 and image.pixels[3] == 0

        var rejected = False
        try:
            draw_moth(scene, svg, 0, 0, 0)
        except:
            rejected = True
        assert rejected and scene.count() == 19
        rejected = False
        try:
            _ = moth_bitmap(svg, 10)
        except:
            rejected = True
        assert rejected
    print("Passed 19 typed moth paths, placement, stroke scaling and RGBA preview")
