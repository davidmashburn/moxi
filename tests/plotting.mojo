"""First-class plot model and scene-output contract test."""

from moxi import (
    CanvasSceneRenderer,
    Color,
    Point,
    Rect,
    SoftwareSceneRenderer,
    SCENE_LINE,
    SCENE_PATH,
    SCENE_CLIP,
    SCENE_POP_CLIP,
    test_check,
)
from moxi_plot import (
    CHANNEL_X2,
    PlotDataTable,
    PlotSpec,
    plot_from_spec,
    PLOT_BAR,
    PLOT_COLUMN,
    PLOT_HISTOGRAM,
    PLOT_DONUT,
    PLOT_LINE,
    PLOT_AREA,
    PLOT_STEP,
    PLOT_BAND,
    PLOT_SCATTER,
    PLOT_DOT,
    PLOT_BUBBLE,
    Plot,
    PlotPoint,
    PlotScale,
    SCALE_BAND,
    SCALE_LINEAR,
    SCALE_LOG,
    SCALE_POWER,
    SCALE_SQRT,
    SCALE_SYMLOG,
    altair_plot_theme,
)
from moxi.scene_text import SceneTextStyle, TEXT_ALIGN_CENTER, TEXT_ALIGN_END
from moxi_plot.plotting import (
    PLOT_COMPOSITION_HORIZONTAL,
    PLOT_COMPOSITION_LAYER,
    PLOT_COMPOSITION_VERTICAL,
    SelectedMarkers,
)
from moxi_plot.axis_text import measure_axis_line
from std.math import ceil
from moxi_demo.plot_fixtures import make_plot_scenario


def check_reversed_panels() raises:
    for composition in [PLOT_COMPOSITION_LAYER, PLOT_COMPOSITION_HORIZONTAL, PLOT_COMPOSITION_VERTICAL]:
        var plot = Plot(Rect(17, 23, 640, 480))
        var faceted = composition == PLOT_COMPOSITION_LAYER
        if faceted:
            plot.set_facet("row", "column")
        else:
            plot.set_composition(composition)
        for panel in range(2):
            var series = plot.add_series(String(panel), Color(1, 0, 0, 1), PLOT_SCATTER)
            var group = String(panel) if faceted else String("")
            for value in [0, 2, 8, 10]:
                _ = plot.add_point_with_key(
                    series, Float32(value), Float32(value), 100 * panel + value, group, group,
                )
        plot.set_x_domain(0, 10)
        plot.set_y_domain(0, 10)
        plot.set_x_scale(SCALE_LINEAR, reverse=True)
        plot.set_y_scale(SCALE_LINEAR, reverse=True)
        for independent in [False, True]:
            plot.set_facet_scale_resolution(faceted and independent, faceted and independent)
            plot.set_bounds(Rect(17, 23, Float32(420 if independent else 640), 450))
            var area = plot.plot_area
            for panel in range(2):
                # (2, 2) belongs at 80% from the left and 20% from the top.
                var x: Float32 = 0.8
                var y: Float32 = 0.2
                if faceted or composition == PLOT_COMPOSITION_HORIZONTAL:
                    x = (Float32(panel) + x) / 2
                if faceted or composition == PLOT_COMPOSITION_VERTICAL:
                    y = (Float32(panel) + y) / 2
                var expected = Point(area.x + area.width * x, area.y + area.height * y)
                var actual = plot.screen_point(plot.series[panel].points[1])
                test_check(abs(actual.x - expected.x) < 0.001)
                test_check(abs(actual.y - expected.y) < 0.001)
                test_check(plot.hit_test(expected, 1).row_key == 100 * panel + 2)


def check_independent_scale_updates() raises:
    var plot = Plot(Rect(0, 0, 0, 0))
    plot.set_facet("region")
    var series = plot.add_series("values", Color(1, 0, 0, 1), PLOT_SCATTER)
    for value in [0, 1, 10, 100]:
        _ = plot.add_point_with_key(series, Float32(value), Float32(value), 10 + value, "west")
    _ = plot.add_point_with_key(series, 200, 200, 210, "east")
    plot.fit_to_data()
    plot.set_facet_scale_resolution(True, True)
    plot.set_bounds(Rect(17, 23, 640, 480))
    var point = plot.series[0].points[2]
    var area = plot.plot_area
    var linear = plot.screen_point(point)
    test_check(abs(linear.x - area.x - area.width * 0.1) < 0.001)
    test_check(abs(linear.y - area.y - area.height * 0.45) < 0.001)
    plot.set_x_scale(SCALE_LOG)
    var mixed = plot.screen_point(point)
    test_check(abs(mixed.x - area.x - area.width * 0.5) < 0.001)
    test_check(mixed.y == linear.y)
    plot.set_y_scale(SCALE_LOG)
    var center = plot.screen_point(point)
    test_check(center.x == mixed.x)
    test_check(abs(center.y - area.y - area.height * 0.25) < 0.001)
    test_check(plot.hit_test(center, 1).row_key == 20)
    plot.set_x_scale(SCALE_POWER, 2)
    var powered = plot.screen_point(point)
    test_check(abs(powered.x - area.x - area.width * 0.01) < 0.001)
    plot.set_x_scale(SCALE_LINEAR)
    plot.set_y_scale(SCALE_LINEAR)
    test_check(plot.screen_point(point).x == linear.x)
    test_check(plot.screen_point(point).y == linear.y)


