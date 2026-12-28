"""Statistical plot recipes and derived-table contract tests."""

from std.math import inf, isfinite
from moxi_plot import PlotScale
from moxi_plot.plot_point import SCALE_LOG, SCALE_SYMLOG

from moxi import (
    Color,
    Rect,
    test_check,
)
from moxi_plot import (
    PlotDataTable,
    PlotSpec,
    plot_from_spec,
)


def check_constant_magnitudes():
    test_check(not PlotScale(1, inf[DType.float32](), 0, 100).domain_is_valid())
    test_check(not PlotScale(-inf[DType.float32](), 1, 0, 100).domain_is_valid())
    var values: List[Float32] = [0.0, 100000000.0, -100000000.0, 1e38, -1e38, 3.4028234663852886e38, -3.4028234663852886e38]
    for value in values:
        if value != 0.0:
            for kind in [SCALE_LOG, SCALE_SYMLOG]:
                if kind == SCALE_LOG and value < 0.0:
                    continue
                var axis = PlotScale(value, value, 0, 100)
                axis.set_kind(kind)
                test_check(axis.map(axis.data_min) == 0)
                test_check(axis.map(axis.data_max) == 100)
                test_check(axis.inverse(axis.map(value)) == value)
                if kind == SCALE_LOG:
                    axis.set_domain(value, value)
                    test_check(axis.domain_is_valid() and axis.data_min <= value and axis.data_max >= value)
                    test_check(isfinite(axis.data_max) and axis.inverse(axis.map(value)) == value)
                    for index in range(6):
                        test_check(isfinite(axis.tick(index, 5)))
        var source = PlotDataTable()
        for row in range(4):
            _ = source.append_with_key(101+row, value, value)
        var histogram = source.histogram("x",4)
        var density = source.density("x",4)
        var heatmap = source.heatmap("x","y",4,4)
        var area: Float32 = 0
        var total: Float32 = 0
        for row in range(4):
            var width = histogram.float_field_at("x2",row)-histogram.x_at(row)
            test_check(isfinite(width) and width > 0)
            area += width*density.y_at(row)
            total += histogram.y_at(row)
            test_check(histogram.key_at(row) == row)
        test_check(total == 4 and abs(area-1) < 0.0001)
        total = 0
        for row in range(16):
            test_check(heatmap.float_field_at("x2",row)>heatmap.x_at(row))
            test_check(heatmap.float_field_at("y2",row)>heatmap.y_at(row))
            total += heatmap.float_field_at("count",row)
        test_check(total == 4)
        var scale = PlotScale(value,value,0,100)
        test_check(scale.domain_is_valid())
        test_check(isfinite(scale.map(value)))
    # A translated boundary must be identical from either adjacent cell.
    var translated = PlotDataTable()
    for row in range(4):
        _ = translated.append(100000000.0 + Float32(row)*16, 100000000.0 + Float32(row)*16)
    var bins = translated.histogram("x",4)
    var cells = translated.heatmap("x","y",4,4)
    for row in range(3):
        test_check(bins.float_field_at("x2",row) == bins.x_at(row+1))
        test_check(cells.float_field_at("x2",row) == cells.x_at(row+1))
        test_check(cells.float_field_at("y2",row*4) == cells.y_at((row+1)*4))
    var small = PlotDataTable()
    for row in range(4): _ = small.append(Float32(row)*1e-30, Float32(row))
    var density = small.density("x",4)
    var scale = PlotScale(density.y_at(0),density.y_at(0),0,100)
    test_check(scale.domain_is_valid() and isfinite(scale.map(density.y_at(0))))


def _check_finite_regression():
    var high: Float32 = 1.2676506002282294e30
    var low: Float32 = 7.888609052210118e-31
    var wide: Float32 = 1.7014118346046923e38
    for scale_x in [low, high, wide]:
        for scale_y in [low, high]:
            var data = PlotDataTable()
            for i in range(-1, 2):
                _ = data.append(Float32(i) * scale_x, Float32(i) * scale_y)
            _ = data.append_with_key(103, wide, wide, False, True)
            var fit = data.regression("x", "y", 3)
            test_check(fit.row_count() == 3)
            for row in range(3):
                test_check(fit.key_at(row) == row)
                test_check(fit.x_at(row) == Float32(row - 1) * scale_x)
                test_check(fit.y_at(row) == Float32(row - 1) * scale_y)

    # Widening the raw second moments still loses this narrow interval.
    var translated = PlotDataTable()
    for _ in range(17):
        _ = translated.append(16777216.0, 0.0)
    _ = translated.append(16777218.0, 2.0)
    var narrow = translated.regression("x", "y", 3)
    test_check(narrow.x_at(0) == 16777216.0 and narrow.x_at(1) == 16777216.0)
    test_check(narrow.y_at(0) == 0.0 and narrow.y_at(1) == 0.0)
    test_check(narrow.x_at(2) == 16777218.0 and narrow.y_at(2) == 2.0)

    # Very different y magnitudes must not erase a small fitted endpoint.
    var pair = PlotDataTable()
    _ = pair.append(0, high)
    _ = pair.append(1, 1)
    var ends = pair.regression("x", "y", 2)
    test_check(ends.y_at(0) == high and ends.y_at(1) == 1)

    var triple = PlotDataTable()
    _ = triple.append(0, 1)
    _ = triple.append(1, high)
    _ = triple.append(2, 2 * high)
    var mixed = triple.regression("x", "y", 3)
    test_check(mixed.y_at(0) == Float32(5.0 / 6.0))

    var identity = PlotDataTable()
    _ = identity.append(1, 1)
    _ = identity.append(high, high)
    var diagonal = identity.regression("x", "y", 3)
    for i in range(3):
        test_check(diagonal.x_at(i) == diagonal.y_at(i))

    var constant = PlotDataTable()
    _ = constant.append(5.0, high)
    _ = constant.append(5.0, 3.0)
    _ = constant.append(5.0, -high)
    var flat = constant.regression("x", "y", 1)
    test_check(flat.row_count() == 2)
    test_check(flat.x_at(0) == 4.5 and flat.x_at(1) == 5.5)
    test_check(flat.y_at(0) == 1.0 and flat.y_at(1) == 1.0)


