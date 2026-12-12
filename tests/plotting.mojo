"""First-class plot model and scene-output contract test."""

from moxi import (
    Color,
    Point,
    Rect,
    SoftwareSceneRenderer,
    SCENE_CLIP,
    SCENE_POP_CLIP,
    test_check,
)
from moxi_plot import (
    PLOT_BAR,
    PLOT_DONUT,
    PLOT_LINE,
    PLOT_SCATTER,
    Plot,
    PlotScale,
    SCALE_BAND,
    SCALE_LINEAR,
    SCALE_SYMLOG,
    altair_plot_theme,
)
from moxi.scene_text import SceneTextStyle, TEXT_ALIGN_CENTER, TEXT_ALIGN_END
from moxi_plot.axis_text import measure_axis_line
from std.math import ceil
from moxi_plot.fixtures import make_plot_scenario


def check_proportional_axes() raises:
    var theme = altair_plot_theme()
    var font = theme.label_style.value()
    var wide = measure_axis_line("WWW", font)
    var narrow = measure_axis_line("iii", font)
    test_check(wide.advance > 3 * narrow.advance)
    var plot = Plot(Rect(0, 0, 400, 238), theme)
    _ = plot.add_series("categories", theme.mark, PLOT_BAR)
    plot.series[0].category_labels = ["iii", "WWW", "iii"]
    plot.set_x_domain(-0.5, 2.5)
    # Three equally spaced centers. Adjacent labels touch when their center
    # spacing equals half the sum of the measured widths.
    var threshold = 80 + ceil(3 * (wide.advance + narrow.advance) / 2)
    var widths: List[Float32] = [400, threshold, threshold - 1, threshold, 400]
    for i in range(len(widths)):
        plot.set_bounds(Rect(0, 0, widths[i], 238))
        var visible = 0
        for c in plot.build_scene().commands:
            if 900 <= c.id < 903:
                visible += 1
                test_check(c.text_style.anchored and c.text_style.align == TEXT_ALIGN_CENTER)
                test_check(abs(c.bounds.x - plot.x_scale.map(Float32(c.id - 900))) < 0.0001)
                test_check(c.bounds.width == (wide.advance if c.id == 901 else narrow.advance))
        test_check(visible == (2 if i == 2 else 3))

    var band = Plot(Rect(0, 0, 400, 238), theme)
    band.x_labels = ["iii", "WWW", "ill"]
    band.set_x_scale(SCALE_BAND)
    band.set_x_domain(-0.5, 2.5)
    for i in range(len(widths)):
        band.set_bounds(Rect(0, 0, widths[i], 238))
        var visible = 0
        for c in band.build_scene().commands:
            if 700 <= c.id <= 702:
                visible += 1
                test_check(c.text == band.x_labels[c.id - 700])
        test_check(visible == (2 if i == 2 else 3))

    # The numeric companion axis on a category plot still uses six ticks.
    # Its end anchors and left margin must accommodate the resolved lines.
    plot.set_y_domain(10000000, 90000000)
    plot.set_bounds(Rect(0, 0, 400, 238))
    var companion_count = 0
    for c in plot.build_scene().commands:
        if 720 <= c.id <= 725:
            companion_count += 1
            test_check(c.text_style.anchored and c.text_style.align == TEXT_ALIGN_END)
            test_check(c.bounds.x >= measure_axis_line(c.text, font).advance)
    test_check(companion_count == 6)

    plot.series[0].categories_on_y = True
    plot.set_y_domain(-0.5, 0.5)
    plot.series[0].category_labels = ["iiiiiiii"]
    plot.set_bounds(Rect(0, 0, 400, 238))
    var narrow_margin = plot.plot_area.x
    plot.series[0].category_labels = ["WWWWWWWW"]
    plot.set_bounds(Rect(0, 0, 400, 238))
    test_check(plot.plot_area.x > narrow_margin)

    var numeric = Plot(Rect(0, 0, 720, 238), theme)
    numeric.set_legend_visible(False)
    numeric.set_title("Assay response by dose")
    numeric.set_x_domain(-0.03, 0.03)
    numeric.set_y_domain(25, 35)
    var numeric_widths: List[Int] = [720, 586, 585, 416, 586, 720]
    for width in numeric_widths:
        numeric.set_bounds(Rect(0, 0, Float32(width), 238))
        var labels = 0
        for c in numeric.build_scene().commands:
            if 930512 <= c.id <= 930524:
                labels += 1
                test_check(c.bounds.y + c.bounds.height == 231.5)
        test_check(labels == (13 if width >= 586 else 7))