def check_shared_panel_gestures() raises:
    for composition in [PLOT_COMPOSITION_LAYER, PLOT_COMPOSITION_HORIZONTAL, PLOT_COMPOSITION_VERTICAL]:
        var plot = Plot(Rect(17, 23, 640, 480))
        var faceted = composition == PLOT_COMPOSITION_LAYER
        if faceted:
            plot.set_facet("row", "column")
        else:
            plot.set_composition(composition)
        for panel in range(3):
            var series = plot.add_series(String(panel), Color(1, 0, 0, 1), PLOT_SCATTER)
            var group = String(panel) if faceted else String("")
            _ = plot.add_point_with_key(series, 4, 6, 100 + panel, group, group)
        for reverse in [False, True]:
            plot.set_x_scale(SCALE_LINEAR, reverse=reverse)
            plot.set_y_scale(SCALE_LINEAR, reverse=not reverse)
            for panel in range(3):
                plot.set_x_domain(0, 10)
                plot.set_y_domain(0, 10)
                var point = plot.series[panel].points[0]
                var anchor = plot.screen_point(point)
                plot.zoom(2, anchor)
                var zoomed = plot.screen_point(point)
                test_check(abs(zoomed.x - anchor.x) < 0.001 and abs(zoomed.y - anchor.y) < 0.001)
                test_check(plot.hit_test(anchor, 1).row_key == 100 + panel)
                plot.pan(Point(12, -9))
                var moved = plot.screen_point(point)
                test_check(abs(moved.x - anchor.x - 12) < 0.001 and abs(moved.y - anchor.y + 9) < 0.001)
                test_check(plot.hit_test(moved, 1).row_key == 100 + panel)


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

    # Both directions must survive a collapsed layout. Set the direction
    # again while hidden to distinguish a new request from the old range.
    var hidden = Rect(0, 0, 1, 1)
    var restored = Rect(0, 0, 400, 238)
    for reverse in [True, False]:
        band.set_bounds(hidden)
        test_check(band.plot_area.width == 0 and band.plot_area.height == 0)
        band.set_x_scale(SCALE_BAND, reverse=reverse)
        band.set_y_scale(SCALE_LINEAR, reverse=reverse)
        for _ in range(2):
            band.set_bounds(restored)
            test_check((band.x_scale.map(0) > band.x_scale.map(2)) == reverse)
            test_check((band.y_scale.map(0) < band.y_scale.map(1)) == reverse)
            band.set_bounds(hidden)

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


def check_fitted_projection() raises:
    var theme = altair_plot_theme()
    var plot = Plot(Rect(0, 0, 720, 360), theme)
    var layer = plot.add_series("sample", theme.mark, PLOT_SCATTER)
    plot.series[0].marker_size = theme.marker_diameter
    _ = plot.add_point(layer, 57, 84)
    plot.set_title("Response")
    plot.set_legend_visible(False)
    plot.set_x_domain(0, 100)
    plot.set_y_domain(0, 100)
    var center = plot.screen_point(plot.series[0].points[0])
    # Exact interpolation on [29, 714] and [338, 27], rounded at the end.
    test_check(center.x == Float32(419.45) and center.y == Float32(76.76))
    var markers = SelectedMarkers()
    for selected in range(2):
        if selected:
            _ = markers.add((0, 0))
        var radius = (theme.selection_diameter if selected else theme.marker_diameter) / 2
        var hit = plot.hit_painted_circle(center, markers)
        test_check(hit.row_key == 0 and hit.distance_squared == 0)
        var found = False
        for cmd in plot.build_scene(selected_markers=markers).commands:
            if cmd.id == 2000 + layer * 100:
                test_check(cmd.corner_radius == radius)
                test_check(cmd.bounds.x + radius == center.x and cmd.bounds.y + radius == center.y)
                found = True
        test_check(found)
        test_check(plot.hit_painted_circle(Point(center.x + radius - 0.001, center.y), markers).row_key == 0)
        test_check(not plot.hit_painted_circle(Point(center.x + radius + 0.001, center.y), markers).found())
    # The same input still uses the ordinary mapper outside fitted scatter.
    plot.fit_scatter_symbols = False
    test_check(plot.screen_point(plot.series[0].points[0]).x == plot.x_scale.map(57))
    plot.fit_scatter_symbols = True
    _ = plot.add_point(layer, 100, 0)
    plot.update_plot_area()
    var edge = plot.screen_point(plot.series[0].points[1])
    test_check(edge.x == plot.x_scale.pixel_max and edge.y == plot.y_scale.pixel_min)
    plot.set_x_scale(SCALE_LINEAR, reverse=True)
    plot.set_y_scale(SCALE_LINEAR, reverse=True)
    _ = plot.add_point(layer, 110, -10)
    plot.update_plot_area()
    var outside = plot.screen_point(plot.series[0].points[2])
    test_check(outside.x < plot.plot_area.x and outside.y < plot.plot_area.y)
    test_check(plot.bounds.contains(outside))


def check_fitted_margins() raises:
    # At provisional width 400 the extrapolated x is just above 428 in
    # Float32. Rounding it down to 428 before fitting loses a pixel of margin.
    var theme = altair_plot_theme()
    var plot = Plot(Rect(11, 13, 400, 260), theme)
    var layer = plot.add_series("probe", theme.mark, PLOT_SCATTER)
    _ = plot.add_point(layer, 107, 50)
    _ = plot.add_point(layer, 0, 0)
    _ = plot.add_point(layer, 43, 71)
    plot.set_title("Calibrated")
    plot.set_legend_visible(False)
    plot.set_x_domain(0, 100)
    plot.set_y_domain(0, 100)
    test_check(plot.plot_area.width == 334)
    var markers = SelectedMarkers()
    test_check(plot.hit_painted_circle(Point(394.875, 145.5), markers).row_key == 0)
    test_check(not plot.hit_painted_circle(Point(400.875, 145.5), markers).found())


def check_fitted_packet_sampling() raises:
    # Row 0 rounds across the boundary of the last two grid columns.
    # Sampling must keep rows 0 and 1 while drawing at the corrected centers.
    var theme = altair_plot_theme()
    var plot = Plot(Rect(0, 0, 720, 360), theme)
    var layer = plot.add_series("probe", theme.mark, PLOT_SCATTER)
    _ = plot.add_point(layer, 83.33332824707031, 50)
    _ = plot.add_point(layer, 91.66666412353516, 50)
    for _ in range(16):
        _ = plot.add_point(layer, 75, 50)
    plot.set_title("Response")
    plot.set_legend_visible(False)
    plot.set_x_domain(0, 100)
    plot.set_y_domain(0, 100)
    plot.set_scatter_point_limit(17)
    var indices = plot.packet_scatter_indices(layer)
    var packet = plot.build_render_packet()
    test_check(len(indices) == 2 and indices[0] == 0 and indices[1] == 1)
    test_check(packet.instance_count() == 2)
    for i in range(2):
        var item = packet.instance(i)
        var center = plot.screen_point(plot.series[0].points[i])
        test_check(item.bounds.x + item.corner_radius == center.x)
        test_check(item.bounds.y + item.corner_radius == center.y)
        test_check(plot.hit_painted_circle(center, SelectedMarkers()).row_key == i)
    test_check(plot.screen_point(plot.series[0].points[0]).x == Float32(599.83331298828125))


