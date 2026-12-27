"""Series identity and nearest-point hit results: `PlotSeries` and `PlotHit`."""


from std.collections import List


from moxi.style import Color
from .plot_marks import PLOT_LINE
from .plot_point import PlotPoint


@fieldwise_init
struct PlotLayoutLabel(ImplicitlyCopyable):
    var text: String
    var x: Float32
    var y: Float32
    var dx: Float32
    var dy: Float32
    var align_end: Bool


struct PlotSeries:
    """Stable identity, style, and points for one plotted series."""

    var id: Int
    var label: String
    var kind: Int
    var color: Color
    var line_width: Float32
    var marker_size: Float32
    var opacity: Float32
    var points: List[PlotPoint]
    var category_labels: List[String]
    var categories_on_y: Bool
    var legend_labels: List[String]
    var legend_colors: List[Color]
    var layout_labels: List[PlotLayoutLabel]
    var visible: Bool
    var has_layout_domain: Bool
    var layout_x_min: Float32
    var layout_x_max: Float32
    var layout_y_min: Float32
    var layout_y_max: Float32
    # Project narrow numeric ranges in local coordinates. Ticks retain source units.
    var layout_x_origin: Float64
    var layout_x_unit: Float64
    var layout_y_origin: Float64
    var layout_y_unit: Float64

    def __init__(
        out self,
        id: Int,
        label: String,
        color: Color,
        kind: Int = PLOT_LINE,
    ):
        self.id = id
        self.label = label
        self.kind = kind
        self.color = color
        self.line_width = 2.0
        self.marker_size = 6.0
        self.opacity = 1.0
        self.points = List[PlotPoint]()
        self.category_labels = List[String]()
        self.categories_on_y = False
        self.legend_labels = List[String]()
        self.legend_colors = List[Color]()
        self.layout_labels = List[PlotLayoutLabel]()
        self.visible = True
        self.has_layout_domain = False
        self.layout_x_min = 0.0
        self.layout_x_max = 1.0
        self.layout_y_min = 0.0
        self.layout_y_max = 1.0
        self.layout_x_origin = 0.0
        self.layout_x_unit = 1.0
        self.layout_y_origin = 0.0
        self.layout_y_unit = 1.0

    def append(mut self, point: PlotPoint):
        self.points.append(point)

    def point_size(self, index: Int) -> Float32:
        var size = self.points[index].size
        return size if size != 6.0 else self.marker_size

    def count(self) -> Int:
        return len(self.points)


struct PlotHit(ImplicitlyCopyable):
    """Nearest point hit result for interaction and accessibility overlays."""

    var series_id: Int
    var point_index: Int
    var row_key: Int
    var distance_squared: Float32

    def __init__(out self):
        self.series_id = -1
        self.point_index = -1
        self.row_key = -1
        self.distance_squared = 0.0

    def found(self) -> Bool:
        return self.series_id != -1 and self.point_index != -1