def main() raises:
    _check_finite_regression()
    check_constant_magnitudes()
    var data = PlotDataTable()
    _ = data.add_category_column("group")
    var values = [
        Float32(1.0),
        Float32(2.0),
        Float32(2.5),
        Float32(3.0),
        Float32(4.0),
        Float32(5.0),
        Float32(6.0),
        Float32(7.0),
    ]
    for index in range(len(values)):
        _ = data.append(values[index], values[index] * 2.0)
        _ = data.set_category_field(
            "group",
            index,
            "west" if index < 4 else "east",
        )

    var histogram = data.histogram("x", 4)
    test_check(histogram.row_count() == 4)
    test_check(histogram.field_is_valid("x2", 0))
    test_check(histogram.float_field_at("count", 0) > 0.0)

    var density = data.density("x", 4)
    test_check(density.row_count() == 4)
    test_check(density.y_at(0) > 0.0)

    var ecdf = data.ecdf("x")
    test_check(ecdf.row_count() == data.row_count())
    test_check(ecdf.y_at(ecdf.row_count() - 1) == 1.0)

    var boxes = data.box_summary("y", "group")
    test_check(boxes.row_count() == 2)
    test_check(boxes.field_is_valid("low", 0))
    test_check(boxes.float_field_at("median", 0) >= boxes.y_at(0))

    var heatmap = data.heatmap("x", "y", 2, 2)
    test_check(heatmap.row_count() == 4)
    test_check(heatmap.field_is_valid("count", 0))
    test_check(heatmap.field_is_valid("x2", 0))
    test_check(heatmap.field_is_valid("y2", 0))

    var regression = data.regression("x", "y", 8)
    test_check(regression.row_count() == 8)
    test_check(regression.y_at(0) < regression.y_at(7))

    var histogram_spec = PlotSpec("Histogram")
    _ = histogram_spec.add_histogram("distribution", "x", 4)
    test_check(histogram_spec.validate_data(data))
    var histogram_plot = plot_from_spec(
        histogram_spec,
        data,
        Rect(0.0, 0.0, 320.0, 240.0),
    )
    test_check(histogram_plot.series_count() == 1)
    test_check(histogram_plot.build_scene().count() > 0)

    var box_spec = PlotSpec("Boxes")
    _ = box_spec.add_box("groups", "y", "group")
    test_check(box_spec.validate_data(data))
    var box_plot = plot_from_spec(
        box_spec,
        data,
        Rect(0.0, 0.0, 320.0, 240.0),
    )
    test_check(box_plot.series_count() == 1)
    test_check(box_plot.point_count(1) == 2)
    test_check(box_plot.build_scene().count() > 0)

    var heatmap_spec = PlotSpec("Heatmap")
    _ = heatmap_spec.add_heatmap("density", "x", "y", 2, 2)
    test_check(heatmap_spec.validate_data(data))
    var heatmap_plot = plot_from_spec(
        heatmap_spec,
        data,
        Rect(0.0, 0.0, 320.0, 240.0),
    )
    test_check(heatmap_plot.point_count(1) == 4)
    test_check(heatmap_plot.build_scene().count() > 0)

    var regression_spec = PlotSpec("Regression")
    _ = regression_spec.add_regression("fit", "x", "y", 8)
    test_check(regression_spec.validate_data(data))
    var regression_plot = plot_from_spec(
        regression_spec,
        data,
        Rect(0.0, 0.0, 320.0, 240.0),
    )
    test_check(regression_plot.point_count(1) == 8)
    test_check(regression_plot.build_scene().count() > 0)

    print("Moxi plot-statistics test passed")