def check_small_symlog():
    for edge in [Float32(1e-30), Float32(2e-16), Float32(1e-13), Float32(1e-8)]:
        for reverse in [False, True]:
            var scale = PlotScale(-edge, edge, 0, 800)
            if reverse:
                scale.set_range(800, 0)
            scale.set_kind(SCALE_SYMLOG)
            for i in range(9):
                # At this scale curvature is smaller than Float32 precision.
                var expected = edge * Float32(i - 4) / 4
                var pixel = Float32((8 - i if reverse else i) * 100)
                test_check(abs(scale.map(expected) - pixel) < 0.001)
                test_check(abs(scale.tick(i, 8) - expected) <= edge * 1e-6)
                test_check(abs(scale.inverse(pixel) - expected) <= edge * 1e-6)

    # Above the old narrow-span cutoff, direct Float32 exp/log also lost precision.
    var scale = PlotScale(-0.0001, 0.0001, 0, 800)
    scale.set_kind(SCALE_SYMLOG)
    var quarter = Float32(0.000024999063)
    test_check(abs(scale.map(quarter) - 500) < 0.001)
    test_check(abs(scale.inverse(500) - quarter) < 1e-10)
    test_check(abs(scale.tick(5, 8) - quarter) < 1e-10)


def check_log_ticks() raises:
    for reverse in [False, True]:
        var plot = Plot(Rect(0, 0, 1600, 480))
        plot.set_x_domain(16777216, 16777256)
        plot.set_x_scale(SCALE_LOG, reverse=reverse)
        var scale = plot.x_scale
        scale.set_range(Float32(500 if reverse else 0), Float32(0 if reverse else 500))
        for i in range(6):
            var expected = Float32(16777216 + i * 8)
            var pixel = Float32((5 - i if reverse else i) * 100)
            test_check(scale.tick(i, 5) == expected and scale.inverse(pixel) == expected)
            test_check(abs(scale.map(expected) - pixel) < 0.001)
        var count = 0
        for command in plot.build_scene().commands:
            if 700 <= command.id <= 705:
                var index = command.id - 700
                var slot = 5 - index if reverse else index
                test_check(command.text == String(Float32(16777216 + slot * 8)))
                count += 1
        test_check(count == 6)
        scale.set_domain(16777216, 16777616)
        for i in range(6):
            var expected = Float32(16777216 + i * 80)
            var pixel = Float32((5 - i if reverse else i) * 100)
            test_check(scale.tick(i, 5) == expected and scale.inverse(pixel) == expected)
            test_check(abs(scale.map(expected) - pixel) < 0.01)
        scale.set_domain(1e38, 1.000008e38)
        for i in range(1, 6):
            test_check(scale.tick(i - 1, 5) < scale.tick(i, 5))
        var edge: Float32 = 3.4028234663852886e38
        scale.set_domain(1, edge)
        test_check(scale.tick(5, 5) == edge and scale.inverse(scale.pixel_max) == edge)


def check_wide_power_scale():
    var edge: Float32 = 3e38
    for kind in [SCALE_POWER, SCALE_SQRT]:
        var scale = PlotScale(-edge, edge, 16, 272)
        scale.set_kind(kind)
        scale.set_power(2)
        for direction in range(2):
            var middle: Float32 = 0 if kind == SCALE_POWER else -edge / 2
            var step = 1 if kind == SCALE_POWER else 2
            var pixel = Float32(16 + 64 * (step if direction == 0 else 4 - step))
            test_check(scale.map(middle) == pixel)
            test_check(scale.inverse(pixel) == middle)
            test_check(scale.tick(step, 4) == middle)
            scale.set_range(272, 16)
        scale.set_domain(-edge, 1)
        test_check(scale.inverse(16) == 1 and scale.tick(4, 4) == 1)
        test_check(scale.inverse(272) == -edge and scale.tick(0, 4) == -edge)


def check_wide_linear_scale():
    var edge: Float32 = 1.7014118346046923e38
    var scale = PlotScale(-edge, edge, 16, 272)
    for direction in range(2):
        for index in range(5):
            var pixel = Float32(16 + 64 * (index if direction == 0 else 4 - index))
            var value = Float32(index - 2) * (edge / 2)
            test_check(scale.map(value) == pixel)
            test_check(scale.inverse(pixel) == value)
        scale.set_range(272, 16)
    scale.set_range(42, 42)
    test_check(scale.map(edge) == 42 and scale.inverse(42) == -edge)
    var shifted = PlotScale(-edge / 2, edge / 2, 16, 272)
    test_check(shifted.map(edge * 1.5) == 272)
    test_check(shifted.map(edge * 1.5, False) == 528)
    var extrapolated = PlotScale(-edge, edge / 2, 16, 272)
    test_check(extrapolated.inverse(400) == edge * 1.25)

    var plot = Plot(Rect(16, 8, 336, 336))
    var layer = plot.add_series("wide", Color(0.2, 0.6, 0.8, 1), PLOT_SCATTER)
    for index in range(3):
        var value = Float32(index - 1) * edge
        _ = plot.add_point_with_key(layer, value, value, 100 + index)
    plot.set_x_domain(-edge, edge)
    plot.set_y_domain(-edge, edge)
    for index in range(3):
        var expected = Point(64 + Float32(index) * 128, 292 - Float32(index) * 128)
        test_check(plot.hit_test(expected, 8).row_key == 100 + index)


