"""Statistical plot recipes and derived-table contract tests."""

from std.math import isfinite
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


def main() raises:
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
