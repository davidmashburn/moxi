"""Check isolated PlotView stages against convex half-planes, independent of rasterization."""

from moxi import (
    Color, Point, Rect, SceneCommand, SCENE_PATH, SCENE_PATH_CLOSE,
    SoftwareSceneRenderer, test_check,
)
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_marks import PLOT_FUNNEL
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_view import PlotView


def check_band(command: SceneCommand, rank: Int) raises -> Int:
    ref path = command.typed_path
    test_check(command.has_typed_path and path.count() == 5)
    test_check(path.command(4).kind == SCENE_PATH_CLOSE)
    test_check(command.opacity == 1 and command.fill.alpha == 1)
    var vertices = List[Point]()
    for i in range(4):
        vertices.append(path.command(i).point1)
    test_check((vertices[0].x < vertices[3].x) == (rank < 2))
    var white = Color(1, 1, 1, 1)
    var surface = SoftwareSceneRenderer(640, 420, white)
    surface.draw_scene_command(command)
    var interior = 0
    var exterior = 0
    var missing = 0
    var extra = 0
    for y in range(surface.height):
        for x in range(surface.width):
            var inside = True
            var near = False
            for i in range(4):
                ref a = vertices[i]
                ref b = vertices[(i + 1) % 4]
                var dx = Float64(b.x) - Float64(a.x)
                var dy = Float64(b.y) - Float64(a.y)
                var px = Float64(x) + 0.5 - Float64(a.x)
                var py = Float64(y) + 0.5 - Float64(a.y)
                # Clockwise in screen space. Measure to the finite edge,
                # including the endpoints outside its perpendicular span.
                if dx * py < dy * px:
                    inside = False
                var t = max(Float64(0), min(Float64(1), (px*dx + py*dy) / (dx*dx + dy*dy)))
                px -= t * dx
                py -= t * dy
                if px*px + py*py <= 1:
                    near = True
            if near:
                continue
            var expected = command.fill if inside else white
            var pixel = surface.pixel(x, y)
            var matches = (pixel.red == expected.red and pixel.green == expected.green
                           and pixel.blue == expected.blue and pixel.alpha == expected.alpha)
            if inside:
                interior += 1
                if not matches:
                    missing += 1
            else:
                exterior += 1
                if not matches:
                    extra += 1
    print("rank", rank, "interior", interior, "exterior", exterior, "missing", missing, "extra", extra)
    test_check(interior > 0 and exterior > 0)
    return missing + extra


def main() raises:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_FUNNEL, "Pipeline", "stage", "y")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    var data = PlotDataTable()
    _ = data.add_string_column("stage")
    var stages: List[String] = ["A", "B", "C"]
    var values: List[Float32] = [3, 9, 6]
    for i in range(3):
        _ = data.append_with_key(10 + i, Float32(i), values[i])
        _ = data.set_string_field("stage", i, stages[i])
    var view = PlotView(spec, data, Rect(0, 0, 640, 420))
    var scene = view.build_scene()
    var bands = 0
    var errors = 0
    for command in scene.commands:
        if command.kind == SCENE_PATH:
            errors += check_band(command, bands)
            bands += 1
    test_check(bands == 3 and errors == 0)