def check_log_navigation() raises:
    for reverse in [False, True]:
        var plot = Plot(Rect(0, 0, 640, 480))
        var layer = plot.add_series("anchor", Color(0.2, 0.6, 0.8, 1), PLOT_SCATTER)
        _ = plot.add_point_with_key(layer, 10, 0, 101)
        plot.set_x_domain(1, 100)
        plot.set_y_domain(-9, 99)
        plot.set_x_scale(SCALE_LOG, reverse=reverse)
        plot.set_y_scale(SCALE_SYMLOG, reverse=reverse)
        var anchor = plot.screen_point(plot.series[0].points[0])
        plot.zoom(2, anchor)
        var after = plot.screen_point(plot.series[0].points[0])
        test_check(abs(after.x - anchor.x) < 0.001 and abs(after.y - anchor.y) < 0.001)
        plot.pan(Point(40, -20))
        after = plot.screen_point(plot.series[0].points[0])
        test_check(abs(after.x - anchor.x - 40) < 0.001 and abs(after.y - anchor.y + 20) < 0.001)
        test_check(plot.hit_test(after, 0).row_key == 101)
        test_check(plot.x_scale.domain_is_valid() and plot.y_scale.domain_is_valid())

    var scale = PlotScale(1, 100, 0, 100)
    scale.set_kind(SCALE_LOG)
    scale.pan_pixels(10)
    test_check(scale.domain_is_valid() and abs(scale.map(10) - 60) < 0.001)
    var lo = scale.data_min
    var hi = scale.data_max
    # Out-of-range requests must not leave a zero or infinite endpoint.
    scale.pan_pixels(3000)
    scale.pan_pixels(-3000)
    test_check(scale.data_min == lo and scale.data_max == hi)


def check_power_navigation():
    var edge: Float32 = 1.7014118346046923e38
    for kind in [SCALE_POWER, SCALE_SQRT]:
        for reverse in range(2):
            var left = Float32(128 * reverse)
            var right = 128 - left
            var span = right - left
            var scale = PlotScale(-edge, edge, left, right)
            scale.set_kind(kind)
            scale.set_power(2)
            scale.pan_pixels(0)
            scale.pan_pixels(span)
            scale.zoom_at(0.1, left)
            test_check(scale.data_min == -edge and scale.data_max == edge)
            scale.pan_pixels(span / 4)
            test_check(scale.data_min == -1.5 * edge and scale.data_max == edge / 2)
            scale.set_domain(-edge, edge)
            scale.zoom_at(2, right)
            test_check(scale.data_min == 0 and scale.data_max == edge)
            scale.set_domain(-edge, edge)
            var anchor = left + span * Float32(0.25 if kind == SCALE_POWER else 0.5)
            scale.zoom_at(2, anchor)
            var value: Float32 = 0 if kind == SCALE_POWER else -edge / 2
            test_check(scale.inverse(anchor) == value and scale.map(value) == anchor)
            scale.set_domain(16777216, 16777218)
            scale.zoom_at(10, left)
            test_check(scale.data_min == 16777216 and scale.data_max == 16777218)


def check_linear_navigation():
    var edge: Float32 = 1.7014118346046923e38
    for reverse in range(2):
        var left = Float32(128 * reverse)
        var right = 128 - left
        for sign in range(2):
            var upper = Float32(1 - 2 * sign)
            var asymmetric = PlotScale(-3e38, upper, left, right)
            test_check(asymmetric.inverse(left) == asymmetric.data_min)
            test_check(asymmetric.inverse(right) == upper)
            test_check(asymmetric.tick(5, 5) == upper and asymmetric.tick(99, 5) == upper)
            test_check(asymmetric.tick(1, 0) == upper)
            test_check(asymmetric.tick(-1, 5) == asymmetric.data_min)
            asymmetric.set_range(42, 42)
            test_check(asymmetric.inverse(42) == asymmetric.data_min)

        var scale = PlotScale(-edge, edge, left, right)
        scale.pan_pixels(0)
        test_check(scale.data_min == -edge and scale.data_max == edge)
        scale.pan_pixels(right - left)
        scale.zoom_at(0.1, 64)
        test_check(scale.data_min == -edge and scale.data_max == edge)
        scale.pan_pixels((right - left) / 4)
        test_check(scale.data_min == -edge * 1.5 and scale.data_max == edge / 2)
        scale.set_domain(-edge, edge)
        scale.zoom_at(2, left)
        test_check(scale.data_min == -edge and scale.data_max == 0)
        scale.set_domain(-edge, edge)
        scale.zoom_at(2, right)
        test_check(scale.data_min == 0 and scale.data_max == edge)

    var narrow = PlotScale(16777216, 16777218, 0, 100)
    narrow.zoom_at(10, 0)
    test_check(narrow.data_min == 16777216 and narrow.data_max == 16777218)
    var plot = Plot(Rect(0, 0, 640, 480))
    plot.set_x_domain(-edge, edge)
    plot.set_y_domain(0, 10)
    plot.pan(Point(0, 1))
    test_check(plot.x_scale.data_min == -edge and plot.x_scale.data_max == edge)
    test_check(plot.y_scale.data_min > 0 and plot.y_scale.data_max > 10)


def check_reversed_tick_labels() raises:
    for styled in [False, True]:
        for reverse_x in [False, True]:
            for reverse_y in [False, True]:
                var plot = Plot(Rect(17, 23, 720, 480))
                if styled:
                    plot.label_style = SceneTextStyle("sans-serif", 10, anchored=True)
                var layer = plot.add_series("rows", Color(0, 0, 1, 1), PLOT_SCATTER)
                _ = plot.add_point_with_key(layer, 20, 40, 202)
                plot.set_x_domain(0, 100)
                plot.set_y_domain(0, 100)
                plot.set_x_scale(SCALE_LINEAR, reverse=reverse_x)
                plot.set_y_scale(SCALE_LINEAR, reverse=reverse_y)
                var marker = plot.screen_point(plot.series[plot.series_index(layer)].points[0])
                test_check(plot.hit_test(marker, 0).row_key == 202)
                var count = 0
                for cmd in plot.build_scene().commands:
                    var horizontal = 700 <= cmd.id <= 705
                    if horizontal or 720 <= cmd.id <= 725:
                        var slot = cmd.id - (700 if horizontal else 720)
                        var reversed_axis = reverse_x if horizontal else reverse_y
                        var value = Float32((5 - slot if reversed_axis else slot) * 20)
                        test_check(Float32(Float64(cmd.text)) == value)
                        if horizontal and value == 20:
                            test_check(abs(marker.x - plot.plot_area.x - plot.plot_area.width * Float32(slot) / 5) < 0.001)
                        if not horizontal and value == 40:
                            test_check(abs(marker.y - plot.plot_area.y - plot.plot_area.height * Float32(5 - slot) / 5) < 0.001)
                        count += 1
                test_check(count == 12)