def main() raises:
    check_proportional_axes()
    var plot = Plot(Rect(0.0, 0.0, 320.0, 240.0))
    plot.set_title("test plot")
    var line = plot.add_series(
        "line",
        Color(0.2, 0.8, 1.0, 1.0),
        PLOT_LINE,
    )
    var bars = plot.add_series(
        "bars",
        Color(1.0, 0.4, 0.2, 1.0),
        PLOT_BAR,
    )
    test_check(plot.add_point(line, 0.0, 0.0))
    test_check(plot.add_point(line, 1.0, 2.0))
    test_check(plot.add_point(line, 2.0, 1.0))
    test_check(plot.add_point(bars, 0.0, 1.0))
    test_check(plot.point_count(line) == 3)
    test_check(plot.set_series_line_width(line, 3.0))
    test_check(plot.set_point(line, 1, 1.0, 2.5))
    test_check(not plot.add_point(999, 0.0, 0.0))
    plot.fit_to_data()
    var scene = plot.build_scene()
    test_check(scene.count() > 10)
    var tick_bottom: Float32 = -1
    var legend_top: Float32 = -1
    var clip_depth = 0
    for command in scene.commands:
        if command.kind == SCENE_CLIP:
            clip_depth += 1
        elif command.kind == SCENE_POP_CLIP:
            clip_depth -= 1
        if 700 <= command.id <= 705 or 720 <= command.id <= 725:
            test_check(clip_depth == 0)
        if command.id == 700:
            tick_bottom = command.bounds.y + command.bounds.height
        if command.id == 600 + line:
            legend_top = command.bounds.y
    test_check(clip_depth == 0 and tick_bottom > 0 and legend_top >= tick_bottom + 6)
    var ordinary = Plot(Rect(0, 0, 416, 238))
    var plain = ordinary.add_series("points", Color(0, 0, 0, 1), PLOT_SCATTER)
    _ = ordinary.add_point(plain, 110, 50)
    ordinary.set_x_domain(0, 100)
    ordinary.set_y_domain(0, 100)
    test_check(not ordinary.fit_scatter_symbols)
    test_check(ordinary.screen_point(ordinary.series[0].points[0]).x == ordinary.plot_area.x + ordinary.plot_area.width)
    var analytical = Plot(Rect(0, 0, 320, 240), altair_plot_theme())
    analytical.set_x_domain(-0.5, 0.5)
    analytical.set_x_scale(SCALE_LINEAR, reverse=True)
    analytical.set_title("Signed response")
    analytical.set_legend_visible(False)
    test_check(analytical.x_scale.map(-0.5) > analytical.x_scale.map(0.5))
    var analytical_scene = analytical.build_scene()
    var numeric_labels = 0
    var saw_fraction = False
    for command in analytical_scene.commands:
        if 930512 <= command.id < 930768:
            numeric_labels += 1
            if command.text == "−0.3":
                saw_fraction = True
    test_check(numeric_labels == 6 and saw_fraction)
    var shifted = Plot(Rect(0, 0, 720, 360), altair_plot_theme())
    shifted.set_title("Signed response")
    shifted.set_legend_visible(False)
    shifted.set_x_domain(-0.03, 0.03)
    shifted.set_y_domain(25, 35)
    test_check(shifted.plot_area.x == 24)
    var signed_scene = shifted.build_scene()
    var signed_ticks = 0
    for command in signed_scene.commands:
        if 930512 <= command.id < 930768:
            if signed_ticks == 0:
                test_check(command.text == "−0.030")
            elif signed_ticks == 12:
                test_check(command.text == "0.030")
            signed_ticks += 1
    test_check(signed_ticks == 13)
    shifted.set_y_domain(-0.03, 0.03)
    test_check(shifted.plot_area.x == 43)
    # Without a title or a y tick at the upper bound only the outer padding
    # is needed. Keep every grid line even when alternate x labels overlap.
    shifted.set_title("")
    shifted.set_bounds(Rect(0, 0, 416, 238))
    shifted.set_y_domain(25, 35)
    test_check(shifted.plot_area.y == 5 and shifted.plot_area.height == 211)
    var compact_scene = shifted.build_scene()
    var compact_labels = 0
    var compact_grid = 0
    for command in compact_scene.commands:
        if 930512 <= command.id < 930768:
            compact_labels += 1
        if 930000 <= command.id < 930256:
            compact_grid += 1
    test_check(compact_labels == 7 and compact_grid == 13)
    var donut = Plot(Rect(0, 0, 320, 240))
    _ = donut.add_series("donut", Color(1, 0, 0, 1), PLOT_DONUT)
    for specialized in range(2):
        donut.series[0].has_layout_domain = specialized == 1
        var radial_scene = donut.build_scene()
        var cartesian_commands = 0
        for command in radial_scene.commands:
            if command.id == 150 or command.id == 700 or command.id == 101:
                cartesian_commands += 1
        test_check(cartesian_commands == (0 if specialized == 1 else 3))
    var renderer = SoftwareSceneRenderer(320, 240)
    renderer.render_scene(scene)
    test_check(renderer.checksum() > 0)
    var semantics = plot.accessibility()
    test_check(semantics.count() == 3)
    test_check(semantics.is_valid())
    var hit = plot.hit_test(Point(48.0, 176.0), 200.0)
    test_check(hit.found())
    var empty = Plot(Rect(0.0, 0.0, 10.0, 10.0))
    empty.fit_to_data()
    test_check(empty.x_scale.data_max > empty.x_scale.data_min)
    var shared = make_plot_scenario(Rect(0.0, 0.0, 320.0, 240.0))
    test_check(shared.point_count(1) == 12)
    test_check(shared.build_scene().count() > 20)
    var scale = PlotScale(0.0, 10.0, 0.0, 100.0)
    test_check(scale.map(5.0) == 50.0)
    test_check(scale.inverse(50.0) == 5.0)
    scale.zoom_at(2.0, 50.0)
    test_check(scale.data_min == 2.5)
    test_check(scale.data_max == 7.5)
    var symlog = PlotScale(-10.0, 10.0, 0.0, 100.0)
    symlog.set_kind(SCALE_SYMLOG)
    test_check(symlog.map(0.0) == 50.0)
    test_check(symlog.domain_is_valid())
    test_check(len(symlog.ticks(4)) == 5)
    var dense = Plot(Rect(0.0, 0.0, 320.0, 240.0))
    var dense_id = dense.add_series("dense", Color(0.2, 0.8, 0.4, 1.0))
    for index in range(100):
        var value = Float32(index % 11)
        _ = dense.add_point(dense_id, Float32(index), value)
    dense.set_line_point_limit(20)
    var reduced = dense.line_indices(dense_id)
    test_check(len(reduced) <= 20)
    test_check(reduced[0] == 0)
    test_check(reduced[len(reduced) - 1] == 99)
    dense.set_scatter_point_limit(12)
    var scatter_id = dense.add_series("points", Color(0.9, 0.4, 0.2, 1.0), PLOT_SCATTER)
    for index in range(100):
        _ = dense.add_point(scatter_id, Float32(index), Float32(index % 5))
    test_check(len(dense.scatter_indices(scatter_id)) == 12)
    var faceted = Plot(Rect(0.0, 0.0, 320.0, 240.0))
    faceted.set_facet("region", "quarter")
    var facet_id = faceted.add_series("sales", Color(0.3, 0.7, 1.0, 1.0), PLOT_LINE)
    _ = faceted.add_point_with_key(facet_id, 0.0, 1.0, 10, "west", "q1")
    _ = faceted.add_point_with_key(facet_id, 1.0, 2.0, 11, "east", "q2")
    test_check(faceted.facet_count() == 2)
    test_check(faceted.facet_column_count() == 2)
    test_check(faceted.build_scene().count() > 0)

    var independent = Plot(Rect(0.0, 0.0, 320.0, 240.0))
    independent.set_facet("region")
    var independent_id = independent.add_series(
        "values",
        Color(0.45, 0.85, 0.55, 1.0),
    )
    _ = independent.add_point_with_key(independent_id, 0.0, 0.0, 21, "west")
    _ = independent.add_point_with_key(independent_id, 1.0, 1.0, 22, "west")
    _ = independent.add_point_with_key(independent_id, 100.0, 100.0, 23, "east")
    _ = independent.add_point_with_key(independent_id, 200.0, 200.0, 24, "east")
    independent.fit_to_data()
    independent.set_facet_scale_resolution(True, True)
    test_check(independent.facet_scales_are_independent())
    test_check(len(independent.facet_x_scales) == 2)
    test_check(independent.facet_x_scales[0].data_max < independent.facet_x_scales[1].data_min)
    test_check(independent.build_scene().count() > 0)
    print("Moxi plotting test passed")
