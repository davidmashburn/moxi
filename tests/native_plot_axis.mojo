"""Run against the AppKit host so accidentally selecting the SVG fallback fails."""
from moxi.scene_text import SceneTextStyle
from moxi.testing import test_check
from moxi.geometry import Rect
from moxi.scene import SCENE_TEXT
from moxi import Point, Color, SvgSceneRenderer
from moxi_plot.plotting import _fit_label
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_view import PlotView
from moxi_plot.plot_marks import PLOT_GANTT, PLOT_POPULATION_PYRAMID
from moxi_plot import Plot, altair_plot_theme
from moxi_plot.axis_text import measure_axis_line
from plotting import check_proportional_axes



def _whole_cluster_prefix(fitted: String, source: String, cluster: String) -> Bool:
    if fitted == source or fitted == "":
        return True
    var count = fitted.count_codepoints()
    if String(fitted[codepoint=count-1:count]) != "…":
        return False
    var prefix = String(fitted[codepoint=0:count-1])
    if prefix.count_codepoints() % cluster.count_codepoints() != 0:
        return False
    return prefix == String(source[codepoint=0:prefix.count_codepoints()])


def check_unicode_categories() raises:
    # Exact, independently specified clusters: no boundary helper as the oracle.
    var clusters: List[String] = ["é", "界", "عَ", "❤️‍🔥"]
    var labels = List[String]()
    var style = SceneTextStyle("sans-serif", 14)
    var broken = 0
    var fit_clusters: List[String] = ["é", "界", "عَ", "👩🏽‍💻", "❤️", "❤️‍🔥", "1️⃣", "🏳️‍🌈", "عۖ"]
    for cluster in fit_clusters:
        var label = ""
        for _ in range(12):
            label += cluster

        for width in range(0, 401):
            var available = Float32(width) / 2
            var fitted = _fit_label(label, available, style)
            if not _whole_cluster_prefix(fitted, label, cluster):
                if broken < 8:
                    print("split|", cluster, "|", available, "|", fitted)
                broken += 1
            test_check(fitted == "" or measure_axis_line(fitted, style).advance <= available)
    print("grapheme_splits|", broken)
    test_check(broken == 0)

    for cluster in clusters:
        var label = ""
        for _ in range(12):
            label += cluster
        labels.append(label)

    var data = PlotDataTable()
    _ = data.add_string_column("category")
    _ = data.add_float_column("value")
    _ = data.add_float_column("other")
    for row in range(len(labels)):
        _ = data.append_with_key(100 + row, 0, 0)
        _ = data.set_string_field("category", row, labels[row])
        _ = data.set_float_field("value", row, Float32(10 + row))
        _ = data.set_float_field("other", row, Float32(20 + row))
    var marks: List[Int] = [PLOT_GANTT, PLOT_POPULATION_PYRAMID]
    for mark in marks:
        var spec = PlotSpec("Unicode categories")
        _ = spec.add_catalog_mark(mark, "rows", "category", "value", y2_field="other")
        spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
        var wide = Rect(17, 23, 960, 480)
        var view = PlotView(spec, data, wide, theme=altair_plot_theme())
        var original = SvgSceneRenderer(1000, 530)
        original.render_scene(view.build_scene())
        var csv = view.data_table_csv()
        var widths: List[Float32] = [240, 120, 320, 960]
        for width in widths:
            var bounds = Rect(17, 23, width, 480)
            view.set_bounds(bounds)
            var visible = 0
            var scene = view.build_scene()
            for command in scene.commands:
                if command.kind != SCENE_TEXT or command.id < 900 or command.id >= 904:
                    continue
                var row = 3 - (command.id - 900)
                test_check(_whole_cluster_prefix(command.text, labels[row], clusters[row]))
                var line = measure_axis_line(command.text, command.text_style)
                # Category labels use end alignment and an alphabetic baseline.
                var ink_left = command.bounds.x - line.advance + line.left
                var ink_right = command.bounds.x - line.advance + line.right
                var baseline = command.bounds.y + command.bounds.height
                test_check(ink_left >= bounds.x and ink_right <= bounds.x + bounds.width)
                test_check(baseline - line.above >= bounds.y)
                test_check(baseline + line.below <= bounds.y + bounds.height)
                print("ink|", mark, "|", width, "|", command.text, "|", command.bounds.x, "|", baseline)
                visible += 1
            test_check(visible == 4)
            test_check(view.data_table_csv() == csv)
            for row in range(4):
                test_check(view.runtime.plot.series[0].category_labels[3-row] == labels[row])
            for index in range(len(view.runtime.plot.series[0].points)):
                var point = view.runtime.plot.series[0].points[index]
                if not point.interactive:
                    continue
                var semantic = view.runtime.plot.accessibility().node_for_id(500000 + (index // 2 * 2 if mark == PLOT_POPULATION_PYRAMID else index))
                test_check(semantic.value.find(labels[point.row_key - 100]) >= 0)
                point.x = (point.x + point.x2) / 2
                point.y = (point.y + point.y2) / 2
                var hit = view.runtime.hit_test(view.runtime.plot.screen_point(point), 0)
                test_check(hit.found() and hit.row_key == point.row_key)
            print("consumer|", mark, "|", width, "|", visible)
        var restored = SvgSceneRenderer(1000, 530)
        restored.render_scene(view.build_scene())
        test_check(original.markup() == restored.markup())


def main() raises:
    check_unicode_categories()
    var mono = SceneTextStyle("monospace", 14)
    var wide = measure_axis_line("WWW", mono)
    var thin = measure_axis_line("iii", mono)
    test_check(abs(wide.advance - thin.advance) < 0.001)
    var fallback = SceneTextStyle("Missing Moxi Fixture Family", 14, fallback="monospace")
    test_check(measure_axis_line("iii", fallback).advance == thin.advance)
    var sans = SceneTextStyle("sans-serif", 14)
    test_check(measure_axis_line("g", sans).below > measure_axis_line("W", sans).below)
    var theme = altair_plot_theme()
    var plot = Plot(Rect(0, 0, 400, 238), theme)
    plot.set_title("W")
    var initial_top = plot.plot_area.y
    plot.set_title("Ǻ")
    test_check(plot.plot_area.y > initial_top)
    var accented = measure_axis_line(plot.title, theme.title_style.value())
    var found = False
    for c in plot.build_scene().commands:
        if c.id == 400:
            found = True
            test_check(c.bounds.y + c.bounds.height >= 5 + accented.above)
    test_check(found)
    plot.set_title("W")
    test_check(plot.plot_area.y == initial_top)
    check_proportional_axes()
    print("Native plot axis measurements and resize regressions passed")