def check_narrow_tick_labels() raises:
    var upper = Float32(1.00000011920928955078125)
    for width in [320, 560]:
        var compact = Plot(Rect(0, 0, Float32(width), 300))
        compact.set_x_domain(1, upper)
        compact.set_y_domain(-upper, -1)
        var compact_scene = compact.build_scene()
        var last_right: Float32 = 0
        var x_count = 0
        var y_count = 0
        for command in compact_scene.commands:
            if 700 <= command.id <= 705 or 720 <= command.id <= 725:
                var box = command.bounds
                test_check(box.width >= Float32(command.text.count_codepoints() * 7))
                test_check(box.x >= 0 and box.x + box.width <= Float32(width))
                if command.id < 720:
                    test_check(box.x >= last_right)
                    last_right = box.x + box.width
                    x_count += 1
                else:
                    test_check(box.x + box.width < compact.plot_area.x)
                    y_count += 1
        test_check(1 <= x_count < 6 and y_count == 6)
        if width == 560:
            test_check(x_count >= 2)
        compact.set_y_domain(0, 100)
        test_check(compact.plot_area.x == 48)
    for styled in [False, True]:
        var plot = Plot(Rect(0, 0, 1400, 480))
        if styled:
            plot.label_style = SceneTextStyle("sans-serif", 10, anchored=True)
        plot.set_x_domain(1, upper)
        plot.set_y_domain(-upper, -1)
        var scene = plot.build_scene()
        var count = 0
        for command in scene.commands:
            var x_tick = 700 <= command.id <= 705
            if x_tick or 720 <= command.id <= 725:
                var index = command.id - (700 if x_tick else 720)
                var lower = Float64(1) if x_tick else -Float64(upper)
                var fraction = (Float64(command.text) - lower) / (Float64(upper) - 1)
                test_check(abs(fraction - Float64(index) / 5) < 1e-6)
                count += 1
        test_check(count == 12)
        test_check(plot.x_scale.tick(1, 5) == 1 and plot.y_scale.tick(4, 5) == -1)


def check_panel_baselines() raises:
    for kind in [PLOT_BAR, PLOT_COLUMN, PLOT_HISTOGRAM]:
        for faceted in [False, True]:
            var plot = Plot(Rect(17, 23, 640, 480))
            if faceted:
                plot.set_facet("row")
            else:
                plot.set_composition(PLOT_COMPOSITION_VERTICAL)
            for panel in range(2):
                var series = plot.add_series(String(panel), Color(1, 0, 0, 1), kind)
                var group = String(panel) if faceted else String("")
                _ = plot.add_point_with_key(series, 1, 1, 10 + panel, group)
            plot.set_x_domain(0, 2)
            plot.set_y_domain(0, 2)
            for reverse in [False, True]:
                plot.set_y_scale(SCALE_LINEAR, reverse=reverse)
                var scene = plot.build_scene()
                var packet = plot.build_render_packet()
                test_check(packet.instance_count() == 2)
                for panel in range(2):
                    var area = plot.plot_area
                    var y = area.y + Float32(panel) * area.height / 2
                    if not reverse:
                        y += area.height / 4
                    var bounds = packet.instance(panel).bounds
                    test_check(abs(bounds.y - y) < 0.001)
                    test_check(abs(bounds.height - area.height / 4) < 0.001)
                    var found = False
                    for command in scene.commands:
                        if command.id == 1000 + plot.series[panel].id * 100:
                            test_check(command.bounds.y == bounds.y)
                            test_check(command.bounds.height == bounds.height)
                            found = True
                    test_check(found)


def check_log_rules() raises:
    # Horizontal rules span the panel and use only the Y coordinate.
    for kind in [SCALE_LOG, SCALE_SYMLOG]:
        for y in [Float32(-1), Float32(0), Float32(0.5), Float32(3)]:
            var data = PlotDataTable()
            test_check(data.append_with_key(38, -5, y))
            var spec = PlotSpec()
            _ = spec.add_rule("threshold")
            var plot = plot_from_spec(spec, data, Rect(0, 0, 640, 480))
            plot.set_x_scale(SCALE_LOG)
            plot.set_y_scale(kind, reverse=True)
            plot.set_x_domain(1, 10)
            plot.set_y_domain(1, 10)
            var packet = plot.build_render_packet()
            var scene = plot.build_scene()
            var seen = 0
            for command in scene.commands:
                if command.id == 1100 + plot.series[0].id:
                    seen += 1
            var expected = 0 if kind == SCALE_LOG and y <= 0 else 1
            test_check(seen == expected and packet.line_count() == expected)
            test_check(packet.emitted_point_count == expected)


def check_log_ticks_and_text() raises:
    for x_axis in [True, False]:
        var data = PlotDataTable()
        var values: List[Float32] = [-2, 10, 0, 0.5, 20]
        for i in range(len(values)):
            var x = values[i] if x_axis else Float32(i + 1)
            var y = Float32(i + 1) if x_axis else values[i]
            test_check(data.append_with_key(100 + i, x, y))
        var spec = PlotSpec()
        _ = spec.add_text("labels")
        _ = spec.add_tick("ticks")
        var plot = plot_from_spec(spec, data, Rect(0, 0, 640, 480))
        if x_axis:
            plot.set_x_scale(SCALE_LOG, reverse=True)
        else:
            plot.set_y_scale(SCALE_LOG)
        plot.set_x_domain(1, 100)
        plot.set_y_domain(1, 100)
        var packet = plot.build_render_packet()
        # Text requires Scene fallback. Only the three valid ticks enter the packet.
        test_check(packet.fallback_required and packet.source_point_count == 10)
        test_check(packet.emitted_point_count == 3 and packet.reduction_count() == 7)
        test_check(packet.line_count() == 3)
        var scene = plot.build_scene()
        for layer in range(2):
            var first_id = (2300 if layer == 1 else 2200) + plot.series[layer].id * 100
            var seen = 0
            for command in scene.commands:
                var row = command.id - first_id
                if row >= 0 and row < len(values):
                    test_check(values[row] > 0 and seen < 3)
                    var point = plot.series[layer].points[row]
                    test_check(point.row_key == 100 + row)
                    var screen = plot.screen_point(point)
                    if layer == 1:
                        var line = packet.line(seen)
                        test_check(screen.x == line.start.x)
                        test_check(abs(screen.y - (line.start.y + line.end.y) / 2) < 0.001)
                    else:
                        test_check(command.bounds.x == screen.x and command.bounds.y == screen.y)
                    seen += 1
            test_check(seen == 3)


