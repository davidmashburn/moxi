"""Linear-axis paint order is opt-in and preserves existing primitives."""

from moxi.geometry import Rect
from moxi.scene import Scene, SCENE_LINE, SCENE_TEXT
from moxi.scene_text import SceneTextStyle
from moxi.style import Color
from moxi.svg import SvgSceneRenderer
from moxi.testing import test_check
from moxi_plot.axis_text import AxisMeasurements
from moxi_plot.plot_linear_axis import append_linear_axis, LinearAxisOrder
from moxi_plot.plot_point import PlotScale
from moxi_plot import Plot, PlotRuntime, altair_plot_theme


def markup(scene: Scene) raises -> String:
    var renderer = SvgSceneRenderer(720, 360, translate_text=True, translate_lines=True)
    renderer.render_scene(scene)
    return renderer.markup()


def check_axis(length: Float32, horizontal: Bool) raises -> Int:
    var area = Rect(19, 23, length, length)
    var scale = PlotScale(0, 100, 0 if horizontal else length, length if horizontal else 0)
    var style = SceneTextStyle("sans-serif", 10)
    var measurements = AxisMeasurements(style)
    var rule = Color(136, 136, 136, 1)
    var ink = Color(0, 0, 0, 1)
    var defaults = Scene()
    var explicit = Scene()
    var grouped = Scene()
    append_linear_axis(defaults, area, scale, horizontal, rule, ink, style, measurements)
    append_linear_axis(explicit, area, scale, horizontal, rule, ink, style, measurements, order=LinearAxisOrder.INTERLEAVED)
    append_linear_axis(grouped, area, scale, horizontal, rule, ink, style, measurements, order=LinearAxisOrder.TICKS_THEN_LABELS)
    test_check(markup(defaults) == markup(explicit))
    var count = defaults.count() // 2
    test_check(count > 1 and grouped.count() == defaults.count())
    var origin = 930000 if horizontal else 931000
    for i in range(count):
        test_check(defaults.command(2 * i).kind == SCENE_LINE)
        test_check(defaults.command(2 * i).id == origin + 256 + i)
        test_check(defaults.command(2 * i + 1).kind == SCENE_TEXT)
        test_check(defaults.command(2 * i + 1).id == origin + 512 + i)
        test_check(grouped.command(i).kind == SCENE_LINE)
        test_check(grouped.command(i).id == origin + 256 + i)
        test_check(grouped.command(count + i).kind == SCENE_TEXT)
        test_check(grouped.command(count + i).id == origin + 512 + i)
        var before = Scene()
        var after = Scene()
        before.commands.append(defaults.command(2 * i))
        before.commands.append(defaults.command(2 * i + 1))
        after.commands.append(grouped.command(i))
        after.commands.append(grouped.command(count + i))
        test_check(markup(before) == markup(after))
    return count


def main() raises:
    var short_count = check_axis(120, True)
    var long_count = check_axis(685, True)
    test_check(short_count != long_count)
    _ = check_axis(120, False)
    _ = check_axis(311, False)
    var runtime = PlotRuntime(Rect(0, 0, 720, 360))
    runtime.plot = Plot(Rect(0, 0, 720, 360), altair_plot_theme())
    var defaults = runtime.build_scene(closed_axis_frame=True)
    var explicit = runtime.build_scene(closed_axis_frame=True, linear_axis_order=LinearAxisOrder.INTERLEAVED)
    test_check(markup(defaults) == markup(explicit))
    var ordered = runtime.build_scene(closed_axis_frame=True, linear_axis_order=LinearAxisOrder.TICKS_THEN_LABELS)
    var x_domain = -1
    var y_domain = -1
    var last_x_tick = -1
    var first_x_label = ordered.count()
    var last_y_tick = -1
    var first_y_label = ordered.count()
    for i in range(ordered.count()):
        var identity = ordered.command(i).id
        if identity >= 930256 and identity < 930512:
            last_x_tick = i
        elif identity >= 930512 and identity < 931000:
            first_x_label = min(first_x_label, i)
        elif identity >= 931256 and identity < 931512:
            last_y_tick = i
        elif identity >= 931512 and identity < 932000:
            first_y_label = min(first_y_label, i)
        elif identity == 150:
            x_domain = i
        elif identity == 151:
            y_domain = i
    test_check(last_x_tick >= 0 and last_y_tick >= 0)
    test_check(last_x_tick < first_x_label and first_x_label < x_domain)
    test_check(x_domain < last_y_tick and last_y_tick < first_y_label and first_y_label < y_domain)
    print("Linear-axis default and opt-in order passed at multiple tick counts")