def check_log_bars():
    for kind in [PLOT_BAR, PLOT_COLUMN, PLOT_HISTOGRAM]:
        for x_axis in [True, False]:
            for reverse in [False, True]:
                var plot = Plot(Rect(0, 0, 640, 480))
                var layer = plot.add_series("bars", Color(0, 0, 1, 1), kind)
                var values: List[Float32] = [-2, 10, 0, 0.5, 20]
                for i in range(len(values)):
                    var x = values[i] if x_axis else Float32(i + 1)
                    var y = Float32(i + 1) if x_axis else values[i]
                    test_check(plot.add_point_with_key(layer, x, y, 100 + i))
                if x_axis:
                    plot.set_x_scale(SCALE_LOG, reverse=reverse)
                else:
                    plot.set_y_scale(SCALE_LOG, reverse=reverse)
                plot.set_x_domain(1, 100)
                plot.set_y_domain(1, 100)
                var packet = plot.build_render_packet()
                var scene = plot.build_scene()
                # Keep positive, out-of-domain values and the original row IDs.
                test_check(packet.instance_count() == 3)
                var seen = 0
                for command in scene.commands:
                    var row = command.id - (1000 + layer * 100)
                    if row >= 0 and row < len(values):
                        test_check(values[row] > 0 and seen < 3)
                        var bounds = packet.instance(seen).bounds
                        test_check(command.bounds.x == bounds.x and command.bounds.y == bounds.y)
                        test_check(command.bounds.width == bounds.width and command.bounds.height == bounds.height)
                        seen += 1
                test_check(seen == 3 and plot.series[0].count() == 5)
                if x_axis:
                    plot.set_x_scale(SCALE_SYMLOG)
                else:
                    plot.set_y_scale(SCALE_SYMLOG)
                test_check(plot.build_render_packet().instance_count() == 5)


def check_mixed_bar_widths() raises:
    for kind in [PLOT_BAR, PLOT_COLUMN, PLOT_HISTOGRAM]:
        var data = PlotDataTable()
        test_check(data.add_float_column("x2"))
        test_check(data.append_with_key(100, 1, 1))
        test_check(data.set_float_field("x2", 0, 2))
        var spec = PlotSpec()
        var layer = spec.add_layer(kind, "explicit then default", "x", "y", Color(1, 0, 0, 1))
        test_check(spec.encode(layer, CHANNEL_X2, "x2"))
        var plot = plot_from_spec(spec, data, Rect(0, 0, 640, 480))
        var series_id = plot.series[0].id
        test_check(plot.add_point_with_key(series_id, 4, 2, 101))
        plot.set_x_domain(0, 10)
        plot.set_y_domain(0, 4)
        var packet = plot.build_render_packet()
        var scene = plot.build_scene()
        test_check(packet.instance_count() == 2)
        var bounds = packet.instance(1).bounds
        test_check(abs(bounds.width - plot.plot_area.width / 4) < 0.01)
        var found = False
        for command in scene.commands:
            if command.id == 1000 + series_id * 100 + 1:
                test_check(abs(command.bounds.x - bounds.x) < 0.01)
                test_check(abs(command.bounds.width - bounds.width) < 0.01)
                found = True
        test_check(found)


def check_interleaved_paths() raises:
    for columns in [False, True]:
        for kind in [PLOT_LINE, PLOT_STEP, PLOT_AREA, PLOT_BAND]:
            var plot = Plot(Rect(0, 0, 640, 480))
            plot.set_facet("row", "column" if columns else "")
            plot.set_legend_visible(False)
            var series = plot.add_series("panels", Color(0.2, 0.6, 0.8, 1), kind)
            for i in range(12):
                var label = String("A" if i % 2 == 0 else "B")
                var row = String("R") if columns else label
                var column = label if columns else String("")
                test_check(plot.add_point_with_key(
                    series, Float32(i // 2), Float32(1 + i % 2), 4100 + i, row, column
                ))
            plot.set_x_domain(0, 5)
            plot.set_y_domain(0, 8)
            plot.set_line_point_limit(4)
            var indices = plot.line_indices(series)
            test_check(len(indices) == 4)
            test_check(indices[0] == 0 and indices[1] == 10 and indices[2] == 1 and indices[3] == 11)
            var packet = plot.build_render_packet()
            var scene = plot.build_scene()
            var lines = 0
            var paths = 0
            for command in scene.commands:
                if command.kind == SCENE_LINE and 3000 <= command.id < 4000:
                    lines += 1
                if command.kind == SCENE_PATH and command.id == 1200 + series:
                    test_check(command.has_typed_path and paths < 2)
                    var zero = plot.series[0].points[paths]
                    zero.y = 0
                    var left = plot.screen_point(zero)
                    zero.x = 5
                    var right = plot.screen_point(zero)
                    test_check(String(" L ", right.x, " ", left.y, " L ", left.x, " ", left.y, " Z") in command.path_data)
                    paths += 1
            if kind == PLOT_AREA or kind == PLOT_BAND:
                test_check(paths == 2 and packet.fallback_required)
            else:
                var expected = 4 if kind == PLOT_STEP else 2
                test_check(lines == expected and packet.line_count() == expected)
                test_check(packet.source_point_count == 12 and packet.emitted_point_count == 4)
                plot.series[0].points[2].opacity = 0
                test_check(not plot.source_style_allows_hit(0, 0))
                test_check(plot.source_style_allows_hit(0, 1))
                test_check(plot.source_style_allows_hit(0, 2))
            for i in range(12):
                test_check(plot.series[0].points[i].row_key == 4100 + i)


def check_log_line_breaks() raises:
    for kind in [PLOT_LINE, PLOT_STEP]:
        var plot = Plot(Rect(0, 0, 640, 480))
        plot.set_facet("row")
        var series = plot.add_series("paths", Color(1, 0, 0, 1), kind)
        for i in range(3):
            var x = Float32(i + 1)
            test_check(plot.add_point_with_key(series, x, Float32(0 if i == 1 else 10), 10 + i, "A"))
            test_check(plot.add_point_with_key(series, x, 20, 20 + i, "B"))
        plot.set_x_domain(0, 4)
        plot.set_y_scale(SCALE_LOG)
        plot.set_y_domain(1, 100)
        var unit = 2 if kind == PLOT_STEP else 1
        # With four representatives the invalid middle row is omitted.
        # Only B may connect its two endpoints across that gap.
        for limit in [0, 4]:
            plot.set_line_point_limit(limit)
            var expected = unit if limit else 2 * unit
            var packet = plot.build_render_packet()
            test_check(packet.source_point_count == 6 and packet.line_count() == expected)
            var scene = plot.build_scene()
            var count = 0
            for command in scene.commands:
                if command.kind == SCENE_LINE and 3000 <= command.id < 4000:
                    count += 1
            test_check(count == expected)
        plot.series[0].points[0].opacity = 0
        test_check(not plot.source_style_allows_hit(0, 0))
        plot.set_y_scale(SCALE_LINEAR)
        plot.set_y_domain(0, 100)
        test_check(plot.source_style_allows_hit(0, 0))
        test_check(plot.build_render_packet().line_count() == 2 * unit)


def check_log_area_breaks() raises:
    var white = Color(1, 1, 1, 1)
    for kind in [PLOT_AREA, PLOT_BAND]:
        for x_axis in [False, True]:
            var plot = Plot(Rect(0, 0, 320, 240))
            plot.background = white
            plot.show_grid = False
            plot.set_legend_visible(False)
            var series = plot.add_series("broken fill", Color(1, 0, 0, 1), kind)
            var xs: List[Float32] = [2, 4, 10, 25, 50]
            for i in range(len(xs)):
                var x = Float32(0) if x_axis and i == 2 else xs[i]
                var y = Float32(-1) if not x_axis and i == 2 else Float32(64)
                test_check(plot.add_point_with_key(series, x, y, 100 + i))
            if x_axis:
                plot.set_x_scale(SCALE_LOG)
            else:
                plot.set_y_scale(SCALE_LOG)
            plot.set_x_domain(1, 100)
            plot.set_y_domain(1, 100)
            var scene = plot.build_scene()
            var paths = 0
            for command in scene.commands:
                if command.kind == SCENE_PATH and command.id == 1200 + series:
                    test_check(command.has_typed_path)
                    paths += 1
            test_check(paths == 2)
            var canvas = CanvasSceneRenderer(320, 240, white)
            var software = SoftwareSceneRenderer(320, 240, white)
            canvas.render_scene(scene)
            software.render_scene(scene)
            for value in [3, 8, 32]:
                var sample = plot.screen_point(PlotPoint(Float32(value), 3))
                var x = Int(sample.x)
                var y = Int(sample.y)
                var expected = Float32(1) if value == 8 else Float32(0)
                test_check(abs(canvas.pixel(x, y).green - expected) < 0.02)
                test_check(abs(software.pixel(x, y).green - expected) < 0.02)
            if x_axis:
                # A constant Y bucket keeps just the endpoints. The omitted
                # log-invalid row must still break the fill between them.
                plot.set_line_point_limit(4)
                test_check(len(plot.line_indices(series)) == 2)
                var reduced = CanvasSceneRenderer(320, 240, white)
                reduced.render_scene(plot.build_scene())
                var gap = plot.screen_point(PlotPoint(10, 32))
                test_check(reduced.pixel(Int(gap.x), Int(gap.y)).green > 0.98)


def check_area_pixels() raises:
    var white = Color(1, 1, 1, 1)
    for kind in [PLOT_AREA, PLOT_BAND]:
        var plot = Plot(Rect(0, 0, 320, 240))
        plot.background = white
        plot.show_grid = False
        plot.set_legend_visible(False)
        var series = plot.add_series("triangle", Color(1, 0, 0, 1), kind)
        test_check(plot.add_point(series, 0, 0))
        test_check(plot.add_point(series, 5, 8))
        test_check(plot.add_point(series, 10, 0))
        test_check(plot.set_series_opacity(series, 0.5))
        plot.set_x_domain(0, 10)
        plot.set_y_domain(0, 10)
        var ink = plot.screen_point(PlotPoint(5, 2))
        var empty = plot.screen_point(PlotPoint(1, 8))
        var scene = plot.build_scene()
        var canvas = CanvasSceneRenderer(320, 240, white)
        var software = SoftwareSceneRenderer(320, 240, white)
        canvas.render_scene(scene)
        software.render_scene(scene)
        test_check(abs(canvas.pixel(Int(ink.x), Int(ink.y)).green - 0.5) < 0.02)
        test_check(abs(software.pixel(Int(ink.x), Int(ink.y)).green - 0.5) < 0.02)
        test_check(canvas.pixel(Int(empty.x), Int(empty.y)).green > 0.98)
        test_check(software.pixel(Int(empty.x), Int(empty.y)).green > 0.98)

        # A missing facet projects into panel zero. Its independent fill
        # must overlap the named group the same way on both renderers.
        plot.set_facet("group")
        test_check(plot.add_point_with_key(series, 0, 0, 11, "A"))
        test_check(plot.add_point_with_key(series, 5, 8, 12, "A"))
        test_check(plot.add_point_with_key(series, 10, 0, 13, "A"))
        plot.set_x_domain(0, 10)
        plot.set_y_domain(0, 10)
        var overlap = plot.build_scene()
        var fills = 0
        for command in overlap.commands:
            if command.id == 1200 + series:
                test_check(command.has_typed_path)
                fills += 1
        test_check(fills == 2)
        var sample = plot.screen_point(plot.series[0].points[1])
        var pixel = Int((sample.y + plot.plot_area.y + plot.plot_area.height) / 2)
        canvas.render_scene(overlap)
        software.render_scene(overlap)
        test_check(abs(canvas.pixel(Int(sample.x), pixel).green - 0.25) < 0.02)
        test_check(abs(software.pixel(Int(sample.x), pixel).green - 0.25) < 0.02)


def check_empty_facet_categories() raises:
    var data = PlotDataTable()
    test_check(data.add_string_column("region"))
    test_check(data.add_string_column("cohort"))
    for row in range(2):
        test_check(data.append_with_key(101 + row, 0.5, 0.5))
        test_check(data.set_string_field("region", row, "", True))
        test_check(data.set_string_field("cohort", row, "L" if row == 0 else "R", True))
    var spec = PlotSpec()
    _ = spec.add_scatter("values", "x", "y")
    spec.set_facet("region", "cohort")
    test_check(spec.validate_data(data))
    var plot = plot_from_spec(spec, data, Rect(0, 0, 640, 480))
    test_check(plot.facet_count() == 1 and plot.facet_column_count() == 2)
    var left = plot.screen_point(plot.series[0].points[0])
    var right = plot.screen_point(plot.series[0].points[1])
    test_check(left.x < right.x)
    test_check(plot.hit_test(left, 0).row_key == 101)
    test_check(plot.hit_test(right, 0).row_key == 102)
    plot.set_facet_scale_resolution(True, True)
    test_check(len(plot.facet_x_scales) == 2 and len(plot.facet_y_scales) == 2)

    # Missing manual keys project to panel zero even with a later blank label.
    test_check(data.set_string_field("region", 0, "A", True))
    test_check(data.set_string_field("cohort", 1, "", True))
    var mixed = plot_from_spec(spec, data, Rect(0, 0, 640, 480))
    var manual = mixed.add_series("missing", Color(1, 0, 0, 1), PLOT_SCATTER)
    test_check(mixed.add_point_with_key(manual, 0.5, 0.5, 103))
    test_check(mixed.set_point(1, 1, 0.5, 0.5))
    mixed.set_facet("region", "cohort")
    test_check(mixed.facet_count() == 2 and mixed.facet_column_count() == 2)
    var missing = mixed.screen_point(mixed.series[1].points[0])
    var blank = mixed.screen_point(mixed.series[0].points[1])
    test_check(missing.x < blank.x and missing.y < blank.y)
    test_check(mixed.clear_series(1))
    test_check(mixed.facet_count() == 0 and mixed.facet_column_count() == 0)


def check_log_markers():
    for kind in [PLOT_SCATTER, PLOT_DOT, PLOT_BUBBLE]:
        for axis in range(2):
            for reverse in range(2):
                var plot = Plot(Rect(0, 0, 640, 480))
                var layer = plot.add_series("log", Color(0, 0, 1, 1), kind)
                for i in range(5):
                    var value = Float32(i * 10 if i % 2 else -i)
                    var other = Float32(20 + i)
                    _ = plot.add_point_with_key(
                        layer, value if axis == 0 else other,
                        other if axis == 0 else value, 101 + i,
                    )
                if axis == 0:
                    plot.set_x_scale(SCALE_LOG, reverse=reverse != 0)
                else:
                    plot.set_y_scale(SCALE_LOG, reverse=reverse != 0)
                plot.set_x_domain(1, 100)
                plot.set_y_domain(1, 100)
                test_check(plot.series[0].count() == 5)
                var selected = SelectedMarkers()
                _ = selected.add((0, 0))
                _ = selected.add((0, 3))
                for limit in range(3):
                    plot.set_scatter_point_limit(limit)
                    var rows = plot.scatter_indices(layer)
                    test_check(len(rows) == (1 if limit == 1 else 2))
                    test_check(rows[0] == 1)
                    var packet_rows = plot.packet_scatter_indices(layer)
                    test_check(len(packet_rows) == len(rows))
                    for index in packet_rows:
                        test_check(index == 1 or index == 3)
                    test_check(plot.build_render_packet(selected).instance_count() == 2)
                    var circles = 0
                    for command in plot.build_scene(selected_markers=selected).commands:
                        var index = command.id - (2000 + layer * 100)
                        if index >= 0 and index < 5:
                            test_check(index == 1 or index == 3)
                            circles += 1
                    test_check(circles == 2)
                    var bad = plot.screen_point(plot.series[0].points[0])
                    test_check(not plot.hit_painted_circle(bad, selected).found())
                    var good = plot.screen_point(plot.series[0].points[3])
                    test_check(plot.hit_painted_circle(good, selected).row_key == 104)


def main() raises:
    check_log_markers()
    check_empty_facet_categories()
    check_log_area_breaks()
    check_area_pixels()
    check_log_line_breaks()
    check_interleaved_paths()
    check_log_rules()
    check_log_ticks_and_text()
    check_log_bars()
    check_mixed_bar_widths()
    check_panel_baselines()
    check_reversed_panels()
    check_independent_scale_updates()
    check_shared_panel_gestures()
    check_reversed_tick_labels()
    check_narrow_tick_labels()
    check_log_navigation()
    check_power_navigation()
    check_linear_navigation()
    check_small_symlog()
    check_log_ticks()
    check_wide_power_scale()
    check_wide_linear_scale()
    check_fitted_packet_sampling()
    check_fitted_margins()
    check_fitted_projection()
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
    symlog.set_domain(-99, 99)
    test_check(abs(symlog.tick(1, 4) + 9) < 0.0001)
    test_check(symlog.tick(2, 4) == 0)
    test_check(abs(symlog.tick(3, 4) - 9) < 0.0001)
    symlog.set_domain(-999, 99)
    for reverse in [False, True]:
        symlog.set_range(Float32(450 if reverse else 50), Float32(50 if reverse else 450))
        var ticks = symlog.ticks(5)
        for index in range(6):
            var pixel = Float32(50 + 80 * (5 - index if reverse else index))
            test_check(abs(symlog.map(ticks[index]) - pixel) < 0.001)
            test_check(abs(symlog.inverse(pixel) - ticks[index]) < 0.001)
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
