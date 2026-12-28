"""First-class, backend-neutral plotting primitives for Moxi.

Plots own data/configuration and emit `Scene` commands. They do not know about
windows, GPU APIs, or a particular text engine, so the same plot can be used
by the software oracle, the macOS Metal path, SVG/Web export, and native
overlays.
"""


from .plot_linear_axis import (
    append_linear_axis, append_linear_grid, linear_layout, remember_linear_labels, AxisLayout, LinearAxisOrder,
)
from .axis_text import AxisMeasurements, measure_axis_line
from .plot_theme import PlotInteractionColors, PlotTheme
from .plot_point import PlotGlyphKind
from moxi.label_font import LABEL_FONT, anchored_label_cell
from std.collections import Dict, List, Set
from std.math import ceil, sqrt, round, isfinite


from moxi.geometry import Point, Rect
from moxi.scene_text import SceneTextStyle, TEXT_ALIGN_CENTER, TEXT_ALIGN_END, TEXT_ALIGN_START
from moxi.text_boundary import previous_text_boundary
from moxi.scene import Scene
from moxi.scene_path import ScenePath, ScenePathStorage
from moxi.style import Color
from moxi.accessibility import AccessibilitySnapshot, ROLE_CANVAS, ROLE_LABEL, Semantics
from moxi.plot_render import PlotRenderPacket
from .plot_data import COLUMN_CATEGORY, COLUMN_STRING, PlotDataTable
from .plot_marks import (
    PLOT_ARC_DIAGRAM,
    PLOT_AREA,
    PLOT_BAND,
    PLOT_BAR,
    PLOT_BARBS,
    PLOT_PUNCHCARD,
    PLOT_BOX,
    PLOT_BUBBLE,
    PLOT_BULLET,
    PLOT_CALENDAR_HEATMAP,
    PLOT_CANDLESTICK,
    PLOT_CATALOG_FIRST,
    PLOT_CATALOG_LAST,
    PLOT_CHORD,
    PLOT_PIE,
    PLOT_DONUT,
    PLOT_RADAR,
    PLOT_GAUGE,
    PLOT_POLAR,
    PLOT_POLAR_BAR,
    PLOT_RADIALBAR,
    PLOT_NIGHTINGALE,
    PLOT_COLUMN,
    PLOT_CONTOUR,
    PLOT_CONTOURF,
    PLOT_DENSITY,
    PLOT_DOT,
    PLOT_ECDF,
    PLOT_EFFECT_SCATTER,
    PLOT_ERROR_BAR,
    PLOT_BUMP,
    PLOT_PARALLEL,
    PLOT_FUNNEL,
    PLOT_GANTT,
    PLOT_GRAPH,
    PLOT_GROUPED_BAR,
    PLOT_HEATMAP,
    PLOT_HEXBIN,
    PLOT_HISTOGRAM,
    PLOT_INTERVAL,
    PLOT_LINE,
    PLOT_LOLLIPOP,
    PLOT_MARIMEKKO,
    PLOT_POPULATION_PYRAMID,
    PLOT_RECT,
    PLOT_REGRESSION,
    PLOT_RULE,
    PLOT_SANKEY,
    PLOT_SCATTER,
    PLOT_SPAN_CHART,
    PLOT_STACKED_BAR,
    PLOT_STEP,
    PLOT_SUNBURST,
    PLOT_TEXT,
    PLOT_TICK,
    PLOT_TREEMAP,
    PLOT_TRICONTOUR,
    PLOT_WATERFALL,
)
from .plot_point import PlotPoint, PlotScale, SCALE_BAND, SCALE_LINEAR, SCALE_LOG, SCALE_ORDINAL, SCALE_TEMPORAL
from .plot_series import PlotHit, PlotSeries


comptime PLOT_COMPOSITION_LAYER = 1
comptime PLOT_COMPOSITION_HORIZONTAL = 2
comptime PLOT_COMPOSITION_VERTICAL = 3


def _gauge_luma(color: Color) -> Float32:
    return .2126 * color.red + .7152 * color.green + .0722 * color.blue


def _uses_radial_frame(kind: Int) -> Bool:
    return (
        kind == PLOT_PIE or kind == PLOT_DONUT or kind == PLOT_RADAR
        or kind == PLOT_GAUGE or kind == PLOT_POLAR or kind == PLOT_POLAR_BAR
        or kind == PLOT_RADIALBAR or kind == PLOT_NIGHTINGALE
    )


def _append_polygon(
    mut scene: Scene, identity: Int, vertices: List[Point], color: Color,
    opacity: Float32, center_sample_fill: Bool,
):
    var path = ScenePath(ScenePathStorage.EXTENDED)
    for i in range(len(vertices)):
        if i == 0:
            path.move_to(vertices[i])
        else:
            path.line_to(vertices[i])
    path.close()
    scene.append_typed_path(identity,path,color,Color(0,0,0,0),0)
    var command = scene.commands[len(scene.commands)-1]
    command.set_opacity(opacity)
    command.center_sample_fill = center_sample_fill
    scene.commands[len(scene.commands)-1] = command


def _category_color(value: String) -> Color:
    """Choose a deterministic, readable color for a categorical value."""
    var hash = 0
    for index in range(value.count_codepoints()):
        hash = (hash * 31 + ord(value[codepoint=index])) % 6
    if hash == 0:
        return Color(0.25, 0.75, 1.0, 1.0)
    if hash == 1:
        return Color(1.0, 0.45, 0.30, 1.0)
    if hash == 2:
        return Color(0.40, 0.85, 0.55, 1.0)
    if hash == 3:
        return Color(0.95, 0.65, 0.20, 1.0)
    if hash == 4:
        return Color(0.75, 0.45, 1.0, 1.0)
    return Color(1.0, 0.75, 0.35, 1.0)


def _tooltip_for_row(data: PlotDataTable, fields: String, row: Int) -> String:
    """Format comma-separated field names for a point tooltip."""
    if fields.count_codepoints() == 0:
        return ""
    var result = ""
    var start = 0
    var length = fields.count_codepoints()
    for cursor in range(length + 1):
        if cursor == length or fields[codepoint=cursor] == ",":
            if cursor > start:
                var field = String(fields[codepoint=start:cursor])
                if result.count_codepoints() > 0:
                    result += " | "
                result += String(field, "=", data.string_field_at(field, row))
            start = cursor + 1
    return result


def _label_text(text: String, width: Float32) -> String:
    var capacity = max(0, Int(width / 7))
    if capacity == 0:
        return ""
    if text.count_codepoints() <= capacity:
        return text
    return String(text[codepoint=0:capacity-1], "…")


def _fit_label(text: String, available: Float32, style: SceneTextStyle) -> String:
    if measure_axis_line(text, style).advance <= available:
        return text
    if measure_axis_line("…", style).advance > available:
        return ""
    var low = 0
    var high = text.count_codepoints()
    var best = 0
    while low + 1 < high:
        var middle = (low + high) // 2
        # Snap down to a complete editor grapheme. Advance the numeric search
        # interval independently, including when a whole cluster snaps to low.
        var boundary = previous_text_boundary(text, middle + 1)
        if measure_axis_line(String(text[codepoint=0:boundary], "…"), style).advance <= available:
            best = max(best, boundary)
            low = middle
        else:
            high = middle
    return String(text[codepoint=0:best], "…")


def _append_plot_text(
    mut scene: Scene, identity: Int, text: String, bounds: Rect,
    color: Color, style: Optional[SceneTextStyle],
):
    if style:
        scene.append_text_styled(identity, text, bounds, color, style.value())
    else:
        scene.append_text(identity, text, bounds, color)


# Series and source-point indices identify a rendered mark even when row keys repeat.
comptime SelectedMarkers = Set[Tuple[Int, Int]]


def _six_tick_index(scale: PlotScale, index: Int, horizontal: Bool) -> Int:
    # Scene slots run left to right and bottom to top. A reversed range
    # changes the value at each slot, not the slot position or identity.
    var reverse = scale.pixel_min > scale.pixel_max if horizontal else scale.pixel_min < scale.pixel_max
    return 5 - index if reverse else index


def _linear_ticks_collide(scale: PlotScale) -> Bool:
    if scale.kind != SCALE_LINEAR or scale.data_min == scale.data_max:
        return False
    var previous = scale.data_min
    for i in range(1, 6):
        var current = scale.tick(i, 5)
        if previous == current:
            return True
        previous = current
    return False


def _linear_tick_text(scale: PlotScale, index: Int, value: Float32) -> String:
    """Keep the six labels at their grid fractions even between adjacent floats."""
    if _linear_ticks_collide(scale):
        var lower = Float64(scale.data_min)
        var span = Float64(scale.data_max) - lower
        return String(lower + span * Float64(index) / 5)
    return String(value)


def _panel_anchor(pixel: Float32, start: Float32, span: Float32, count: Int) -> Float32:
    """Expand the pointer's local panel coordinate to the shared scale range."""
    if count <= 1 or span <= 0:
        return pixel
    var position = (Float64(pixel) - Float64(start)) * Float64(count) / Float64(span)
    if not isfinite(position):
        return pixel
    # Interior seams start a panel. The outer edge ends the final panel.
    var panel = Int(max(Float64(0), min(position, Float64(count - 1))))
    return Float32(Float64(start) + (position - Float64(panel)) * Float64(span))


def _panel_fraction(scale: PlotScale, value: Float32, reverse: Bool) -> Float32:
    # fraction() divides by the signed pixel span. Panel coordinates have
    # their own fixed direction, so apply the requested axis order here.
    var amount = scale.fraction(value)
    return 1 - amount if reverse else amount


def _project_fitted_symbol(scale: PlotScale, value: Float32) -> Float32:
    """Project an unclamped mark after layout, rounding only the final pixel."""
    var lower = Float64(scale.data_min)
    var start = Float64(scale.pixel_min)
    var domain = Float64(scale.data_max) - lower
    var span = Float64(scale.pixel_max) - start
    if (
        scale.kind != SCALE_LINEAR or domain <= 0 or span == 0
        or not isfinite(domain) or not isfinite(span) or not isfinite(value)
    ):
        return scale.map(value, False)
    if value == scale.data_max:
        return scale.pixel_max
    return Float32(start + (Float64(value) - lower) / domain * span)


def _include_selected_markers(mut indices: List[Int], plot: Plot, series: Int, selected: SelectedMarkers):
    """Keep selected representatives visible and in source order under decimation."""
    var count = plot.series[series].count()
    if len(selected) == 0 or len(indices) == count:
        return
    var visible = Set[Int]()
    for entry in selected:
        if entry[0] == series:
            _ = visible.add(entry[1])
    if len(visible) == 0:
        return
    for index in indices:
        _ = visible.add(index)
    indices = List[Int](capacity=len(visible))
    for index in range(count):
        if index in visible and plot.point_is_renderable(plot.series[series].points[index]):
            indices.append(index)


struct Plot:
    """Declarative plot model with deterministic scene output."""

    # Monotonic model revision used by retained interaction and render caches.
    # It changes whenever geometry, scales, visibility, or styling changes.
    var revision: Int
    var bounds: Rect
    var plot_area: Rect
    var _axis_measurements: AxisMeasurements
    var _title_measurements: AxisMeasurements
    var x_scale: PlotScale
    var y_scale: PlotScale
    var _reverse_x: Bool
    var _reverse_y: Bool
    var series: List[PlotSeries]
    var title: String
    var title_style: Optional[SceneTextStyle]
    var label_style: Optional[SceneTextStyle]
    var linear_axis_rule: Optional[Color]
    var selection_diameter: Float32
    var fit_scatter_symbols: Bool
    var restyle_selected_markers: Bool
    var interaction_colors: PlotInteractionColors
    var corner_radius: Float32
    var background: Color
    var grid_color: Color
    var axis_color: Color
    var show_grid: Bool
    var show_legend: Bool
    var next_series_id: Int
    var line_point_limit: Int
    var scatter_point_limit: Int
    var annotation_ids: List[Int]
    var annotation_texts: List[String]
    var annotation_x: List[Float32]
    var annotation_y: List[Float32]
    var annotation_data_space: List[Bool]
    var next_annotation_id: Int
    var facet_field: String
    var facet_column_field: String
    var facet_values: List[String]
    var facet_column_values: List[String]
    var facet_columns: Int
    var composition: Int
    var x_labels: List[String]
    var y_labels: List[String]
    var facet_x_scales: List[PlotScale]
    var facet_y_scales: List[PlotScale]
    var independent_x_scale: Bool
    var independent_y_scale: Bool

    def __init__(out self, bounds: Rect, theme: PlotTheme = PlotTheme()):
        self.revision = 0
        self.bounds = bounds
        self.plot_area = Rect(48.0, 28.0, 0.0, 0.0)
        self.x_scale = PlotScale()
        self.y_scale = PlotScale()
        self._reverse_x = False
        self._reverse_y = False
        self.series = List[PlotSeries]()
        self.title = ""
        self.title_style = theme.title_style
        self.label_style = theme.label_style
        self._axis_measurements = AxisMeasurements(SceneTextStyle())
        self._title_measurements = AxisMeasurements(SceneTextStyle())
        self.linear_axis_rule = theme.linear_axis_rule
        self.fit_scatter_symbols = theme.fit_scatter_symbols
        self.restyle_selected_markers = theme.restyle_selected_markers
        self.selection_diameter = max(Float32(1), theme.selection_diameter)
        self.interaction_colors = theme.interaction
        self.corner_radius = theme.corner_radius
        self.background = theme.background
        self.grid_color = theme.grid
        self.axis_color = theme.axis
        self.show_grid = True
        self.show_legend = True
        self.next_series_id = 1
        self.line_point_limit = 0
        self.scatter_point_limit = 0
        self.annotation_ids = List[Int]()
        self.annotation_texts = List[String]()
        self.annotation_x = List[Float32]()
        self.annotation_y = List[Float32]()
        self.annotation_data_space = List[Bool]()
        self.next_annotation_id = 1
        self.facet_field = ""
        self.facet_column_field = ""
        self.facet_values = List[String]()
        self.facet_column_values = List[String]()
        self.facet_columns = 1
        self.composition = PLOT_COMPOSITION_LAYER
        self.x_labels = List[String]()
        self.y_labels = List[String]()
        self.facet_x_scales = List[PlotScale]()
        self.facet_y_scales = List[PlotScale]()
        self.independent_x_scale = False
        self.independent_y_scale = False
        self.update_plot_area()

    def _touch(mut self):
        self.revision += 1

    def _fits_scatter_symbols(self) -> Bool:
        return (
            self.fit_scatter_symbols and len(self.series) == 1
            and self.series[0].kind == PLOT_SCATTER and not self.series[0].has_layout_domain
            and self.x_scale.kind == SCALE_LINEAR and self.y_scale.kind == SCALE_LINEAR
            and self.facet_count() == 0 and self.facet_column_count() == 0
        )

    def _scatter_extents(self, selected: SelectedMarkers) -> Rect:
        """Symbol bounds at the provisional size, before space is reserved for axes."""
        var width = self.bounds.width
        var height = self.bounds.height
        var xs = self.x_scale
        var ys = self.y_scale
        if self._reverse_x:
            xs.set_range(width, 0)
        else:
            xs.set_range(0, width)
        if self._reverse_y:
            ys.set_range(0, height)
        else:
            ys.set_range(height, 0)
        var left: Float32 = 0
        var top: Float32 = 0
        var right = width
        var bottom = height
        if self.series[0].visible and xs.domain_is_valid() and ys.domain_is_valid():
            for index in range(self.series[0].count()):
                ref point = self.series[0].points[index]
                var x = xs.map(point.x, False)
                var y = ys.map(point.y, False)
                var diameter = self.series[0].point_size(index)
                if len(selected) and (0, index) in selected:
                    diameter = self.selection_diameter
                var radius = diameter / 2
                left = min(left, x - radius)
                right = max(right, x + radius)
                top = min(top, y - radius)
                bottom = max(bottom, y + radius)
        return Rect(left, top, right - left, bottom - top)

    def update_plot_area(mut self, initial_kind: Int = -1, selected: SelectedMarkers = SelectedMarkers()):
        # A collapsed plot has equal pixel endpoints. Keep its direction
        # until the next layout, including when a scale changes while hidden.
        if self.x_scale.pixel_min != self.x_scale.pixel_max:
            self._reverse_x = self.x_scale.pixel_min > self.x_scale.pixel_max
        if self.plot_area.height > 0 and self.y_scale.pixel_min != self.y_scale.pixel_max:
            self._reverse_y = self.y_scale.pixel_min < self.y_scale.pixel_max
        var left_margin: Float32 = 48.0
        var style = self._axis_label_style()
        self._axis_measurements = AxisMeasurements(style)
        var title_style = self.title_style.value() if self.title_style else SceneTextStyle(LABEL_FONT, 11)
        self._title_measurements = AxisMeasurements(title_style)
        if self.title:
            self._title_measurements.remember(self.title)
        var right_margin: Float32 = 32
        var top_margin: Float32 = 28
        var kind = self.series[0].kind if len(self.series) == 1 and self.series[0].has_layout_domain else initial_kind
        # Radial marks reserve the legend strip without a Cartesian tick row.
        # Use the same frame for initial aspect calculation and later relayout.
        var bottom_margin: Float32 = 36 if _uses_radial_frame(kind) else 52
        if len(self.series) == 1 and len(self.series[0].category_labels):
            var horizontal = not self.series[0].categories_on_y
            self._axis_measurements.remember_all(self.series[0].category_labels)
            var extent = self._fit_categories(self.series[0].category_labels, horizontal, style)
            if horizontal:
                bottom_margin = max(bottom_margin, extent)
            else:
                left_margin = max(left_margin, extent)
        else:
            if len(self.x_labels) and (self.x_scale.kind == SCALE_ORDINAL or self.x_scale.kind == SCALE_BAND):
                self._axis_measurements.remember_all(self.x_labels)
                bottom_margin = max(bottom_margin, self._fit_categories(self.x_labels, True, style))
            if len(self.y_labels) and (self.y_scale.kind == SCALE_ORDINAL or self.y_scale.kind == SCALE_BAND):
                self._axis_measurements.remember_all(self.y_labels)
                left_margin = max(left_margin, self._fit_categories(self.y_labels, False, style))
        if initial_kind == -1 and self._uses_linear_axis_style():
            # Fit autosizing measures the y axis at the requested height before
            # title and horizontal-axis space reduce the final tick count.
            remember_linear_labels(self._axis_measurements, self.x_scale, self.bounds.width)
            remember_linear_labels(self._axis_measurements, self.y_scale, self.bounds.height)
            var x_axis = linear_layout(self.x_scale, self.bounds.width, style, True, self._axis_measurements)
            var y_axis = linear_layout(self.y_scale, self.bounds.height, style, False, self._axis_measurements)
            left_margin = 5 + ceil(max(y_axis.left, x_axis.left))
            right_margin = 5 + ceil(x_axis.right)
            top_margin = 5 + ceil(y_axis.top)
            bottom_margin = 5 + ceil(max(y_axis.bottom, x_axis.bottom))
            var title_margin: Float32 = 0
            if self.title:
                var line = self._title_measurements.line(self.title, title_style)
                title_margin = ceil(max(line.cap_height, line.above) + max(line.descent, line.below)) + 4
            if self._fits_scatter_symbols():
                var extent = self._scatter_extents(selected)
                left_margin = max(left_margin, 5 + ceil(-extent.x))
                top_margin = max(top_margin, 5 + ceil(-extent.y))
                right_margin = max(right_margin, 5 + ceil(extent.x + extent.width - self.bounds.width))
                bottom_margin = max(bottom_margin, 5 + ceil(extent.y + extent.height - self.bounds.height))
            top_margin += title_margin
            if self.show_legend:
                bottom_margin += 24
        elif self._uses_cartesian_axes():
            var categorical = len(self.series) == 1 and len(self.series[0].category_labels) > 0
            var categories_on_y = categorical and self.series[0].categories_on_y
            if (not categorical or categories_on_y) and not len(self.x_labels):
                var narrow_temporal_x = self.bounds.width < 430.0 and self.x_scale.kind == SCALE_TEMPORAL
                if narrow_temporal_x:
                    remember_linear_labels(self._axis_measurements, self.x_scale, self.bounds.width)
                    var axis = linear_layout(self.x_scale, self.bounds.width, style, True, self._axis_measurements)
                    bottom_margin = max(bottom_margin, ceil(axis.bottom) + 5)
                elif self._measure_six_ticks(self.x_scale, True):
                    for i in range(6):
                        self._axis_measurements.remember(self._x_tick_label(i))
                    var axis = self._six_tick_layout(self.x_scale, self.bounds.width, True, style)
                    bottom_margin = max(bottom_margin, ceil(axis.bottom) + 5)
            if self._measure_six_ticks(self.y_scale, False):
                if not categories_on_y and not len(self.y_labels):
                    for i in range(6):
                        self._axis_measurements.remember(self._y_tick_label(i))
                    var axis = self._six_tick_layout(self.y_scale, self.bounds.height, False, style)
                    left_margin = max(left_margin, ceil(axis.left) + 5)
            # Compact facet captions share the margin with measured axis labels.
            if self.label_style and self.bounds.width < 430.0 and self.facet_count() > 0:
                for facet_label in self.facet_values:
                    self._axis_measurements.remember(facet_label)
                    var facet_line = self._axis_measurements.line(facet_label, style)
                    left_margin = max(left_margin, facet_line.advance + 14.0)
        var width = self.bounds.width - left_margin - right_margin
        var height = self.bounds.height - top_margin - bottom_margin
        if width < 0.0:
            width = 0.0
        if height < 0.0:
            height = 0.0
        var left = self.bounds.x + left_margin
        var top = self.bounds.y + top_margin
        if kind == PLOT_CHORD:
            var side = min(width,height)
            left += (width-side)/2
            top += (height-side)/2
            width = side
            height = side
        elif kind == PLOT_CALENDAR_HEATMAP:
            var reserve = min(Float32(16),height)
            top += reserve
            height -= reserve
        self.plot_area = Rect(
            left,
            top,
            width,
            height,
        )
        self.x_scale.set_range(
            left + width if self._reverse_x else left,
            left if self._reverse_x else left + width,
        )
        self.y_scale.set_range(
            top if self._reverse_y else top + height,
            top + height if self._reverse_y else top,
        )
        # Facets retain data domains across layout, but fraction() also
        # needs a current pixel span after a collapsed plot grows.
        for index in range(len(self.facet_x_scales)):
            self.facet_x_scales[index].set_range(self.x_scale.pixel_min, self.x_scale.pixel_max)
            self.facet_y_scales[index].set_range(self.y_scale.pixel_min, self.y_scale.pixel_max)

    def set_bounds(mut self, bounds: Rect):
        self.bounds = bounds
        self.update_plot_area()
        self._touch()

    def set_title(mut self, title: String):
        var needs_layout = self.title != title and self._uses_linear_axis_style()
        self.title = title
        if needs_layout:
            self.update_plot_area()
        self._touch()

    def set_x_domain(mut self, minimum: Float32, maximum: Float32):
        self.x_scale.set_domain(minimum, maximum)
        if self.label_style or self._uses_linear_axis_style():
            self.update_plot_area()
        self._touch()

    def set_y_domain(mut self, minimum: Float32, maximum: Float32):
        var precise_y = _linear_ticks_collide(self.y_scale)
        self.y_scale.set_domain(minimum, maximum)
        if precise_y or _linear_ticks_collide(self.y_scale) or self.label_style or self._uses_linear_axis_style():
            self.update_plot_area()
        self._touch()

    def set_x_scale(mut self, kind: Int, power: Float32 = 2.0, reverse: Bool = False):
        self._reverse_x = reverse
        self.x_scale.set_kind(kind)
        self.x_scale.set_power(power)
        if reverse:
            self.x_scale.set_range(
                self.plot_area.x + self.plot_area.width,
                self.plot_area.x,
            )
        else:
            self.x_scale.set_range(
                self.plot_area.x,
                self.plot_area.x + self.plot_area.width,
            )
        if self.linear_axis_rule or len(self.x_labels) or len(self.y_labels):
            self.update_plot_area()
        if self.independent_x_scale:
            self._rebuild_facet_scales()
        self._touch()

    def set_y_scale(mut self, kind: Int, power: Float32 = 2.0, reverse: Bool = False):
        var precise_y = _linear_ticks_collide(self.y_scale)
        self._reverse_y = reverse
        self.y_scale.set_kind(kind)
        self.y_scale.set_power(power)
        if reverse:
            self.y_scale.set_range(
                self.plot_area.y,
                self.plot_area.y + self.plot_area.height,
            )
        else:
            self.y_scale.set_range(
                self.plot_area.y + self.plot_area.height,
                self.plot_area.y,
            )
        if precise_y or _linear_ticks_collide(self.y_scale) or self.linear_axis_rule or len(self.x_labels) or len(self.y_labels):
            self.update_plot_area()
        if self.independent_y_scale:
            self._rebuild_facet_scales()
        self._touch()

    def set_line_point_limit(mut self, limit: Int):
        """Enable pixel-aware line reduction at a bounded point count."""
        self.line_point_limit = limit if limit > 2 else 0
        self._touch()

    def set_scatter_point_limit(mut self, limit: Int):
        """Bound scatter geometry while retaining all source rows for hits."""
        self.scatter_point_limit = limit if limit > 0 else 0
        self._touch()

    def _panel_columns(self) -> Int:
        if self.facet_count() > 0:
            return max(1, self.facet_column_count())
        if self.composition == PLOT_COMPOSITION_HORIZONTAL:
            return max(1, self.series_count())
        return 1

    def _panel_rows(self) -> Int:
        if self.facet_count() > 0:
            return self.facet_count()
        if self.composition == PLOT_COMPOSITION_VERTICAL:
            return max(1, self.series_count())
        return 1

    def pan(mut self, delta: Point):
        var precise_y = _linear_ticks_collide(self.y_scale)
        self.x_scale.pan_pixels(delta.x * Float32(self._panel_columns()))
        self.y_scale.pan_pixels(delta.y * Float32(self._panel_rows()))
        if precise_y or _linear_ticks_collide(self.y_scale):
            self.update_plot_area()
        self._touch()

    def zoom(mut self, factor: Float32, anchor: Point):
        var precise_y = _linear_ticks_collide(self.y_scale)
        var area = self.plot_area
        self.x_scale.zoom_at(factor, _panel_anchor(anchor.x, area.x, area.width, self._panel_columns()))
        self.y_scale.zoom_at(factor, _panel_anchor(anchor.y, area.y, area.height, self._panel_rows()))
        if precise_y or _linear_ticks_collide(self.y_scale):
            self.update_plot_area()
        self._touch()

    def reset_view(mut self):
        self.fit_to_data()

    def add_series(
        mut self,
        label: String,
        color: Color,
        kind: Int = PLOT_LINE,
    ) -> Int:
        var id = self.next_series_id
        self.next_series_id += 1
        self.series.append(PlotSeries(id, label, color, kind))
        self._touch()
        return id

    def series_index(self, id: Int) -> Int:
        for index in range(len(self.series)):
            if self.series[index].id == id:
                return index
        return -1

    def series_count(self) -> Int:
        return len(self.series)

    def add_point(mut self, series_id: Int, x: Float32, y: Float32) -> Bool:
        var index = self.series_index(series_id)
        if index == -1:
            return False
        return self.add_point_with_key(
            series_id,
            x,
            y,
            self.series[index].count(),
        )

    def add_point_with_key(
        mut self,
        series_id: Int,
        x: Float32,
        y: Float32,
        row_key: Int,
        facet_value: String = "",
        facet_column_value: String = "",
    ) -> Bool:
        var index = self.series_index(series_id)
        if index == -1:
            return False
        var point = PlotPoint(x, y, row_key)
        point.set_facet(facet_value)
        point.set_facet_column(facet_column_value)
        point.panel_index = index
        self.series[index].append(point)
        if facet_value.count_codepoints() > 0 and self._facet_index(facet_value) == -1:
            self.facet_values.append(facet_value)
        if facet_column_value.count_codepoints() > 0 and self._facet_column_index(facet_column_value) == -1:
            self.facet_column_values.append(facet_column_value)
        self._touch()
        return True

    def add_table_series(
        mut self,
        data: PlotDataTable,
        label: String,
        color: Color,
        kind: Int = PLOT_LINE,
    ) -> Int:
        """Add valid x/y rows from a stable-key data source as a plot series."""
        return self.add_table_series_fields(data, label, color, kind, "x", "y")

    def _remember_x_label(mut self, value: String):
        if value.count_codepoints() == 0:
            return
        for index in range(len(self.x_labels)):
            if self.x_labels[index] == value:
                return
        self.x_labels.append(value)

    def _remember_y_label(mut self, value: String):
        if value.count_codepoints() == 0:
            return
        for index in range(len(self.y_labels)):
            if self.y_labels[index] == value:
                return
        self.y_labels.append(value)

    def add_table_series_fields(
        mut self,
        data: PlotDataTable,
        label: String,
        color: Color,
        kind: Int,
        x_field: String,
        y_field: String,
        size_field: String = "",
        opacity_field: String = "",
        text_field: String = "",
        color_field: String = "",
        tooltip_fields: String = "",
        x2_field: String = "",
        y2_field: String = "",
        stat_low_field: String = "",
        stat_high_field: String = "",
        median_field: String = "",
    ) -> Int:
        """Add valid rows using named fields and preserve row keys."""
        var id = self.add_series(label, color, kind)
        for index in range(data.row_count()):
            var valid_row = data.row_is_valid_fields(x_field, y_field, index)
            if x2_field.count_codepoints() > 0:
                valid_row = valid_row and data.field_is_valid(x2_field, index)
            if y2_field.count_codepoints() > 0:
                valid_row = valid_row and data.field_is_valid(y2_field, index)
            if stat_low_field.count_codepoints() > 0:
                valid_row = valid_row and data.field_is_valid(stat_low_field, index)
            if stat_high_field.count_codepoints() > 0:
                valid_row = valid_row and data.field_is_valid(stat_high_field, index)
            if median_field.count_codepoints() > 0:
                valid_row = valid_row and data.field_is_valid(median_field, index)
            if valid_row:
                var blank_facet = False
                var facet_value = ""
                if self.facet_field.count_codepoints() > 0 and data.field_is_valid(self.facet_field, index):
                    facet_value = data.string_field_at(self.facet_field, index)
                    blank_facet = facet_value.byte_length() == 0
                    if blank_facet and self._facet_index(facet_value, True) == -1:
                        self.facet_values.append(facet_value)
                var blank_facet_column = False
                var facet_column_value = ""
                if self.facet_column_field.count_codepoints() > 0 and data.field_is_valid(self.facet_column_field, index):
                    facet_column_value = data.string_field_at(self.facet_column_field, index)
                    blank_facet_column = facet_column_value.byte_length() == 0
                    if blank_facet_column and self._facet_column_index(facet_column_value, True) == -1:
                        self.facet_column_values.append(facet_column_value)
                var x_value = data.float_field_at(x_field, index)
                var y_value = data.float_field_at(y_field, index)
                if data.field_kind(x_field) == COLUMN_STRING or data.field_kind(x_field) == COLUMN_CATEGORY:
                    x_value = Float32(data.category_position(x_field, index))
                    self._remember_x_label(data.string_field_at(x_field, index))
                if data.field_kind(y_field) == COLUMN_STRING or data.field_kind(y_field) == COLUMN_CATEGORY:
                    y_value = Float32(data.category_position(y_field, index))
                    self._remember_y_label(data.string_field_at(y_field, index))
                _ = self.add_point_with_key(
                    id,
                    x_value,
                    y_value,
                    data.key_at(index),
                    facet_value,
                    facet_column_value,
                )
                var point_index = self.series[self.series_index(id)].count() - 1
                var point = self.series[self.series_index(id)].points[point_index]
                point.blank_facet = blank_facet
                point.blank_facet_column = blank_facet_column
                if x2_field.count_codepoints() > 0 or y2_field.count_codepoints() > 0:
                    var extent_x = data.float_field_at(x2_field, index) if x2_field.count_codepoints() > 0 else data.float_field_at(x_field, index)
                    var extent_y = data.float_field_at(y2_field, index) if y2_field.count_codepoints() > 0 else data.float_field_at(y_field, index)
                    if x2_field.count_codepoints() > 0 and (data.field_kind(x2_field) == COLUMN_STRING or data.field_kind(x2_field) == COLUMN_CATEGORY):
                        extent_x = Float32(data.category_position(x2_field, index))
                    if y2_field.count_codepoints() > 0 and (data.field_kind(y2_field) == COLUMN_STRING or data.field_kind(y2_field) == COLUMN_CATEGORY):
                        extent_y = Float32(data.category_position(y2_field, index))
                    point.set_extent(extent_x, extent_y, x2_field.count_codepoints() > 0, y2_field.count_codepoints() > 0)
                if (
                    stat_low_field.count_codepoints() > 0
                    or stat_high_field.count_codepoints() > 0
                    or median_field.count_codepoints() > 0
                ):
                    var statistic_low = data.float_field_at(
                        stat_low_field,
                        index,
                    ) if stat_low_field.count_codepoints() > 0 else y_value
                    var statistic_high = data.float_field_at(
                        stat_high_field,
                        index,
                    ) if stat_high_field.count_codepoints() > 0 else y_value
                    var statistic_median = data.float_field_at(
                        median_field,
                        index,
                    ) if median_field.count_codepoints() > 0 else y_value
                    point.set_statistics(
                        statistic_low,
                        statistic_high,
                        statistic_median,
                    )
                var point_size: Float32 = 6.0
                if size_field.count_codepoints() > 0 and data.field_is_valid(size_field, index):
                    point_size = data.float_field_at(size_field, index)
                var point_opacity: Float32 = 1.0
                if opacity_field.count_codepoints() > 0 and data.field_is_valid(opacity_field, index):
                    point_opacity = data.float_field_at(opacity_field, index)
                var point_text = ""
                if text_field.count_codepoints() > 0 and data.field_is_valid(text_field, index):
                    point_text = data.string_field_at(text_field, index)
                var tooltip = _tooltip_for_row(data, tooltip_fields, index)
                point.set_visuals(point_size, point_opacity, point_text, tooltip)
                if color_field.count_codepoints() > 0 and data.field_is_valid(color_field, index):
                    if data.field_kind(color_field) == COLUMN_STRING or data.field_kind(color_field) == COLUMN_CATEGORY:
                        point.set_color(_category_color(data.string_field_at(color_field, index)))
                    else:
                        var value = data.float_field_at(color_field, index)
                        var red = value if value > 0.0 else 0.0
                        if red > 1.0:
                            red = 1.0
                        point.set_color(Color(red, 0.35, 1.0 - red, 1.0))
                self.series[self.series_index(id)].points[point_index] = point
        return id

    def point_count(self, series_id: Int) -> Int:
        var index = self.series_index(series_id)
        if index == -1:
            return 0
        return self.series[index].count()

    def set_series_visible(mut self, series_id: Int, visible: Bool) -> Bool:
        var index = self.series_index(series_id)
        if index == -1:
            return False
        self.series[index].visible = visible
        self._touch()
        return True

    def set_series_line_width(mut self, series_id: Int, width: Float32) -> Bool:
        var index = self.series_index(series_id)
        if index == -1:
            return False
        self.series[index].line_width = width if width > 0.0 else 1.0
        self._touch()
        return True

    def set_series_marker_size(mut self, series_id: Int, size: Float32) -> Bool:
        var index = self.series_index(series_id)
        if index == -1:
            return False
        self.series[index].marker_size = size if size > 0.0 else 1.0
        self._touch()
        return True

    def set_series_opacity(mut self, series_id: Int, opacity: Float32) -> Bool:
        var index = self.series_index(series_id)
        if index == -1:
            return False
        var value = opacity
        if value < 0.0:
            value = 0.0
        if value > 1.0:
            value = 1.0
        self.series[index].opacity = value
        self._touch()
        return True

    def set_point_visuals(
        mut self,
        series_id: Int,
        point_index: Int,
        size: Float32,
        opacity: Float32 = 1.0,
        text: String = "",
        tooltip: String = "",
    ) -> Bool:
        """Set per-row size, opacity, text, and tooltip presentation."""
        var index = self.series_index(series_id)
        if index == -1 or point_index < 0 or point_index >= self.series[index].count():
            return False
        var point = self.series[index].points[point_index]
        point.set_visuals(size, opacity, text, tooltip)
        self.series[index].points[point_index] = point
        self._touch()
        return True

    def set_point_color(
        mut self, series_id: Int, point_index: Int, color: Color
    ) -> Bool:
        """Set a per-row color override used by supported glyph marks."""
        var index = self.series_index(series_id)
        if index == -1 or point_index < 0 or point_index >= self.series[index].count():
            return False
        var point = self.series[index].points[point_index]
        point.set_color(color)
        self.series[index].points[point_index] = point
        self._touch()
        return True

    def add_annotation(
        mut self,
        text: String,
        x: Float32,
        y: Float32,
        data_space: Bool = True,
    ) -> Int:
        var id = self.next_annotation_id
        self.next_annotation_id += 1
        self.annotation_ids.append(id)
        self.annotation_texts.append(text)
        self.annotation_x.append(x)
        self.annotation_y.append(y)
        self.annotation_data_space.append(data_space)
        self._touch()
        return id

    def set_facet(mut self, row_field: String, column_field: String = ""):
        self.facet_field = row_field
        self.facet_column_field = column_field
        self.facet_values = List[String]()
        self.facet_column_values = List[String]()
        for series_index in range(len(self.series)):
            for point_index in range(self.series[series_index].count()):
                var point = self.series[series_index].points[point_index]
                if (point.blank_facet or point.facet_value.byte_length() > 0) and self._facet_index(point.facet_value, point.blank_facet) == -1:
                    self.facet_values.append(point.facet_value)
                if (point.blank_facet_column or point.facet_column_value.byte_length() > 0) and self._facet_column_index(point.facet_column_value, point.blank_facet_column) == -1:
                    self.facet_column_values.append(point.facet_column_value)
        self._rebuild_facet_scales()
        self._touch()

    def set_composition(mut self, composition: Int):
        if composition < PLOT_COMPOSITION_LAYER or composition > PLOT_COMPOSITION_VERTICAL:
            self.composition = PLOT_COMPOSITION_LAYER
        else:
            self.composition = composition
        self._touch()

    def facet_count(self) -> Int:
        return len(self.facet_values)

    def facet_column_count(self) -> Int:
        return len(self.facet_column_values)

    def set_facet_scale_resolution(
        mut self,
        independent_x: Bool = False,
        independent_y: Bool = False,
    ):
        """Choose shared or per-panel domains for faceted plots."""
        self.independent_x_scale = independent_x
        self.independent_y_scale = independent_y
        self._rebuild_facet_scales()
        self._touch()

    def facet_scales_are_independent(self) -> Bool:
        return self.independent_x_scale or self.independent_y_scale

    def _rebuild_facet_scales(mut self):
        if not self.facet_scales_are_independent() or self.facet_count() == 0:
            self.facet_x_scales = List[PlotScale]()
            self.facet_y_scales = List[PlotScale]()
            return
        var row_count = self.facet_count()
        var column_count = self.facet_column_count()
        if column_count < 1:
            column_count = 1
        self.facet_x_scales = List[PlotScale](capacity=row_count * column_count)
        self.facet_y_scales = List[PlotScale](capacity=row_count * column_count)
        for row_index in range(row_count):
            for column_index in range(column_count):
                var panel_x = self.x_scale
                var panel_y = self.y_scale
                var found_x = False
                var found_y = False
                var minimum_x: Float32 = 0.0
                var maximum_x: Float32 = 0.0
                var minimum_y: Float32 = 0.0
                var maximum_y: Float32 = 0.0
                for series_index in range(len(self.series)):
                    if not self.series[series_index].visible:
                        continue
                    for point_index in range(self.series[series_index].count()):
                        var point = self.series[series_index].points[point_index]
                        var point_row = self._facet_index(point.facet_value, point.blank_facet)
                        var point_column = self._facet_column_index(point.facet_column_value, point.blank_facet_column)
                        if point_row < 0:
                            point_row = 0
                        if point_column < 0:
                            point_column = 0
                        if point_row != row_index or point_column != column_index:
                            continue
                        if self.independent_x_scale and not (
                            self.x_scale.kind == SCALE_LOG and point.x <= 0.0
                        ):
                            if not found_x:
                                minimum_x = point.x
                                maximum_x = point.x
                                found_x = True
                            else:
                                if point.x < minimum_x:
                                    minimum_x = point.x
                                if point.x > maximum_x:
                                    maximum_x = point.x
                        if self.independent_y_scale and not (
                            self.y_scale.kind == SCALE_LOG and point.y <= 0.0
                        ):
                            if not found_y:
                                minimum_y = point.y
                                maximum_y = point.y
                                found_y = True
                            else:
                                if point.y < minimum_y:
                                    minimum_y = point.y
                                if point.y > maximum_y:
                                    maximum_y = point.y
                if found_x:
                    panel_x.set_domain(minimum_x, maximum_x)
                if found_y:
                    panel_y.set_domain(minimum_y, maximum_y)
                self.facet_x_scales.append(panel_x)
                self.facet_y_scales.append(panel_y)

    def _facet_index(self, value: String, blank: Bool = False) -> Int:
        if self.facet_field.count_codepoints() == 0:
            return 0
        if not blank and value.byte_length() == 0:
            return -1
        for index in range(len(self.facet_values)):
            if self.facet_values[index] == value:
                return index
        return -1

    def _facet_column_index(self, value: String, blank: Bool = False) -> Int:
        if self.facet_column_field.count_codepoints() == 0:
            return 0
        if not blank and value.byte_length() == 0:
            return -1
        for index in range(len(self.facet_column_values)):
            if self.facet_column_values[index] == value:
                return index
        return -1

    def set_point(
        mut self,
        series_id: Int,
        point_index: Int,
        x: Float32,
        y: Float32,
    ) -> Bool:
        var index = self.series_index(series_id)
        if index == -1 or point_index < 0 or point_index >= self.series[index].count():
            return False
        # Specialized primitives derive jointly from source rows; rebuild via PlotView.replace_data.
        if self.series[index].has_layout_domain:
            return False
        var previous = self.series[index].points[point_index]
        var next = PlotPoint(x, y, previous.row_key)
        next.set_facet(previous.facet_value)
        next.blank_facet = previous.blank_facet
        next.set_facet_column(previous.facet_column_value)
        next.blank_facet_column = previous.blank_facet_column
        next.panel_index = previous.panel_index
        next.set_extent(previous.x2, previous.y2, previous.has_x2, previous.has_y2)
        next.set_visuals(previous.size, previous.opacity, previous.text, previous.tooltip)
        if previous.has_color:
            next.set_color(previous.color)
        if previous.has_statistics:
            next.set_statistics(
                previous.stat_low,
                previous.stat_high,
                previous.stat_median,
            )
        self.series[index].points[point_index] = next
        self._touch()
        return True

    def clear_series(mut self, series_id: Int) -> Bool:
        var index = self.series_index(series_id)
        if index == -1:
            return False
        self.series[index].points = List[PlotPoint]()
        if self.facet_count() or self.facet_column_count():
            # Keep the original order of surviving panels, including ones
            # belonging to a temporarily hidden series.
            var rows = Set[String]()
            var columns = Set[String]()
            for series_index in range(len(self.series)):
                for point in self.series[series_index].points:
                    if point.blank_facet or point.facet_value.byte_length() > 0:
                        _ = rows.add(point.facet_value)
                    if point.blank_facet_column or point.facet_column_value.byte_length() > 0:
                        _ = columns.add(point.facet_column_value)
            var kept_rows = List[String]()
            var kept_columns = List[String]()
            for row in self.facet_values:
                if row in rows:
                    kept_rows.append(row)
            for column in self.facet_column_values:
                if column in columns:
                    kept_columns.append(column)
            self.facet_values = kept_rows^
            self.facet_column_values = kept_columns^
            self._rebuild_facet_scales()
        self._touch()
        return True

    def fit_to_data(mut self):
        """Fit linear domains to visible series, with safe empty/flat ranges."""
        var precise_y = _linear_ticks_collide(self.y_scale)
        var found = False
        var minimum_x: Float32 = 0.0
        var maximum_x: Float32 = 0.0
        var minimum_y: Float32 = 0.0
        var maximum_y: Float32 = 0.0
        for series_index in range(len(self.series)):
            if not self.series[series_index].visible:
                continue
            if self.series[series_index].has_layout_domain:
                if not found:
                    minimum_x = self.series[series_index].layout_x_min
                    maximum_x = self.series[series_index].layout_x_max
                    minimum_y = self.series[series_index].layout_y_min
                    maximum_y = self.series[series_index].layout_y_max
                    found = True
                else:
                    minimum_x = min(minimum_x, self.series[series_index].layout_x_min)
                    maximum_x = max(maximum_x, self.series[series_index].layout_x_max)
                    minimum_y = min(minimum_y, self.series[series_index].layout_y_min)
                    maximum_y = max(maximum_y, self.series[series_index].layout_y_max)
                continue
            for point_index in range(len(self.series[series_index].points)):
                var point = self.series[series_index].points[point_index]
                if (self.x_scale.kind == SCALE_LOG and point.x <= 0.0) or (self.y_scale.kind == SCALE_LOG and point.y <= 0.0):
                    continue
                if not found:
                    minimum_x = point.x
                    maximum_x = point.x
                    minimum_y = point.y
                    maximum_y = point.y
                    found = True
                else:
                    if point.x < minimum_x:
                        minimum_x = point.x
                    if point.x > maximum_x:
                        maximum_x = point.x
                    if point.y < minimum_y:
                        minimum_y = point.y
                    if point.y > maximum_y:
                        maximum_y = point.y
        if found:
            if self.facet_count() > 0 and self.y_scale.kind == SCALE_LINEAR:
                var span_y = maximum_y - minimum_y
                if span_y <= 0:
                    span_y = max(abs(maximum_y), abs(minimum_y), Float32(1))
                var pad_y = span_y * 0.08
                maximum_y += pad_y
                minimum_y -= pad_y
            self.x_scale.set_domain(minimum_x, maximum_x)
            self.y_scale.set_domain(minimum_y, maximum_y)
        else:
            self.x_scale.set_domain(0.0, 1.0)
            self.y_scale.set_domain(0.0, 1.0)
        if precise_y or _linear_ticks_collide(self.y_scale) or self.label_style or self._uses_linear_axis_style() or len(self.x_labels) or len(self.y_labels) or (len(self.series) == 1 and len(self.series[0].category_labels)):
            self.update_plot_area()
        self._rebuild_facet_scales()
        self._touch()

    def _screen_point(self, point: PlotPoint, *, for_sampling: Bool = False) -> Point:
        var x_scale = self.x_scale
        var y_scale = self.y_scale
        var facet_row_index = self._facet_index(point.facet_value, point.blank_facet)
        var facet_column_index = self._facet_column_index(point.facet_column_value, point.blank_facet_column)
        if facet_row_index < 0:
            facet_row_index = 0
        if facet_column_index < 0:
            facet_column_index = 0
        var facet_column_count = self.facet_column_count()
        if facet_column_count < 1:
            facet_column_count = 1
        var facet_scale_index = facet_row_index * facet_column_count + facet_column_index
        if self.independent_x_scale and facet_scale_index < len(self.facet_x_scales):
            x_scale = self.facet_x_scales[facet_scale_index]
        if self.independent_y_scale and facet_scale_index < len(self.facet_y_scales):
            y_scale = self.facet_y_scales[facet_scale_index]
        var fitted = self._fits_scatter_symbols()
        if fitted and not for_sampling:
            # Keep _scatter_extents on the original mapper. Its overflow is
            # rounded up to whole pixels, so even a tiny change can move the axes.
            return Point(
                _project_fitted_symbol(x_scale, point.x),
                _project_fitted_symbol(y_scale, point.y),
            )
        var x = x_scale.map(point.x, not fitted)
        var y = y_scale.map(point.y, not fitted)
        if self.composition == PLOT_COMPOSITION_HORIZONTAL and self.series_count() > 1:
            var panel_width = self.plot_area.width / Float32(self.series_count())
            x = self.plot_area.x + panel_width * Float32(point.panel_index) + _panel_fraction(x_scale, point.x, self._reverse_x) * panel_width
        elif self.composition == PLOT_COMPOSITION_VERTICAL and self.series_count() > 1:
            var panel_height = self.plot_area.height / Float32(self.series_count())
            y = self.plot_area.y + panel_height * Float32(point.panel_index + 1) - _panel_fraction(y_scale, point.y, self._reverse_y) * panel_height
        if self.facet_count() > 0:
            var row_count = self.facet_count()
            var column_count = self.facet_column_count()
            if column_count < 1:
                column_count = 1
            var facet_index = self._facet_index(point.facet_value, point.blank_facet)
            if facet_index < 0:
                facet_index = 0
            var facet_column_index = self._facet_column_index(point.facet_column_value, point.blank_facet_column)
            if facet_column_index < 0:
                facet_column_index = 0
            var panel_width = self.plot_area.width / Float32(column_count)
            var panel_height = self.plot_area.height / Float32(row_count)
            x = self.plot_area.x + panel_width * Float32(facet_column_index) + _panel_fraction(x_scale, point.x, self._reverse_x) * panel_width
            y = self.plot_area.y + panel_height * Float32(facet_index + 1) - _panel_fraction(y_scale, point.y, self._reverse_y) * panel_height
        return Point(x, y)

    def _zero_baseline(self, point: PlotPoint) -> Float32:
        """Project zero into the same panel and scale as the mark."""
        if self.facet_count() == 0 and self.composition != PLOT_COMPOSITION_VERTICAL:
            return self.y_scale.map(0.0)
        var zero = point
        zero.y = 0
        return self._screen_point(zero).y

    def screen_point(self, point: PlotPoint) -> Point:
        """Expose the current data-to-pixel mapping for overlays and tools."""
        return self._screen_point(point)

    def point_is_renderable(self, point: PlotPoint) -> Bool:
        """Return whether a point has visible geometry on the active scales."""
        if point.empty_share:
            return False
        if self.x_scale.kind == SCALE_LOG and point.x <= 0.0:
            return False
        if self.y_scale.kind == SCALE_LOG and point.y <= 0.0:
            return False
        return True

    def _line_rows_connect(self, series_index: Int, start: Int, end: Int, reduced: Bool) -> Bool:
        ref points = self.series[series_index].points
        ref first = points[start]
        ref last = points[end]
        if not first.same_facet(last):
            return False
        if self.x_scale.kind != SCALE_LOG and self.y_scale.kind != SCALE_LOG:
            return True
        if not self.point_is_renderable(first) or not self.point_is_renderable(last):
            return False
        # Reduction can omit an invalid row. Preserve the break in its own
        # panel without disconnecting an interleaved series in another panel.
        if reduced:
            for index in range(start + 1, end):
                ref row = points[index]
                if not self.point_is_renderable(row) and row.same_facet(first):
                    return False
        return True

    def _gauge_uses_accent(self, ink: Color) -> Bool:
        """Choose the higher contrast needle and pivot color on a single dial."""
        if len(self.series) != 1 or self.series[0].kind != PLOT_GAUGE or not self.series[0].has_layout_domain:
            return False
        var surface = _gauge_luma(self.background)
        return abs(_gauge_luma(self.series[0].color) - surface) > abs(_gauge_luma(ink) - surface)

    def source_style_allows_hit(self, series_index: Int, index: Int) -> Bool:
        # Check the ink at a source anchor before comparing hit distances.
        ref series = self.series[series_index]
        ref point = series.points[index]
        var kind = series.kind
        if point.glyph.value != PlotGlyphKind.ROW.value or not (
            kind == PLOT_LINE or kind == PLOT_STEP or kind == PLOT_ECDF
            or kind == PLOT_DENSITY or kind == PLOT_REGRESSION
        ):
            return self.point_style_allows_hit(series_index, point)

        # Reduction only changes drawing. Pick against the original source segments.
        var alpha = point.color.alpha if point.has_color else series.color.alpha
        var own_style = alpha * (series.opacity * point.opacity) > 0
        if own_style:
            for before in range(index - 1, -1, -1):
                ref previous = series.points[before]
                if previous.same_facet(point):
                    if self.point_is_renderable(previous):
                        return True
                    break
        for after in range(index + 1, series.count()):
            ref following = series.points[after]
            if following.same_facet(point):
                if not self.point_is_renderable(following):
                    break
                # The outgoing segment takes its style from its destination.
                var next_alpha = following.color.alpha if following.has_color else series.color.alpha
                return next_alpha * (series.opacity * following.opacity) > 0
        # Preserve isolated source anchors as well as incoming segment ends.
        return own_style

    def point_style_allows_hit(self, series_index: Int, point: PlotPoint, *, selected_marker: Bool = False) -> Bool:
        """Skip invisible layout glyphs and row marks that use the point or series color."""
        if point.glyph.value != PlotGlyphKind.ROW.value:
            # Individual bands, samples and decorations can override the layer color.
            var ink = point.color if point.has_color else self.series[series_index].color
            if point.interactive and self._gauge_uses_accent(ink):
                ink = self.series[0].color
            return ink.alpha * (self.series[series_index].opacity * point.opacity) > 0
        var kind = self.series[series_index].kind
        if kind == PLOT_RECT or kind == PLOT_HEATMAP or kind == PLOT_HEXBIN:
            # Explicit extents can collapse under domain clamping or pan/zoom.
            # Match the rectangle emitted by build_scene before accepting its anchor.
            var end = point
            if point.has_x2:
                end.x = point.x2
            if point.has_y2:
                end.y = point.y2
            var start_screen = self._screen_point(point)
            var end_screen = self._screen_point(end)
            if (point.has_x2 and start_screen.x == end_screen.x
                or point.has_y2 and start_screen.y == end_screen.y):
                return False
        if kind == PLOT_AREA or kind == PLOT_BAND:
            # The shared path uses series ink and the first vertex's opacity.
            if self.series[series_index].count() == 0:
                return False
            var opacity = self.series[series_index].opacity * self.series[series_index].points[0].opacity
            return self.series[series_index].color.alpha * opacity > 0
        if not (
            kind == PLOT_GROUPED_BAR or kind == PLOT_STACKED_BAR or kind == PLOT_CANDLESTICK
            or kind == PLOT_RECT or kind == PLOT_HEATMAP or kind == PLOT_HEXBIN
            or kind == PLOT_RULE or kind == PLOT_TEXT
            or kind == PLOT_BAR or kind == PLOT_COLUMN or kind == PLOT_HISTOGRAM
            or kind == PLOT_ERROR_BAR or kind == PLOT_INTERVAL
            or kind == PLOT_LOLLIPOP or kind == PLOT_TICK
            or kind == PLOT_SCATTER or kind == PLOT_DOT or kind == PLOT_BUBBLE
        ):
            return True
        var alpha = point.color.alpha if point.has_color else self.series[series_index].color.alpha
        if selected_marker:
            alpha = self.interaction_colors.selection.alpha
        return alpha * (self.series[series_index].opacity * point.opacity) > 0

    def _line_indices_for_limit(self, series_id: Int, limit: Int) -> List[Int]:
        """Return bounded line indices while preserving per-bucket extrema."""
        var result = List[Int]()
        var series_index = self.series_index(series_id)
        if series_index == -1:
            return result^
        var count = self.series[series_index].count()
        var budget = count if limit <= 2 else min(limit, count)
        if self.facet_count() == 0 and self.facet_column_count() == 0:
            self._append_line_indices(series_index, List[Int](), count, budget, result)
            return result^

        # Preserve source order within each panel, even with interleaved rows.
        # Group indices only. The original source rows still own hits and styles.
        var lookup = Dict[String, Int]()
        var groups = List[List[Int]]()
        for index in range(count):
            ref point = self.series[series_index].points[index]
            # Prefix the row length so labels can include any separator.
            var key = String(
                Int(point.blank_facet), Int(point.blank_facet_column), ":",
                point.facet_value.byte_length(), ":", point.facet_value, point.facet_column_value,
            )
            var group = lookup.get(key, -1)
            if group == -1:
                group = len(groups)
                lookup[key] = group
                groups.append(List[Int]())
            groups[group].append(index)

        # Reserve endpoints first, then apportion spare capacity by interior
        # length. With too little room for all paths, draw whole pairs in order.
        var endpoints = 0
        for rows in groups:
            if len(rows) >= 2:
                endpoints += 2
        var extra = max(0, budget - endpoints)
        var interior = count - endpoints
        for rows in groups:
            var pair = 2 if len(rows) >= 2 else 0
            var share = 0
            if interior > 0:
                share = extra * (len(rows) - pair) // interior
            extra -= share
            interior -= len(rows) - pair
            if pair + share <= budget:
                self._append_line_indices(series_index, rows, len(rows), pair + share, result)
                budget -= pair + share
        return result^

    def _append_line_indices(
        self, series_index: Int, rows: List[Int], count: Int, limit: Int, mut result: List[Int]
    ):
        """Reduce one path. Empty rows denotes the original unfaceted order."""
        if limit == 0:
            return
        if count <= limit:
            for index in range(count):
                result.append(rows[index] if len(rows) else index)
            return
        if limit == 2:
            result.append(rows[0])
            result.append(rows[count - 1])
            return

        # Four representatives per bucket (first, min, max, last) retain
        # sharp extrema while bounding scene work for dense line data.
        var bucket_count = limit // 4
        if bucket_count < 1:
            bucket_count = 1
        for bucket in range(bucket_count):
            var start = bucket * count // bucket_count
            var end = (bucket + 1) * count // bucket_count
            if end <= start:
                end = start + 1
            if end > count:
                end = count
            var first = rows[start] if len(rows) else start
            var last = rows[end - 1] if len(rows) else end - 1
            var minimum = first
            var maximum = first
            for offset in range(start, end):
                var index = rows[offset] if len(rows) else offset
                if self.series[series_index].points[index].y < self.series[series_index].points[minimum].y:
                    minimum = index
                if self.series[series_index].points[index].y > self.series[series_index].points[maximum].y:
                    maximum = index
            var candidates = List[Int](capacity=4)
            candidates.append(first)
            if minimum != first and minimum != last:
                candidates.append(minimum)
            if maximum != first and maximum != last and maximum != minimum and (limit > 3 or len(candidates) == 1):
                candidates.append(maximum)
            if last != first:
                candidates.append(last)
            # Candidates from a bucket are small, so sort them locally and
            # append.  Buckets are already source-ordered; rebuilding the whole
            # result list for every candidate made reduction quadratic in the
            # output limit.
            for left in range(len(candidates)):
                for right in range(left + 1, len(candidates)):
                    if candidates[right] < candidates[left]:
                        var swap = candidates[left]
                        candidates[left] = candidates[right]
                        candidates[right] = swap
            for candidate_position in range(len(candidates)):
                var candidate = candidates[candidate_position]
                if len(result) == 0 or result[len(result) - 1] != candidate:
                    result.append(candidate)

    def line_indices(self, series_id: Int) -> List[Int]:
        """Return the explicitly configured line reduction indices."""
        return self._line_indices_for_limit(series_id, self.line_point_limit)

    def packet_line_indices(self, series_id: Int) -> List[Int]:
        """Return line representatives sized to the current plot viewport.

        Four values per horizontal pixel preserve first/last plus local
        extrema.  An explicit ``set_line_point_limit`` remains the tighter
        application-level budget when one is configured.
        """
        var limit = self.line_point_limit
        if limit <= 0:
            limit = Int(self.plot_area.width)
            if limit < 1:
                limit = 1
            limit *= 4
        return self._line_indices_for_limit(series_id, limit)

    def _scatter_count(self, index: Int) -> Int:
        ref series = self.series[index]
        if self.x_scale.kind != SCALE_LOG and self.y_scale.kind != SCALE_LOG:
            return series.count()
        var count = 0
        for point in series.points:
            if self.point_is_renderable(point):
                count += 1
        return count

    def scatter_indices(self, series_id: Int) -> List[Int]:
        """Sample valid markers in source order, retaining the original indices."""
        var result = List[Int]()
        var series_index = self.series_index(series_id)
        if series_index == -1:
            return result^
        ref series = self.series[series_index]
        var limit = self.scatter_point_limit
        var count = series.count()
        if limit > 0 and count > limit:
            count = self._scatter_count(series_index)
        if limit <= 0 or count <= limit:
            for index in range(series.count()):
                if self.point_is_renderable(series.points[index]):
                    result.append(index)
            return result^
        if count == series.count():
            for bucket in range(limit):
                result.append(bucket * count // limit)
            return result^
        # Nonpositive log values cannot take a representative's slot.
        var rank = 0
        for index in range(series.count()):
            if not self.point_is_renderable(series.points[index]):
                continue
            if rank == len(result) * count // limit:
                result.append(index)
            rank += 1
        return result^

    def _scene_scatter_indices(self, index: Int, selected: SelectedMarkers) -> List[Int]:
        var indices = self.scatter_indices(self.series[index].id)
        _include_selected_markers(indices, self, index, selected)
        return indices^

    def contains_plot_frame(self, cursor: Point) -> Bool:
        """Include the outside edge of the one-unit, half-pixel-offset axis frame."""
        var area = self.plot_area
        if area.width <= 0 or area.height <= 0 or not self._uses_linear_axis_style():
            return area.contains(cursor)
        return (
            self.bounds.contains(cursor) and area.x <= cursor.x <= area.x + area.width + 1
            and area.y <= cursor.y <= area.y + area.height + 1
        )

    def hit_painted_circle(self, cursor: Point, selected: SelectedMarkers) -> PlotHit:
        """Return the frontmost interactive row circle painted by the scene."""
        var hit = PlotHit()
        var clip = self.bounds if self._fits_scatter_symbols() else self.plot_area
        if not clip.contains(cursor):
            return hit
        for layer in range(len(self.series) - 1, -1, -1):
            ref series = self.series[layer]
            if not series.visible or not (series.kind == PLOT_SCATTER or series.kind == PLOT_DOT or series.kind == PLOT_BUBBLE):
                continue
            var indices = self._scene_scatter_indices(layer, selected)
            for i in range(len(indices) - 1, -1, -1):
                var index = indices[i]
                ref source = series.points[index]
                if not source.interactive or source.glyph.value != PlotGlyphKind.ROW.value:
                    continue
                var center = self.screen_point(source)
                var dx = cursor.x - center.x
                var dy = cursor.y - center.y
                var distance = dx * dx + dy * dy
                var restyled = (layer, index) in selected
                var diameter = self.selection_diameter if restyled else series.point_size(index)
                if diameter > 0 and distance <= diameter * diameter / 4:
                    if not self.point_style_allows_hit(layer, source, selected_marker=restyled):
                        continue
                    hit.series_id = series.id
                    hit.point_index = index
                    hit.row_key = source.row_key
                    hit.distance_squared = distance
                    return hit
        return hit

    def packet_scatter_indices(self, series_id: Int) -> List[Int]:
        """Return one deterministic representative per screen-space cell.

        The packet can use a bounded viewport grid even when the legacy Scene
        path is left at full fidelity.  Source order and stable row keys remain
        intact in ``Plot`` for hit testing, selection, and accessibility.
        """
        var result = List[Int]()
        var series_index = self.series_index(series_id)
        if series_index == -1:
            return result^
        var count = self.series[series_index].count()
        var limit = self.scatter_point_limit
        if limit <= 0:
            var width = Int(self.plot_area.width)
            var height = Int(self.plot_area.height)
            if width < 1:
                width = 1
            if height < 1:
                height = 1
            limit = width * height // 4
            if limit < 1024:
                limit = 1024
        if count <= limit or self._scatter_count(series_index) <= limit:
            return self.scatter_indices(series_id)

        var width = self.plot_area.width if self.plot_area.width > 0.0 else 1.0
        var height = self.plot_area.height if self.plot_area.height > 0.0 else 1.0
        var aspect = width / height
        var columns = Int(sqrt(Float32(limit) * aspect))
        if columns < 1:
            columns = 1
        if columns > limit:
            columns = limit
        var rows = limit // columns
        if rows < 1:
            rows = 1
        var cells = List[Int]()
        for _ in range(columns * rows):
            cells.append(-1)
        for index in range(count):
            var point = self.series[series_index].points[index]
            if not self.point_is_renderable(point):
                continue
            # Keep the original cell assignments. Rounding a mark across a
            # grid boundary can displace a different row far from the boundary.
            var screen = self._screen_point(point, for_sampling=True)
            var column = Int((screen.x - self.plot_area.x) / width * Float32(columns))
            var row = Int((screen.y - self.plot_area.y) / height * Float32(rows))
            if column < 0:
                column = 0
            if column >= columns:
                column = columns - 1
            if row < 0:
                row = 0
            if row >= rows:
                row = rows - 1
            var cell = row * columns + column
            if cells[cell] == -1:
                cells[cell] = index
        for cell in range(len(cells)):
            if cells[cell] != -1:
                result.append(cells[cell])
        return result^

    def _grid_line_id(self, axis: Int, index: Int) -> Int:
        return 100 + axis * 10 + index

    def build_render_packet(self, selected_markers: SelectedMarkers = SelectedMarkers()) -> PlotRenderPacket:
        """Build the dense mark layer as ordered contiguous batches.

        This is an optional acceleration path.  The full ``Scene`` remains the
        portable fallback and still carries axes, labels, legends, annotations,
        and unsupported marks.  The packet contains screen-space line and
        instance data only, so a native renderer can cross the FFI boundary once
        per ordered batch while retaining the complete source data in ``Plot``.
        """
        var source_count = 0
        var emitted_count = 0
        for series_index in range(len(self.series)):
            source_count += self.series[series_index].count()
        var packet = PlotRenderPacket(self.bounds, self.plot_area)
        # Size the wire buffers from the mark families that will actually use
        # them.  In particular, a million-point scatter plot should reserve
        # for its viewport budget rather than for a hypothetical million line
        # segments and two million instances.  List growth remains available
        # for future marks with larger expansion.
        var line_capacity = 0
        var instance_capacity = 0
        var scatter_limit = self.scatter_point_limit
        if scatter_limit <= 0:
            var scatter_width = Int(self.plot_area.width)
            var scatter_height = Int(self.plot_area.height)
            if scatter_width < 1:
                scatter_width = 1
            if scatter_height < 1:
                scatter_height = 1
            scatter_limit = scatter_width * scatter_height // 4
            if scatter_limit < 1024:
                scatter_limit = 1024
        var line_limit = self.line_point_limit
        if line_limit <= 0:
            line_limit = Int(self.plot_area.width)
            if line_limit < 1:
                line_limit = 1
            line_limit *= 4
        for series_index in range(len(self.series)):
            var series_count = self.series[series_index].count()
            if not self.series[series_index].visible or series_count == 0:
                continue
            var kind = self.series[series_index].kind
            if kind >= PLOT_CATALOG_FIRST and kind <= PLOT_CATALOG_LAST:
                # Catalog marks use the complete Scene path until their
                # specialized dense-packet expansions are proven.
                continue
            if kind == PLOT_AREA or kind == PLOT_BAND or kind == PLOT_TEXT:
                continue
            if kind == PLOT_BAR or kind == PLOT_COLUMN or kind == PLOT_HISTOGRAM:
                instance_capacity += series_count
            elif kind == PLOT_RULE:
                line_capacity += 1
            elif kind == PLOT_BOX:
                instance_capacity += series_count
                line_capacity += series_count * 4
            elif kind == PLOT_ERROR_BAR or kind == PLOT_INTERVAL or kind == PLOT_TICK:
                line_capacity += series_count
            elif (
                kind == PLOT_LINE
                or kind == PLOT_STEP
                or kind == PLOT_DENSITY
                or kind == PLOT_ECDF
                or kind == PLOT_REGRESSION
            ):
                var point_capacity = series_count if series_count < line_limit else line_limit
                if point_capacity > 1:
                    if kind == PLOT_STEP or kind == PLOT_ECDF:
                        line_capacity += (point_capacity - 1) * 2
                    else:
                        line_capacity += point_capacity - 1
            elif kind == PLOT_SCATTER or kind == PLOT_DOT or kind == PLOT_BUBBLE:
                var marker_capacity = series_count if series_count < scatter_limit else scatter_limit
                instance_capacity += marker_capacity
            elif kind == PLOT_RECT or kind == PLOT_HEATMAP or kind == PLOT_HEXBIN:
                instance_capacity += series_count
        packet.reserve(line_capacity, instance_capacity, len(self.series) * 2)
        for series_index in range(len(self.series)):
            var series_count = self.series[series_index].count()
            if not self.series[series_index].visible or series_count == 0:
                continue

            var kind = self.series[series_index].kind
            if kind >= PLOT_CATALOG_FIRST and kind <= PLOT_CATALOG_LAST:
                packet.fallback_required = True
                continue
            if (
                kind == PLOT_AREA
                or kind == PLOT_BAND
                or kind == PLOT_TEXT
            ):
                # Filled areas and text still use the ordered Scene path until
                # their dedicated GPU representations are available.
                packet.fallback_required = True
                continue

            if (
                kind == PLOT_BAR
                or kind == PLOT_COLUMN
                or kind == PLOT_HISTOGRAM
            ):
                var bar_width = self.plot_area.width / Float32(series_count * 2)
                if bar_width < 2.0:
                    bar_width = 2.0
                for point_index in range(series_count):
                    var source_point = self.series[series_index].points[point_index]
                    if not self.point_is_renderable(source_point):
                        continue
                    var point = self._screen_point(source_point)
                    var point_color = self.series[series_index].color
                    if source_point.has_color:
                        point_color = source_point.color
                    var current_width = bar_width
                    var bar_left = point.x - current_width * 0.5
                    if source_point.has_x2:
                        var extent_point = source_point
                        extent_point.x = source_point.x2
                        var extent = self._screen_point(extent_point)
                        bar_left = point.x if point.x < extent.x else extent.x
                        current_width = point.x - extent.x
                        if current_width < 0.0:
                            current_width = -current_width
                        if current_width < 1.0:
                            current_width = 1.0
                    var baseline = self._zero_baseline(source_point)
                    var top = point.y if point.y < baseline else baseline
                    var bottom = point.y if point.y > baseline else baseline
                    packet.append_rect(
                        Rect(bar_left, top, current_width, bottom - top),
                        point_color,
                        self.series[series_index].opacity * source_point.opacity,
                    )
                    emitted_count += 1
                continue

            if kind == PLOT_RULE:
                var source_point = self.series[series_index].points[0]
                if self.y_scale.kind == SCALE_LOG and source_point.y <= 0.0:
                    continue
                var screen = self._screen_point(source_point)
                var rule_color = self.series[series_index].color
                if source_point.has_color:
                    rule_color = source_point.color
                packet.append_line(
                    Point(self.plot_area.x, screen.y),
                    Point(self.plot_area.x + self.plot_area.width, screen.y),
                    rule_color,
                    self.series[series_index].line_width,
                    self.series[series_index].opacity * source_point.opacity,
                )
                emitted_count += 1
                continue

            if kind == PLOT_BOX:
                for point_index in range(series_count):
                    var source_point = self.series[series_index].points[point_index]
                    if not source_point.has_statistics:
                        continue
                    var point = self._screen_point(source_point)
                    var q3_point = source_point
                    q3_point.y = source_point.y2
                    var q3 = self._screen_point(q3_point)
                    var low_point = source_point
                    low_point.y = source_point.stat_low
                    var low = self._screen_point(low_point)
                    var high_point = source_point
                    high_point.y = source_point.stat_high
                    var high = self._screen_point(high_point)
                    var median_point = source_point
                    median_point.y = source_point.stat_median
                    var median = self._screen_point(median_point)
                    var point_color = self.series[series_index].color
                    if source_point.has_color:
                        point_color = source_point.color
                    var box_width = source_point.size
                    if box_width == 6.0:
                        box_width = 18.0
                    var left = point.x - box_width * 0.5
                    var top = point.y if point.y < q3.y else q3.y
                    var height = point.y - q3.y
                    if height < 0.0:
                        height = -height
                    var opacity = self.series[series_index].opacity * source_point.opacity
                    packet.append_rect(
                        Rect(left, top, box_width, height), point_color, opacity
                    )
                    packet.append_line(
                        Point(left, median.y),
                        Point(left + box_width, median.y),
                        self.axis_color,
                        self.series[series_index].line_width,
                        opacity,
                    )
                    packet.append_line(
                        Point(point.x, low.y),
                        Point(point.x, high.y),
                        point_color,
                        self.series[series_index].line_width,
                        opacity,
                    )
                    packet.append_line(
                        Point(left + box_width * 0.2, low.y),
                        Point(left + box_width * 0.8, low.y),
                        point_color,
                        self.series[series_index].line_width,
                        opacity,
                    )
                    packet.append_line(
                        Point(left + box_width * 0.2, high.y),
                        Point(left + box_width * 0.8, high.y),
                        point_color,
                        self.series[series_index].line_width,
                        opacity,
                    )
                    emitted_count += 1
                continue

            if kind == PLOT_ERROR_BAR or kind == PLOT_INTERVAL:
                for point_index in range(series_count):
                    var source_point = self.series[series_index].points[point_index]
                    var point = self._screen_point(source_point)
                    var end_point = source_point
                    if source_point.has_y2:
                        end_point.y = source_point.y2
                    var end_screen = self._screen_point(end_point)
                    var point_color = self.series[series_index].color
                    if source_point.has_color:
                        point_color = source_point.color
                    var error = self.series[series_index].marker_size * 1.5
                    var lower = point.y - error
                    var upper = point.y + error
                    if source_point.has_y2:
                        lower = point.y if point.y < end_screen.y else end_screen.y
                        upper = point.y if point.y > end_screen.y else end_screen.y
                    packet.append_line(
                        Point(point.x, lower),
                        Point(point.x, upper),
                        point_color,
                        self.series[series_index].line_width,
                        self.series[series_index].opacity * source_point.opacity,
                    )
                    emitted_count += 1
                continue

            var indices = List[Int]()
            var is_line = (
                kind == PLOT_LINE
                or kind == PLOT_STEP
                or kind == PLOT_DENSITY
                or kind == PLOT_ECDF
                or kind == PLOT_REGRESSION
            )
            var is_marker = (
                kind == PLOT_SCATTER
                or kind == PLOT_DOT
                or kind == PLOT_BUBBLE
            )
            if is_line:
                indices = self.packet_line_indices(self.series[series_index].id)
            elif is_marker:
                indices = self.packet_scatter_indices(self.series[series_index].id)
                _include_selected_markers(indices, self, series_index, selected_markers)
            elif kind == PLOT_TICK:
                for index in range(series_count):
                    if self.point_is_renderable(self.series[series_index].points[index]):
                        indices.append(index)
            else:
                for index in range(series_count):
                    indices.append(index)

            for rendered_index in range(len(indices)):
                var point_index = indices[rendered_index]
                var source_point = self.series[series_index].points[point_index]
                var point = self._screen_point(source_point)
                var point_color = self.series[series_index].color
                if source_point.has_color:
                    point_color = source_point.color
                var point_size = self.series[series_index].point_size(point_index)
                var opacity = self.series[series_index].opacity * source_point.opacity

                if is_marker:
                    if (series_index, point_index) in selected_markers:
                        point_size = self.selection_diameter
                        point_color = self.interaction_colors.selection
                    packet.append_marker(point, point_size, point_color, opacity)
                elif (
                    kind == PLOT_RECT
                    or kind == PLOT_HEATMAP
                    or kind == PLOT_HEXBIN
                ):
                    var half_size = point_size * 0.5
                    var rect_end = source_point
                    if source_point.has_x2:
                        rect_end.x = source_point.x2
                    if source_point.has_y2:
                        rect_end.y = source_point.y2
                    var rect_end_screen = self._screen_point(rect_end)
                    var rect_left = point.x if point.x < rect_end_screen.x else rect_end_screen.x
                    var rect_top = point.y if point.y < rect_end_screen.y else rect_end_screen.y
                    var rect_width = point.x - rect_end_screen.x
                    if rect_width < 0.0:
                        rect_width = -rect_width
                    var rect_height = point.y - rect_end_screen.y
                    if rect_height < 0.0:
                        rect_height = -rect_height
                    if not source_point.has_x2:
                        rect_left = point.x - half_size
                        rect_width = point_size
                    if not source_point.has_y2:
                        rect_top = point.y - half_size
                        rect_height = point_size
                    if (
                        (kind == PLOT_HEATMAP or kind == PLOT_HEXBIN)
                        and source_point.size <= 0.0
                    ):
                        continue
                    packet.append_rect(
                        Rect(rect_left, rect_top, rect_width, rect_height),
                        point_color,
                        opacity,
                    )
                elif kind == PLOT_TICK:
                    packet.append_line(
                        Point(point.x, point.y - point_size),
                        Point(point.x, point.y + point_size),
                        point_color,
                        self.series[series_index].line_width,
                        opacity,
                    )

                if is_line and rendered_index > 0:
                    var previous_index = indices[rendered_index - 1]
                    var previous_source = self.series[series_index].points[previous_index]
                    if self._line_rows_connect(series_index, previous_index, point_index, len(indices) < series_count):
                        var previous = self._screen_point(previous_source)
                        if kind == PLOT_STEP or kind == PLOT_ECDF:
                            packet.append_line(
                                previous,
                                Point(point.x, previous.y),
                                point_color,
                                self.series[series_index].line_width,
                                opacity,
                            )
                            packet.append_line(
                                Point(point.x, previous.y),
                                point,
                                point_color,
                                self.series[series_index].line_width,
                                opacity,
                            )
                        else:
                            packet.append_line(
                                previous,
                                point,
                                point_color,
                                self.series[series_index].line_width,
                                opacity,
                            )
            emitted_count += len(indices)

        packet.source_point_count = source_count
        packet.emitted_point_count = emitted_count
        return packet^

    def _has_fitted_radial_domain(self) -> Bool:
        if len(self.series) != 1:
            return False
        ref series = self.series[0]
        return (
            series.has_layout_domain and _uses_radial_frame(series.kind)
            and self.x_scale.data_min == series.layout_x_min and self.x_scale.data_max == series.layout_x_max
            and self.y_scale.data_min == series.layout_y_min and self.y_scale.data_max == series.layout_y_max
        )

    def _uses_cartesian_axes(self) -> Bool:
        if len(self.series) != 1 or not self.series[0].has_layout_domain:
            return True
        var kind = self.series[0].kind
        return not (
            _uses_radial_frame(kind)
            or kind == PLOT_ARC_DIAGRAM
            or kind == PLOT_BUMP
            or kind == PLOT_PARALLEL
            or kind == PLOT_FUNNEL
            or kind == PLOT_CALENDAR_HEATMAP
            or kind == PLOT_SANKEY
            or kind == PLOT_CHORD
            or kind == PLOT_SUNBURST
        )

    def _is_population_pyramid(self) -> Bool:
        return len(self.series) == 1 and self.series[0].has_layout_domain and self.series[0].kind == PLOT_POPULATION_PYRAMID

    def _uses_catalog_trace_labels(self) -> Bool:
        return (len(self.series) == 1 and self.series[0].has_layout_domain
            and (self.series[0].kind == PLOT_PARALLEL or self.series[0].kind == PLOT_BUMP
                or self.series[0].kind == PLOT_ARC_DIAGRAM))

    def _append_catalog_trace_labels(self, mut scene: Scene):
        """Sample complete labels: endpoints first, then source order.

        Labels use the portable measured font. Admission never changes points,
        source keys or names; restoring a viewport recomputes the same sample.
        """
        if not self._uses_catalog_trace_labels() or not self.series[0].visible:
            return
        if self.plot_area.width <= 0 or self.plot_area.height <= 0:
            return
        var occupied = List[Rect]()
        var accepted = Set[Int]()
        var cells = List[Rect](length=self.series[0].count(), fill=Rect(0,0,0,0))
        # Horizontal names claim their own bottom strip before rank numbers.
        for ranks in [False, True]:
            var indices = List[Int]()
            for i in range(self.series[0].count()):
                var source = self.series[0].points[i]
                if source.interactive or not source.text:
                    continue
                if (source.part == "rank") == ranks:
                    indices.append(i)
            var order = List[Int]()
            if len(indices):
                order.append(indices[0])
                if len(indices) > 1:
                    order.append(indices[len(indices)-1])
                for j in range(1, len(indices)-1):
                    order.append(indices[j])
            for i in order:
                var source = self.series[0].points[i]
                var anchor = self._screen_point(source)
                var width = Float32(source.text.count_codepoints()*7)
                var cell = Rect(anchor.x-width/2, self.plot_area.y+self.plot_area.height+8, width, 9)
                if ranks:
                    cell.x = self.plot_area.x-width-6
                    cell.y = anchor.y-3
                else:
                    cell.x = max(self.bounds.x+4, min(cell.x, self.bounds.x+self.bounds.width-width-4))
                cell.x = round(cell.x)
                cell.y = round(cell.y)
                if (cell.x < self.bounds.x+4 or cell.y < self.bounds.y+4
                    or cell.x+cell.width > self.bounds.x+self.bounds.width-4
                    or cell.y+cell.height > self.bounds.y+self.bounds.height-4):
                    continue
                var overlaps = False
                for prior in occupied:
                    overlaps = overlaps or (cell.x < prior.x+prior.width+4 and cell.x+cell.width+4 > prior.x
                        and cell.y < prior.y+prior.height+4 and cell.y+cell.height+4 > prior.y)
                if not overlaps:
                    occupied.append(cell)
                    accepted.add(i)
                    cells[i] = cell
        # Keep source order and command identities independent of admission order.
        for i in range(self.series[0].count()):
            if i in accepted:
                var source = self.series[0].points[i]
                if source.part != "rank":
                    # Keep the true dimension/node endpoint visible when its
                    # complete name is displaced to fit the viewport.
                    var anchor = self._screen_point(source)
                    var attachment = Point(cells[i].x+cells[i].width/2, cells[i].y-2)
                    scene.append_line(760000+i, anchor, attachment, self.axis_color, 1.5)
                scene.append_text_styled(500000+i, self.series[0].points[i].text,
                    cells[i], self.axis_color, SceneTextStyle(LABEL_FONT, 11))

    def _append_radar_labels(self, mut scene: Scene):
        # Match the Python seven-point cells and screen-space gap. Keep names
        # outside the marks, allowing the side margins but reserving title and legend.
        var style = SceneTextStyle(LABEL_FONT, 11)
        var occupied = List[Rect]()
        # Fit the same complete seven-pixel cells as the Python reference.
        # The ink cell is checked below; an extra inset changes ellipsis choices.
        var left = self.bounds.x
        var right = self.bounds.x + self.bounds.width
        var top = self.plot_area.y if self.title else self.bounds.y + 4
        var bottom = self.bounds.y + self.bounds.height - Float32(28 if self.show_legend else 4)
        var gap = max(Float32(8), self.series[0].marker_size / 2 + 5)
        var below_title_label = top
        var center = Point(self.x_scale.map(0, False), self.y_scale.map(0, False))
        for i in range(len(self.series[0].layout_labels)):
            ref label = self.series[0].layout_labels[i]
            var x = self.x_scale.map(label.x, False)
            var y = self.y_scale.map(label.y, False)
            if not self.plot_area.contains(Point(x, y)):
                continue
            var dx = x - center.x
            var dy = y - center.y
            var distance = sqrt(dx * dx + dy * dy)
            if distance < 1:
                continue
            var cosine = dx / distance
            # If the title occupies the space above the top spoke, set its
            # name alongside the tip instead of moving it over the polygon.
            var beside_title = abs(cosine) <= .3 and y + gap * dy / distance - 5 < top
            if beside_title:
                cosine = 1
                y = max(y, top + 5)
                # Clear adjacent full-scale markers on a densely filled rim.
                var radius = distance + self.series[0].marker_size / 2
                var rise = max(Float32(0), center.y - (y + 4))
                var rim = sqrt(max(Float32(0), radius * radius - rise * rise))
                x = max(x, center.x + rim - gap + 2)
            else:
                y += gap * dy / distance
            x += gap * cosine
            y += 4
            var space = 2 * min(x - left, right - x)
            if cosine > .3:
                space = right - x
            elif cosine < -.3:
                space = x - left
            var text = _label_text(label.text, space)
            if text == "" or (text == "…" and text != label.text):
                continue
            var line = measure_axis_line(text, style)
            if cosine < -.3:
                x -= line.advance
            elif cosine <= .3:
                x -= line.advance / 2
            var height = line.cap_height + line.descent
            # Leave a line below a displaced top name, moving the right
            # neighbor by at most the spoke gap on very small dials.
            if not beside_title and cosine > .7 and y - height >= below_title_label - gap:
                y = max(y, below_title_label + height)
            var box = Rect(x, y - height, line.advance, height)
            if box.y < top or y > bottom:
                continue
            var crowded = False
            for previous in occupied:
                var overlap = previous.intersection(box)
                if overlap.width > 0 and overlap.height > 0:
                    crowded = True
                    break
            if not crowded:
                if beside_title:
                    below_title_label = y + 3
                occupied.append(Rect(box.x - 3, box.y - 3, box.width + 6, box.height + 6))
                scene.append_text_styled(710000 + i, text, box, self.axis_color, style)

    def _append_flow_calendar_label(
        self, mut scene: Scene, mut occupied: List[Rect], identity: Int,
        text: String, bounds: Rect, align: Int,
    ):
        # Fit in the plot's outer bounds, including the reserved header and
        # margins. Keep the SVG anchor independent of the rounded ink origin.
        var available = self.bounds.x + self.bounds.width - bounds.x
        if align == TEXT_ALIGN_END:
            available = bounds.x - self.bounds.x
        var fitted = _label_text(text, available)
        if fitted == "":
            return
        var cell = anchored_label_cell(fitted, bounds, align)
        if (cell.x < self.bounds.x or cell.x + cell.width > self.bounds.x + self.bounds.width
            or cell.y < self.bounds.y or cell.y + cell.height > self.bounds.y + self.bounds.height):
            return
        # Keep two pixels between accepted ink cells, in caller priority order.
        for prior in occupied:
            if (cell.x < prior.x + prior.width + 2 and prior.x < cell.x + cell.width + 2
                and cell.y < prior.y + prior.height + 2 and prior.y < cell.y + cell.height + 2):
                return
        occupied.append(cell)
        var ink = self.axis_color
        if (self.series[0].kind == PLOT_SANKEY and self.series[0].has_layout_domain
            and cell.x < self.plot_area.x + self.plot_area.width):
            # Software strokes the triangles Canvas fills. A translucent backing
            # works on either surface, including a band edge crossing a glyph.
            # Leave margin labels and explicit axis colors alone.
            var axis = PlotTheme().axis
            if (ink.red == axis.red and ink.green == axis.green
                and ink.blue == axis.blue and ink.alpha == axis.alpha):
                # Cover the fractional SVG anchor as well as the rounded bitmap
                # without extending past the two-pixel gap reserved above.
                var backing = Rect(cell.x - 2, cell.y - 2, cell.width + 3.5, cell.height + 3)
                scene.append_rounded_rect(
                    identity + 10000, backing.intersection(self.bounds), Color(0, 0, 0, 0.5), 1,
                )
                ink = Color(1, 1, 1, 1)
        scene.append_text_styled(
            identity, fitted, bounds, ink,
            SceneTextStyle("DejaVu Sans", 12, align=align, fallback=LABEL_FONT, anchored=True),
        )

    def _append_gauge_value(self, mut scene: Scene, identity: Int, text: String, anchor: Point):
        # Keep the whole number in the dial's open 90-degree sector. At
        # compact sizes move it away from the pivot and both needle limits.
        var style = SceneTextStyle(LABEL_FONT, 11)
        var line = measure_axis_line(text, style)
        var height = line.cap_height + line.descent
        var half_width = line.advance / 2
        var pivot = self.y_scale.map(0, False)
        var rx = abs(self.x_scale.map(1, False) - self.x_scale.map(0, False))
        var ry = abs(self.y_scale.map(1, False) - pivot)
        if rx <= 0 or ry <= 0 or not self.plot_area.contains(Point(self.x_scale.map(0, False), pivot)):
            return
        var clearance = (half_width + 2) * ry / rx + 2
        var top = max(anchor.y - height, pivot + clearance)
        if self.y_scale.pixel_min < self.y_scale.pixel_max:
            top = min(anchor.y, pivot - clearance - height)
        var area = self.plot_area
        if (anchor.x - half_width < area.x or anchor.x + half_width > area.x + area.width
            or top < area.y or top + height > area.y + area.height):
            return
        scene.append_text_styled(identity, text, Rect(anchor.x - half_width, top, line.advance, height), self.axis_color, style)

    def _append_radar_legend(self, mut scene: Scene, y: Float32):
        # One native PlotSeries contains all radar polygons. Its declared field
        # order and palette form the legend, rather than the generic layer name.
        var count = len(self.series[0].legend_labels)
        if count == 0 or self.plot_area.width <= 0 or y < self.plot_area.y + self.plot_area.height + 4:
            return
        var capacity = max(1, Int(self.plot_area.width / 32))
        var stride = (count + capacity - 1) // capacity
        var slots = (count + stride - 1) // stride
        var slot = self.plot_area.width / Float32(slots)
        for i in range(slots):
            var index = i * stride
            var label = _label_text(self.series[0].legend_labels[index], slot - 18)
            if label == "":
                continue
            var x = self.plot_area.x + Float32(i) * slot
            var swatch_id = 500 + 2 * i
            scene.append_rect(swatch_id, Rect(x, y, 9, 9), self.series[0].legend_colors[index])
            scene.append_text_styled(
                swatch_id + 1, label, Rect(x + 13, y, slot - 13, 9),
                self.axis_color, SceneTextStyle(LABEL_FONT, 11),
            )

    def _append_funnel_legend(self, mut scene: Scene, y: Float32):
        # The specialized layout already ranked the stages at source precision.
        # Sample only the legend, keeping all bands and their hit targets intact.
        var count = len(self.series[0].points)
        if count == 0 or y < self.plot_area.y + self.plot_area.height + 4:
            return
        var capacity = max(1, Int(self.plot_area.width / 32))
        var stride = (count + capacity - 1) // capacity
        var slots = (count + stride - 1) // stride
        var slot = self.plot_area.width / Float32(slots)
        for i in range(slots):
            ref stage = self.series[0].points[i * stride]
            var label = _label_text(stage.text, slot - 18)
            if label == "":
                continue
            var x = self.plot_area.x + Float32(i) * slot
            # Pair IDs so a wide legend cannot reuse a text ID for swatch 101.
            var swatch_id = 500 + 2 * i
            scene.append_rect(swatch_id, Rect(x, y, 9, 9), stage.color)
            scene.append_text_styled(
                swatch_id + 1, label, Rect(x + 13, y, slot - 13, 9),
                self.axis_color, SceneTextStyle(LABEL_FONT, 11),
            )

    def _append_compact_pyramid_ticks(self, mut scene: Scene):
        # Keep the mirrored endpoints and zero when they fit. On very narrow
        # canvases retain zero alone rather than overlap or truncate numbers.
        var style = self._axis_label_style()
        style.align = TEXT_ALIGN_START
        var previous_right = self.bounds.x
        var endpoints_fit = True
        var labels = List[String]()
        var boxes = List[Rect]()
        var y = self.plot_area.y + self.plot_area.height
        for index in range(3):
            var label = String(self.x_scale.tick(index, 2))
            var line = measure_axis_line(label, style)
            var width = line.advance
            var x = self.plot_area.x + self.plot_area.width * Float32(index) / 2
            var left = max(self.bounds.x + 2, min(x - width / 2, self.bounds.x + self.bounds.width - width - 2))
            endpoints_fit = endpoints_fit and width <= self.bounds.width - 4 and (index == 0 or left >= previous_right + 8)
            previous_right = left + width
            labels.append(label^)
            var height = line.cap_height + line.descent if style.family == LABEL_FONT else line.cap_height
            boxes.append(Rect(left, y + 6, width, height))
        for index in range(3):
            if (not endpoints_fit and index != 1) or boxes[index].width > self.bounds.width - 4:
                continue
            var x = self.plot_area.x + self.plot_area.width * Float32(index) / 2
            scene.append_line(160 + index, Point(x, y), Point(x, y + 5), self.axis_color, 1)
            scene.append_text_styled(700 + index, labels[index], boxes[index], self.axis_color, style)

    def _uses_linear_axis_style(self) -> Bool:
        if not self.linear_axis_rule or self.x_scale.kind != SCALE_LINEAR or self.y_scale.kind != SCALE_LINEAR:
            return False
        if self.facet_count() or self.facet_column_count():
            return False
        for index in range(len(self.series)):
            if self.series[index].has_layout_domain or len(self.series[index].category_labels):
                return False
        return True

    def set_legend_visible(mut self, visible: Bool):
        if self.show_legend == visible:
            return
        self.show_legend = visible
        if self._uses_linear_axis_style():
            self.update_plot_area()
        self._touch()

    def _axis_label_style(self) -> SceneTextStyle:
        if self.label_style:
            return self.label_style.value()
        if self._uses_linear_axis_style():
            return SceneTextStyle("sans-serif", 10, anchored=True)
        return SceneTextStyle(LABEL_FONT, 11)

    def _measure_six_ticks(self, scale: PlotScale, horizontal: Bool) -> Bool:
        if self.label_style:
            return True
        # Precise labels can exceed the legacy fixed boxes. Measure and thin
        # them with the styled axis policy, keeping all six grid positions.
        if len(self.series) == 1:
            ref series = self.series[0]
            if horizontal and (series.layout_x_unit != 1 or series.layout_x_origin != 0):
                return False
            if not horizontal and (series.layout_y_unit != 1 or series.layout_y_origin != 0):
                return False
        return _linear_ticks_collide(scale)

    def _x_tick_label(self, index: Int) -> String:
        var tick_index = _six_tick_index(self.x_scale, index, True)
        var value = self.x_scale.tick(tick_index, 5)
        if len(self.series) == 1:
            ref series = self.series[0]
            if series.layout_x_unit != 1 or series.layout_x_origin != 0:
                return String(series.layout_x_origin + Float64(value) * series.layout_x_unit)
        if self.x_scale.kind == SCALE_LINEAR:
            return _linear_tick_text(self.x_scale, tick_index, value)
        return self.x_scale.format(value)

    def _y_tick_label(self, index: Int) -> String:
        var tick_index = _six_tick_index(self.y_scale, index, False)
        var value = self.y_scale.tick(tick_index, 5)
        if len(self.series) == 1:
            ref series = self.series[0]
            if series.layout_y_unit != 1 or series.layout_y_origin != 0:
                return String(series.layout_y_origin + Float64(value) * series.layout_y_unit)
        if self.y_scale.kind == SCALE_LINEAR:
            return _linear_tick_text(self.y_scale, tick_index, value)
        return String(value)

    def _six_tick_layout(self, scale: PlotScale, length: Float32, horizontal: Bool, style: SceneTextStyle) -> AxisLayout:
        var layout = AxisLayout()
        for index in range(6):
            var fraction = Float32(index) / 5
            var offset = length * (fraction if horizontal else 1 - fraction)
            var tick_index = _six_tick_index(scale, index, horizontal)
            var value = scale.tick(tick_index, 5)
            var text = _linear_tick_text(scale, tick_index, value) if scale.kind == SCALE_LINEAR else scale.format(value)
            if len(self.series) == 1:
                ref series = self.series[0]
                if horizontal and (series.layout_x_unit != 1 or series.layout_x_origin != 0):
                    text = self._x_tick_label(index)
                elif not horizontal and (series.layout_y_unit != 1 or series.layout_y_origin != 0):
                    text = self._y_tick_label(index)
            var align = TEXT_ALIGN_END
            if horizontal:
                align = TEXT_ALIGN_START if index == 0 else (TEXT_ALIGN_END if index == 5 else TEXT_ALIGN_CENTER)
            layout.add(text, Float64(offset), self._axis_measurements.line(text, style), horizontal, align)
        layout.finish(horizontal, length)
        # The usual parity rule keeps both endpoints. Even that pair can
        # overlap when the other axis reserves space for precise labels.
        if _linear_ticks_collide(scale):
            var end: Float32 = 0
            for i in range(6):
                ref label = layout.labels[i if horizontal else 5 - i]
                if not label.visible:
                    continue
                var box = label.bounds
                var start = box.x if horizontal else box.y
                var stop = start + (box.width if horizontal else box.height)
                if (horizontal and (start < 0 or stop > length)) or (start < end and end > 0):
                    label.visible = False
                else:
                    end = stop
        return layout^

    def _fit_categories(self, labels: List[String], horizontal: Bool, style: SceneTextStyle) -> Float32:
        var length = self.bounds.width if horizontal else self.bounds.height
        var layout = self._category_layout(labels, horizontal, length, -1, style)
        return ceil(layout.bottom) + 5 if horizontal else min(self.bounds.width / 3, layout.left + 1)

    def _category_layout(self, labels: List[String], horizontal: Bool, length: Float32,
                         available: Float32, style: SceneTextStyle) -> AxisLayout:
        var layout = AxisLayout()
        var scale = self.x_scale if horizontal else self.y_scale
        if scale.pixel_min > scale.pixel_max:
            scale.set_range(length, 0)
        else:
            scale.set_range(0, length)
        for index in range(len(labels)):
            var label = labels[index]
            var line = self._axis_measurements.line(label, style)
            if available >= 0 and line.advance > available:
                label = _fit_label(label, available, style)
                line = measure_axis_line(label, style)
            var offset = scale.map(Float32(index), False)
            var align = TEXT_ALIGN_END
            if horizontal:
                align = TEXT_ALIGN_START if offset == 0 else (TEXT_ALIGN_END if offset == length else TEXT_ALIGN_CENTER)
            layout.add(label, Float64(offset), line, horizontal, align)
        layout.finish(horizontal, length)
        return layout^

    def _append_category_axis(self, mut scene: Scene, labels: List[String], horizontal: Bool, identity: Int):
        var area = self.plot_area
        if area.width <= 0 or area.height <= 0:
            return
        var style = self._axis_label_style()
        var length = area.width if horizontal else area.height
        var available = length if horizontal else area.x - self.bounds.x - 8
        var origin = Point(area.x, area.y + (area.height if horizontal else 0))
        if style.anchored:
            # Band centers are unsnapped along the axis. Across it the rule
            # and its tick-label anchor start at the center of the pixel.
            if horizontal:
                origin.y += 0.5
            else:
                origin.x += 0.5
        var layout = self._category_layout(labels, horizontal, length, available, style)
        var last = -1
        for index in range(len(labels)):
            ref label = layout.labels[index]
            var offset = Float32(label.offset)
            if identity != 900 and offset >= 0 and offset <= length:
                var tick_id = (160 if horizontal else 180) + index if index < 6 else (940000 if horizontal else 950000) + index
                if horizontal:
                    scene.append_line(tick_id, Point(origin.x + offset, origin.y), Point(origin.x + offset, origin.y + 5), self.axis_color, 1)
                else:
                    scene.append_line(tick_id, Point(origin.x, origin.y + offset), Point(origin.x - 5, origin.y + offset), self.axis_color, 1)
            if not label.visible or not label.text or label.offset < 0 or label.offset > Float64(length):
                continue
            var box = label.bounds
            if horizontal and (origin.x + box.x < self.bounds.x or origin.x + box.x + box.width > self.bounds.x + self.bounds.width):
                continue
            # At very small sizes even the two surviving endpoints can collide.
            if last >= 0:
                var previous = layout.labels[last].bounds
                if (box.x < previous.x + previous.width and previous.x < box.x + box.width
                    and box.y < previous.y + previous.height and previous.y < box.y + box.height):
                    continue
            last = index
            var label_id = identity + index if identity == 900 or index < 6 else (960000 if horizontal else 970000) + index
            label.paint(scene, label_id, origin, self.axis_color, style)

    def _append_cartesian_axes(self, mut scene: Scene):
        scene.append_line(
            150,
            Point(self.plot_area.x, self.plot_area.y + self.plot_area.height),
            Point(
                self.plot_area.x + self.plot_area.width,
                self.plot_area.y + self.plot_area.height,
            ),
            self.axis_color,
            1.0,
        )
        var categorical = len(self.series) == 1 and len(self.series[0].category_labels) > 0
        var categories_on_y = categorical and self.series[0].categories_on_y
        var ordinal_x = not categorical and (self.x_scale.kind == SCALE_ORDINAL or self.x_scale.kind == SCALE_BAND) and len(self.x_labels) > 0
        var ordinal_y = not categorical and (self.y_scale.kind == SCALE_ORDINAL or self.y_scale.kind == SCALE_BAND) and len(self.y_labels) > 0
        # Preserve the normal six-tick scene once its 48-point boxes fit.
        var compact_pyramid = self._is_population_pyramid() and self.plot_area.width < 5 * 48
        if compact_pyramid:
            self._append_compact_pyramid_ticks(scene)
        var x_layout = AxisLayout()
        var y_layout = AxisLayout()
        var style = self._axis_label_style()
        var narrow_temporal_x = self.bounds.width < 430.0 and self.x_scale.kind == SCALE_TEMPORAL and not ordinal_x
        if (not categorical or categories_on_y) and not compact_pyramid and not ordinal_x:
            if narrow_temporal_x:
                x_layout = linear_layout(
                    self.x_scale, self.plot_area.width, style, True, self._axis_measurements
                )
            elif self._measure_six_ticks(self.x_scale, True):
                x_layout = self._six_tick_layout(self.x_scale, self.plot_area.width, True, style)
        if self._measure_six_ticks(self.y_scale, False):
            if not categories_on_y and not ordinal_y:
                y_layout = self._six_tick_layout(self.y_scale, self.plot_area.height, False, style)
        if (not categorical or categories_on_y) and not compact_pyramid and not ordinal_x:
            var x_tick_count = len(x_layout.labels) if narrow_temporal_x else 6
            var axis_y = self.plot_area.y + self.plot_area.height
            for index in range(x_tick_count):
                if narrow_temporal_x:
                    ref x_label = x_layout.labels[index]
                    var x = self.plot_area.x + Float32(x_label.offset)
                    scene.append_line(
                        160 + index,
                        Point(x, axis_y),
                        Point(x, axis_y + 5.0),
                        self.axis_color,
                        1.0,
                    )
                    if self.label_style or narrow_temporal_x:
                        x_label.paint(scene, 700 + index, Point(self.plot_area.x, axis_y), self.axis_color, style)
                    else:
                        scene.append_text(
                            700 + index,
                            x_label.text,
                            Rect(x - 24, axis_y + 6, 48, 16),
                            self.axis_color,
                        )
                else:
                    var fraction = Float32(index) / 5.0
                    var x = self.plot_area.x + self.plot_area.width * fraction
                    scene.append_line(
                        160 + index,
                        Point(x, axis_y),
                        Point(x, axis_y + 5.0),
                        self.axis_color,
                        1.0,
                    )
                    if len(x_layout.labels):
                        x_layout.labels[index].paint(scene, 700 + index, Point(self.plot_area.x, axis_y), self.axis_color, style)
                    else:
                        scene.append_text(
                            700 + index,
                            self._x_tick_label(index),
                            Rect(x - 24, axis_y + 6, 48, 16),
                            self.axis_color,
                        )
        for index in range(0, 6):
            var fraction = Float32(index) / 5.0
            var horizontal_y = self.plot_area.y + self.plot_area.height * (1.0 - fraction)
            if not categories_on_y and not ordinal_y:
                scene.append_line(
                    180 + index,
                    Point(self.plot_area.x - 5.0, horizontal_y),
                    Point(self.plot_area.x, horizontal_y),
                    self.axis_color,
                    1.0,
                )
                if len(y_layout.labels):
                    y_layout.labels[index].paint(
                        scene, 720 + index, Point(self.plot_area.x, self.plot_area.y), self.axis_color, style
                    )
                else:
                    scene.append_text(720 + index, self._y_tick_label(index),
                        Rect(self.bounds.x + 2, horizontal_y - 8, 42, 16), self.axis_color)
        if categorical:
            self._append_category_axis(scene, self.series[0].category_labels, not categories_on_y, 900)
        if ordinal_x:
            self._append_category_axis(scene, self.x_labels, True, 700)
        if ordinal_y:
            self._append_category_axis(scene, self.y_labels, False, 720)
        scene.append_line(
            151,
            Point(self.plot_area.x, self.plot_area.y),
            Point(self.plot_area.x, self.plot_area.y + self.plot_area.height),
            self.axis_color,
            1.0,
        )

    @no_inline
    def _append_area_paths(self, mut scene: Scene, series_index: Int):
        var area_indices = self.line_indices(self.series[series_index].id)
        var reduced = len(area_indices) < self.series[series_index].count()
        var start = 0
        for offset in range(len(area_indices)):
            var row = area_indices[offset]
            if not self.point_is_renderable(self.series[series_index].points[row]):
                start = offset + 1
                continue
            if offset + 1 < len(area_indices) and self._line_rows_connect(
                series_index, row, area_indices[offset + 1], reduced
            ):
                continue
            # Software fills one closed contour per command. Keep panels
            # separate so no edge or baseline crosses the panel boundary.
            # Missing keys project into the first panel but are still a
            # separate series of vertices. Composite the two fills there
            # instead of treating the overlap as a hole in the named group.
            self._append_area_panel(scene, series_index, area_indices, start, offset + 1)
            start = offset + 1

    @no_inline
    def _append_area_panel(
        self, mut scene: Scene, series_index: Int, indices: List[Int], start: Int, end: Int
    ):
        ref series = self.series[series_index]
        var first = self._screen_point(series.points[indices[start]])
        var last = first
        var baseline = self._zero_baseline(series.points[indices[start]])
        var id = 1200 + series.id
        var clear = Color(0, 0, 0, 0)
        if end - start + 3 <= ScenePath.MAX_EXTENDED_COMMANDS:
            var path = ScenePath(ScenePathStorage.EXTENDED)
            path.move_to(first)
            for index in range(start + 1, end):
                last = self._screen_point(series.points[indices[index]])
                path.line_to(last)
            path.line_to(Point(last.x, baseline))
            path.line_to(Point(first.x, baseline))
            path.close()
            scene.append_typed_path(id, path, series.color, clear, 0)
        else:
            # Preserve the entire vector contour beyond typed capacity.
            # Splitting a folded path would change its even-odd fill.
            var data = String("M ", first.x, " ", first.y)
            for index in range(start + 1, end):
                last = self._screen_point(series.points[indices[index]])
                data += String(" L ", last.x, " ", last.y)
            data += String(
                " L ", last.x, " ", baseline, " L ", first.x, " ", baseline, " Z",
            )
            scene.append_path(id, data, self.plot_area, series.color, clear, 0)
        ref command = scene.commands[len(scene.commands) - 1]
        command.bounds = self.plot_area
        command.set_opacity(series.opacity * series.points[0].opacity)

    def build_scene(self, include_marks: Bool = True, selected_markers: SelectedMarkers = SelectedMarkers(), *, closed_axis_frame: Bool = False, linear_axis_order: LinearAxisOrder = LinearAxisOrder.INTERLEAVED) -> Scene:
        """Build a complete plot scene for any Moxi scene renderer.

        ``include_marks=False`` keeps the plot chrome while leaving the dense
        mark layer to ``build_render_packet``.  This is the composition seam
        used by the Metal fast path; the default remains the complete portable
        scene.
        """
        var scene = Scene()
        if self.bounds.width > 0 and self.bounds.height > 0:
            scene.append_rounded_rect(1, self.bounds, self.background, self.corner_radius)
        # A collapsed data area has no drawable content or valid clip bounds.
        if self.plot_area.width <= 0 or self.plot_area.height <= 0:
            return scene^
        var facet_row_label_in_margin = self.bounds.width < 480.0 and self.facet_count() > 0
        scene.push_clip(2, self.plot_area)
        if self.facet_count() > 0:
            var facet_height = self.plot_area.height / Float32(self.facet_count())
            var facet_column_count = self.facet_column_count()
            if facet_column_count < 1:
                facet_column_count = 1
            var facet_width = self.plot_area.width / Float32(facet_column_count)
            for facet_index in range(self.facet_count()):
                var facet_top = self.plot_area.y + facet_height * Float32(facet_index)
                scene.append_line(
                    60 + facet_index,
                    Point(self.plot_area.x, facet_top),
                    Point(self.plot_area.x + self.plot_area.width, facet_top),
                    self.grid_color,
                    1.0,
                )
                if not facet_row_label_in_margin:
                    scene.append_text(
                        70 + facet_index,
                        self.facet_values[facet_index],
                        Rect(self.plot_area.x + 4.0, facet_top + 2.0, 120.0, 16.0),
                        self.axis_color,
                    )
            for column_index in range(facet_column_count):
                var facet_left = self.plot_area.x + facet_width * Float32(column_index)
                scene.append_line(
                    80 + column_index,
                    Point(facet_left, self.plot_area.y),
                    Point(facet_left, self.plot_area.y + self.plot_area.height),
                    self.grid_color,
                    1.0,
                )
                if self.facet_column_count() > 0:
                    scene.append_text(
                        90 + column_index,
                        self.facet_column_values[column_index],
                        Rect(facet_left + 4.0, self.plot_area.y + 2.0, 120.0, 16.0),
                        self.axis_color,
                    )
        var cartesian = self._uses_cartesian_axes()
        var linear_axes = cartesian and self._uses_linear_axis_style()
        if cartesian and self.show_grid and not linear_axes:
            for index in range(1, 5):
                var fraction = Float32(index) / 5.0
                var x = self.plot_area.x + self.plot_area.width * fraction
                var y = self.plot_area.y + self.plot_area.height * fraction
                scene.append_line(
                    self._grid_line_id(0, index),
                    Point(x, self.plot_area.y),
                    Point(x, self.plot_area.y + self.plot_area.height),
                    self.grid_color,
                    1.0,
                )
                scene.append_line(
                    self._grid_line_id(1, index),
                    Point(self.plot_area.x, y),
                    Point(self.plot_area.x + self.plot_area.width, y),
                    self.grid_color,
                    1.0,
                )
        # Tick labels occupy the margins, outside the data clip.
        scene.pop_clip()
        if facet_row_label_in_margin:
            var facet_height = self.plot_area.height / Float32(self.facet_count())
            var label_width = self.plot_area.x - self.bounds.x - 8.0
            if label_width < 36.0:
                label_width = 36.0
            var facet_style = self._axis_label_style()
            facet_style.align = TEXT_ALIGN_START
            for facet_index in range(self.facet_count()):
                var facet_top = self.plot_area.y + facet_height * Float32(facet_index)
                var label_y = facet_top + facet_height * 0.5 - 8.0
                scene.append_text_styled(
                    70 + facet_index,
                    self.facet_values[facet_index],
                    Rect(self.bounds.x + 4.0, label_y, label_width, 16.0),
                    self.axis_color,
                    facet_style,
                )
        if linear_axes:
            var area = self.plot_area
            var top_left = Point(area.x + 0.5, area.y + 0.5)
            var top_right = Point(top_left.x + area.width, top_left.y)
            var bottom_left = Point(top_left.x, top_left.y + area.height)
            var bottom_right = Point(top_right.x, bottom_left.y)
            if closed_axis_frame:
                var path = ScenePath()
                path.move_to(top_left)
                path.line_to(top_right)
                path.line_to(bottom_right)
                path.line_to(bottom_left)
                path.close()
                scene.append_typed_path(932000, path, Color(0, 0, 0, 0), self.grid_color, 1)
            else:
                # AppKit canvas supports the four line primitives.
                scene.append_line(932000, Point(top_left.x - 0.5, top_left.y), Point(top_right.x + 0.5, top_right.y), self.grid_color, 1)
                scene.append_line(932001, Point(top_right.x, top_right.y + 0.5), Point(bottom_right.x, bottom_right.y - 0.5), self.grid_color, 1)
                scene.append_line(932002, Point(bottom_left.x - 0.5, bottom_left.y), Point(bottom_right.x + 0.5, bottom_right.y), self.grid_color, 1)
                scene.append_line(932003, Point(top_left.x, top_left.y + 0.5), Point(bottom_left.x, bottom_left.y - 0.5), self.grid_color, 1)
            if self.show_grid:
                append_linear_grid(scene, area, self.x_scale, True, self.grid_color)
                append_linear_grid(scene, area, self.y_scale, False, self.grid_color)
            var labels = self._axis_label_style()
            append_linear_axis(scene, area, self.x_scale, True, self.linear_axis_rule.value(), self.axis_color, labels, self._axis_measurements, order=linear_axis_order)
            scene.append_line(150, bottom_left, Point(top_right.x, bottom_left.y), self.linear_axis_rule.value(), 1)
            append_linear_axis(scene, area, self.y_scale, False, self.linear_axis_rule.value(), self.axis_color, labels, self._axis_measurements, order=linear_axis_order)
            scene.append_line(151, bottom_left, top_left, self.linear_axis_rule.value(), 1)
        elif cartesian:
            self._append_cartesian_axes(scene)

        scene.push_clip(3, self.bounds if self._fits_scatter_symbols() else self.plot_area)
        for series_index in range(len(self.series)):
            if not include_marks:
                continue
            if (
                not self.series[series_index].visible
                or self.series[series_index].count() == 0
            ):
                continue
            if (
                self.series[series_index].kind == PLOT_BAR
                or self.series[series_index].kind == PLOT_COLUMN
                or self.series[series_index].kind == PLOT_HISTOGRAM
            ):
                var default_bar_width = self.plot_area.width / Float32(
                    self.series[series_index].count() * 2
                )
                if default_bar_width < 2.0:
                    default_bar_width = 2.0
                for point_index in range(self.series[series_index].count()):
                    var source_point = self.series[series_index].points[point_index]
                    if not self.point_is_renderable(source_point):
                        continue
                    var point = self._screen_point(source_point)
                    var point_color = self.series[series_index].color
                    if source_point.has_color:
                        point_color = source_point.color
                    var bar_width = default_bar_width
                    var bar_left = point.x - bar_width * 0.5
                    if source_point.has_x2:
                        var extent_point = source_point
                        extent_point.x = source_point.x2
                        var extent = self._screen_point(extent_point)
                        bar_left = point.x if point.x < extent.x else extent.x
                        bar_width = point.x - extent.x
                        if bar_width < 0.0:
                            bar_width = -bar_width
                        if bar_width < 1.0:
                            bar_width = 1.0
                    var baseline = self._zero_baseline(source_point)
                    var top = point.y if point.y < baseline else baseline
                    var bottom = point.y if point.y > baseline else baseline
                    scene.append_rect(
                        1000 + self.series[series_index].id * 100 + point_index,
                        Rect(bar_left, top, bar_width, bottom - top),
                        point_color,
                    )
                    var bar_command = scene.commands[len(scene.commands) - 1]
                    bar_command.set_opacity(self.series[series_index].opacity * source_point.opacity)
                    scene.commands[len(scene.commands) - 1] = bar_command
            elif self.series[series_index].kind == PLOT_RULE:
                var point = self.series[series_index].points[0]
                if self.y_scale.kind == SCALE_LOG and point.y <= 0.0:
                    continue
                var screen = self._screen_point(point)
                var rule_color = self.series[series_index].color
                if point.has_color:
                    rule_color = point.color
                scene.append_line(
                    1100 + self.series[series_index].id,
                    Point(self.plot_area.x, screen.y),
                    Point(self.plot_area.x + self.plot_area.width, screen.y),
                    rule_color,
                    self.series[series_index].line_width,
                )
                var rule_command = scene.commands[len(scene.commands) - 1]
                rule_command.set_opacity(self.series[series_index].opacity * point.opacity)
                scene.commands[len(scene.commands) - 1] = rule_command
            elif self.series[series_index].kind == PLOT_AREA or self.series[series_index].kind == PLOT_BAND:
                self._append_area_paths(scene, series_index)
            elif self.series[series_index].kind == PLOT_BOX:
                for point_index in range(self.series[series_index].count()):
                    var source_point = self.series[series_index].points[point_index]
                    if not source_point.has_statistics:
                        continue
                    var point = self._screen_point(source_point)
                    var q3_point = source_point
                    q3_point.y = source_point.y2
                    var q3 = self._screen_point(q3_point)
                    var low_point = source_point
                    low_point.y = source_point.stat_low
                    var low = self._screen_point(low_point)
                    var high_point = source_point
                    high_point.y = source_point.stat_high
                    var high = self._screen_point(high_point)
                    var median_point = source_point
                    median_point.y = source_point.stat_median
                    var median = self._screen_point(median_point)
                    var point_color = self.series[series_index].color
                    if source_point.has_color:
                        point_color = source_point.color
                    var box_width = source_point.size
                    if box_width == 6.0:
                        box_width = 18.0
                    var left = point.x - box_width * 0.5
                    var top = point.y if point.y < q3.y else q3.y
                    var height = point.y - q3.y
                    if height < 0.0:
                        height = -height
                    scene.append_rect(
                        1250 + self.series[series_index].id * 100 + point_index,
                        Rect(left, top, box_width, height),
                        point_color,
                    )
                    var box_command = scene.commands[len(scene.commands) - 1]
                    box_command.set_opacity(self.series[series_index].opacity * source_point.opacity)
                    scene.commands[len(scene.commands) - 1] = box_command
                    scene.append_line(
                        1260 + self.series[series_index].id * 100 + point_index,
                        Point(left, median.y),
                        Point(left + box_width, median.y),
                        self.axis_color,
                        self.series[series_index].line_width,
                    )
                    scene.append_line(
                        1270 + self.series[series_index].id * 100 + point_index,
                        Point(point.x, low.y),
                        Point(point.x, high.y),
                        point_color,
                        self.series[series_index].line_width,
                    )
                    scene.append_line(
                        1280 + self.series[series_index].id * 100 + point_index,
                        Point(left + box_width * 0.2, low.y),
                        Point(left + box_width * 0.8, low.y),
                        point_color,
                        self.series[series_index].line_width,
                    )
                    scene.append_line(
                        1290 + self.series[series_index].id * 100 + point_index,
                        Point(left + box_width * 0.2, high.y),
                        Point(left + box_width * 0.8, high.y),
                        point_color,
                        self.series[series_index].line_width,
                    )
            elif self.series[series_index].kind == PLOT_ERROR_BAR or self.series[series_index].kind == PLOT_INTERVAL:
                for point_index in range(self.series[series_index].count()):
                    var source_point = self.series[series_index].points[point_index]
                    var point = self._screen_point(source_point)
                    var end_point = source_point
                    if source_point.has_y2:
                        end_point.y = source_point.y2
                    var end_screen = self._screen_point(end_point)
                    var point_color = self.series[series_index].color
                    if source_point.has_color:
                        point_color = source_point.color
                    var error = self.series[series_index].marker_size * 1.5
                    var lower = point.y - error
                    var upper = point.y + error
                    if source_point.has_y2:
                        lower = point.y if point.y < end_screen.y else end_screen.y
                        upper = point.y if point.y > end_screen.y else end_screen.y
                    scene.append_line(
                        1300 + self.series[series_index].id * 100 + point_index,
                        Point(point.x, lower),
                        Point(point.x, upper),
                        point_color,
                        self.series[series_index].line_width,
                    )
                    var error_command = scene.commands[len(scene.commands) - 1]
                    error_command.set_opacity(self.series[series_index].opacity * source_point.opacity)
                    scene.commands[len(scene.commands) - 1] = error_command
            else:
                var line_indices = List[Int]()
                if (
                    self.series[series_index].kind == PLOT_LINE
                    or self.series[series_index].kind == PLOT_STEP
                    or self.series[series_index].kind == PLOT_DENSITY
                    or self.series[series_index].kind == PLOT_ECDF
                    or self.series[series_index].kind == PLOT_REGRESSION
                ):
                    line_indices = self.line_indices(self.series[series_index].id)
                elif (self.series[series_index].kind == PLOT_SCATTER or self.series[series_index].kind == PLOT_DOT or self.series[series_index].kind == PLOT_BUBBLE):
                    line_indices = self._scene_scatter_indices(series_index, selected_markers)
                else:
                    for index in range(self.series[series_index].count()):
                        line_indices.append(index)
                for rendered_index in range(len(line_indices)):
                    var point_index = line_indices[rendered_index]
                    var point = self._screen_point(
                        self.series[series_index].points[point_index]
                    )
                    var source_point = self.series[series_index].points[point_index]
                    var point_color = self.series[series_index].color
                    if source_point.has_color:
                        point_color = source_point.color
                    var point_size = self.series[series_index].point_size(point_index)
                    if source_point.glyph.value != PlotGlyphKind.ROW.value and self.series[series_index].kind == PLOT_PUNCHCARD:
                        point_size = source_point.size
                    var point_opacity = self.series[series_index].opacity * source_point.opacity
                    if source_point.glyph.value != PlotGlyphKind.ROW.value:
                        if source_point.glyph.value == PlotGlyphKind.POINT.value and point_size<=0: continue
                        var endpoint = source_point
                        endpoint.x = source_point.x2
                        endpoint.y = source_point.y2
                        var end = self._screen_point(endpoint)
                        var identity = 500000 + series_index * 100000 + point_index
                        if source_point.interactive and self._gauge_uses_accent(point_color):
                            var accent = self.series[0].color
                            if source_point.glyph.value == PlotGlyphKind.SEGMENT.value:
                                # A thin ink edge separates matching bands.
                                scene.append_line(700000, point, end, point_color, self.series[0].line_width + 2)
                                scene.commands[len(scene.commands) - 1].set_opacity(point_opacity * accent.alpha)
                            point_color = accent
                        if source_point.glyph.value == PlotGlyphKind.POLYLINE.value:
                            var path = ScenePath(ScenePathStorage.EXTENDED)
                            for j in range(len(source_point.vertices)):
                                var v = source_point.vertices[j]
                                var projected = self._screen_point(PlotPoint(v.x,v.y))
                                if path.command_count == ScenePath.MAX_EXTENDED_COMMANDS:
                                    scene.append_typed_path(identity,path,Color(0,0,0,0),point_color,source_point.stroke_width)
                                    scene.commands[len(scene.commands)-1].set_opacity(point_opacity)
                                    path = ScenePath(ScenePathStorage.EXTENDED)
                                    var previous = source_point.vertices[j-1]
                                    path.move_to(self._screen_point(PlotPoint(previous.x,previous.y)))
                                if j == 0: path.move_to(projected)
                                else: path.line_to(projected)
                            scene.append_typed_path(identity,path,Color(0,0,0,0),point_color,source_point.stroke_width)
                        elif source_point.glyph.value == PlotGlyphKind.POLYGON.value:
                            var vertices = List[Point]()
                            for vertex in source_point.vertices:
                                vertices.append(self._screen_point(PlotPoint(vertex.x,vertex.y)))
                            # Sample the ring and its track at the same pixel
                            # centers used by the reference polygon renderer.
                            _append_polygon(
                                scene, identity, vertices, point_color, point_opacity,
                                self.series[series_index].kind == PLOT_RADIALBAR,
                            )
                            continue
                        elif source_point.glyph.value == PlotGlyphKind.RECT.value:
                            if source_point.empty_share:
                                continue
                            var width = abs(end.x-point.x)
                            var height = abs(end.y-point.y)
                            if (self.series[series_index].kind == PLOT_MARIMEKKO
                                or self.series[series_index].kind == PLOT_TREEMAP):
                                # Preserve the exact extents of adjoining cells.
                                if width <= 0 or height <= 0: continue
                            else:
                                width = max(Float32(1), width)
                                height = max(Float32(1), height)
                            scene.append_rect(identity, Rect(min(point.x, end.x), min(point.y, end.y), width, height), point_color)
                        elif source_point.glyph.value == PlotGlyphKind.TRIANGLE.value:
                            endpoint.x = source_point.x3
                            endpoint.y = source_point.y3
                            var third = self._screen_point(endpoint)
                            var path = ScenePath()
                            path.move_to(point)
                            path.line_to(end)
                            path.line_to(third)
                            path.close()
                            scene.append_typed_path(identity,path,point_color,Color(0,0,0,0),0)
                        elif source_point.glyph.value == PlotGlyphKind.SEGMENT.value:
                            if not self._uses_catalog_trace_labels() and (source_point.part == "dimension" or source_point.part == "stage" or source_point.part == "rank"):
                                scene.append_text(identity, source_point.text, Rect(min(point.x+2,self.plot_area.x+self.plot_area.width-24),max(self.plot_area.y,point.y-20),80,16),Color(0.85,0.87,0.9,1))
                            scene.append_line(identity, point, end, point_color, source_point.stroke_width if source_point.stroke_width>0 else self.series[series_index].line_width)
                        else:
                            if not self._uses_catalog_trace_labels() and source_point.part == "arc-node":
                                scene.append_text(identity, source_point.text, Rect(min(point.x+2,self.plot_area.x+self.plot_area.width-24),point.y-20,80,16),Color(0.85,0.87,0.9,1))
                            scene.append_rounded_rect(identity, Rect(point.x-point_size*0.5, point.y-point_size*0.5, point_size, point_size), point_color, point_size*0.5)
                        var command = scene.commands[len(scene.commands)-1]
                        command.set_opacity(point_opacity)
                        scene.commands[len(scene.commands)-1] = command
                        continue
                    if self.series[series_index].kind == PLOT_SCATTER or self.series[series_index].kind == PLOT_DOT or self.series[series_index].kind == PLOT_BUBBLE:
                        if (series_index, point_index) in selected_markers:
                            point_size = self.selection_diameter
                            point_color = self.interaction_colors.selection
                        scene.append_rounded_rect(
                            2000 + self.series[series_index].id * 100 + point_index,
                            Rect(
                                point.x - point_size * 0.5,
                                point.y - point_size * 0.5,
                                point_size,
                                point_size,
                            ),
                            point_color,
                            point_size * 0.5,
                        )
                        var marker_command = scene.commands[len(scene.commands) - 1]
                        marker_command.set_opacity(point_opacity)
                        scene.commands[len(scene.commands) - 1] = marker_command
                    elif (
                        self.series[series_index].kind == PLOT_RECT
                        or self.series[series_index].kind == PLOT_HEATMAP
                        or self.series[series_index].kind == PLOT_HEXBIN
                    ):
                        var half_size = point_size * 0.5
                        var rect_end = source_point
                        if source_point.has_x2:
                            rect_end.x = source_point.x2
                        if source_point.has_y2:
                            rect_end.y = source_point.y2
                        var rect_end_screen = self._screen_point(rect_end)
                        var rect_left = point.x if point.x < rect_end_screen.x else rect_end_screen.x
                        var rect_top = point.y if point.y < rect_end_screen.y else rect_end_screen.y
                        var rect_width = point.x - rect_end_screen.x
                        if rect_width < 0.0:
                            rect_width = -rect_width
                        var rect_height = point.y - rect_end_screen.y
                        if rect_height < 0.0:
                            rect_height = -rect_height
                        if not source_point.has_x2:
                            rect_left = point.x - half_size
                            rect_width = point_size
                        if not source_point.has_y2:
                            rect_top = point.y - half_size
                            rect_height = point_size
                        if (
                            (self.series[series_index].kind == PLOT_HEATMAP
                            or self.series[series_index].kind == PLOT_HEXBIN)
                            and source_point.size <= 0.0
                        ):
                            continue
                        scene.append_rect(
                            2100 + self.series[series_index].id * 100 + point_index,
                            Rect(rect_left, rect_top, rect_width, rect_height),
                            point_color,
                        )
                        var rect_command = scene.commands[len(scene.commands) - 1]
                        rect_command.set_opacity(point_opacity)
                        scene.commands[len(scene.commands) - 1] = rect_command
                    elif self.series[series_index].kind == PLOT_TEXT:
                        if not self.point_is_renderable(source_point):
                            continue
                        scene.append_text(
                            2200 + self.series[series_index].id * 100 + point_index,
                            source_point.text if source_point.text.count_codepoints() > 0 else self.series[series_index].label,
                            Rect(point.x, point.y, 120.0, 18.0),
                            point_color,
                        )
                        var text_command = scene.commands[len(scene.commands) - 1]
                        text_command.set_opacity(point_opacity)
                        scene.commands[len(scene.commands) - 1] = text_command
                    elif self.series[series_index].kind == PLOT_TICK:
                        if not self.point_is_renderable(source_point):
                            continue
                        scene.append_line(
                            2300 + self.series[series_index].id * 100 + point_index,
                            Point(point.x, point.y - point_size),
                            Point(point.x, point.y + point_size),
                            point_color,
                            self.series[series_index].line_width,
                        )
                        var tick_command = scene.commands[len(scene.commands) - 1]
                        tick_command.set_opacity(point_opacity)
                        scene.commands[len(scene.commands) - 1] = tick_command
                    elif (
                        self.series[series_index].kind >= PLOT_CATALOG_FIRST
                        and self.series[series_index].kind <= PLOT_CATALOG_LAST
                    ):
                        # Catalog marks share the row-oriented data boundary
                        # with the core marks.  Promote the interval families
                        # to their native Scene primitives while retaining a
                        # compact anchor for the remaining catalog layouts.
                        var catalog_id = 2400 + self.series[series_index].id * 100 + point_index
                        if self.series[series_index].kind == PLOT_LOLLIPOP:
                            var baseline = self.y_scale.map(0.0)
                            scene.append_line(
                                catalog_id,
                                Point(point.x, baseline),
                                point,
                                point_color,
                                self.series[series_index].line_width,
                            )
                            var stem_command = scene.commands[len(scene.commands) - 1]
                            stem_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = stem_command
                            scene.append_rounded_rect(
                                catalog_id + 1,
                                Rect(
                                    point.x - point_size * 0.5,
                                    point.y - point_size * 0.5,
                                    point_size,
                                    point_size,
                                ),
                                point_color,
                                point_size * 0.5,
                            )
                            var lollipop_command = scene.commands[len(scene.commands) - 1]
                            lollipop_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = lollipop_command
                        elif self.series[series_index].kind == PLOT_CANDLESTICK and source_point.has_y2:
                            var open_point = source_point
                            open_point.y = source_point.y2
                            var open_screen = self._screen_point(open_point)
                            var low_screen = open_screen
                            var high_screen = point
                            if source_point.has_statistics:
                                var low_point = source_point
                                low_point.y = source_point.stat_low
                                low_screen = self._screen_point(low_point)
                                var high_point = source_point
                                high_point.y = source_point.stat_high
                                high_screen = self._screen_point(high_point)
                            var wick_top = low_screen.y if low_screen.y < high_screen.y else high_screen.y
                            var wick_bottom = low_screen.y if low_screen.y > high_screen.y else high_screen.y
                            scene.append_line(
                                catalog_id,
                                Point(point.x, wick_top),
                                Point(point.x, wick_bottom),
                                point_color,
                                self.series[series_index].line_width,
                            )
                            var wick_command = scene.commands[len(scene.commands) - 1]
                            wick_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = wick_command
                            var body_top = point.y if point.y < open_screen.y else open_screen.y
                            var body_bottom = point.y if point.y > open_screen.y else open_screen.y
                            var body_height = body_bottom - body_top
                            if body_height < 1.0:
                                body_height = 1.0
                            scene.append_rect(
                                catalog_id + 1,
                                Rect(point.x - point_size * 0.5, body_top, point_size, body_height),
                                point_color,
                            )
                            var body_command = scene.commands[len(scene.commands) - 1]
                            body_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = body_command
                        elif (
                            self.series[series_index].kind == PLOT_GROUPED_BAR
                            or self.series[series_index].kind == PLOT_STACKED_BAR
                            or self.series[series_index].kind == PLOT_WATERFALL
                            or self.series[series_index].kind == PLOT_BULLET
                            or self.series[series_index].kind == PLOT_POPULATION_PYRAMID
                            or self.series[series_index].kind == PLOT_MARIMEKKO
                            or self.series[series_index].kind == PLOT_FUNNEL
                            or self.series[series_index].kind == PLOT_SUNBURST
                            or self.series[series_index].kind == PLOT_TREEMAP
                            or self.series[series_index].kind == PLOT_CALENDAR_HEATMAP
                        ):
                            var catalog_end = source_point
                            if source_point.has_x2:
                                catalog_end.x = source_point.x2
                            if source_point.has_y2:
                                catalog_end.y = source_point.y2
                            var end_screen = self._screen_point(catalog_end)
                            var baseline = self.y_scale.map(0.0)
                            var left = point.x - point_size * 0.5
                            var top = point.y if point.y < baseline else baseline
                            var width = point_size
                            var height = point.y - baseline
                            if height < 0.0:
                                height = -height
                            if source_point.has_x2:
                                left = point.x if point.x < end_screen.x else end_screen.x
                                width = point.x - end_screen.x
                                if width < 0.0:
                                    width = -width
                            if source_point.has_y2:
                                top = point.y if point.y < end_screen.y else end_screen.y
                                height = point.y - end_screen.y
                                if height < 0.0:
                                    height = -height
                            if width < 1.0:
                                width = 1.0
                            if height < 1.0:
                                height = 1.0
                            scene.append_rect(
                                catalog_id,
                                Rect(left, top, width, height),
                                point_color,
                            )
                            var catalog_rect_command = scene.commands[len(scene.commands) - 1]
                            catalog_rect_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = catalog_rect_command
                        elif (
                            self.series[series_index].kind == PLOT_GANTT
                            or self.series[series_index].kind == PLOT_SPAN_CHART
                        ) and (source_point.has_x2 or source_point.has_y2):
                            var catalog_end = source_point
                            if source_point.has_x2:
                                catalog_end.x = source_point.x2
                            if source_point.has_y2:
                                catalog_end.y = source_point.y2
                            var end_screen = self._screen_point(catalog_end)
                            var left = point.x if point.x < end_screen.x else end_screen.x
                            var top = point.y if point.y < end_screen.y else end_screen.y
                            var width = point.x - end_screen.x
                            if width < 0.0:
                                width = -width
                            var height = point.y - end_screen.y
                            if height < 0.0:
                                height = -height
                            if not source_point.has_x2:
                                left = point.x - point_size * 0.5
                                width = point_size
                            if not source_point.has_y2:
                                top = point.y - point_size * 0.5
                                height = point_size
                            if width < 1.0:
                                width = 1.0
                            if height < 1.0:
                                height = 1.0
                            scene.append_rect(
                                catalog_id,
                                Rect(left, top, width, height),
                                point_color,
                            )
                            var span_command = scene.commands[len(scene.commands) - 1]
                            span_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = span_command
                        elif (
                            self.series[series_index].kind == PLOT_GRAPH
                            or self.series[series_index].kind == PLOT_SANKEY
                            or self.series[series_index].kind == PLOT_ARC_DIAGRAM
                            or self.series[series_index].kind == PLOT_CHORD
                            or self.series[series_index].kind == PLOT_BARBS
                            or self.series[series_index].kind == PLOT_EFFECT_SCATTER
                        ) and (source_point.has_x2 or source_point.has_y2):
                            var catalog_end = source_point
                            if source_point.has_x2:
                                catalog_end.x = source_point.x2
                            if source_point.has_y2:
                                catalog_end.y = source_point.y2
                            scene.append_line(
                                catalog_id,
                                point,
                                self._screen_point(catalog_end),
                                point_color,
                                self.series[series_index].line_width,
                            )
                            var edge_command = scene.commands[len(scene.commands) - 1]
                            edge_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = edge_command
                        else:
                            if self.series[series_index].kind == PLOT_EFFECT_SCATTER:
                                var radius = point_size * 1.1
                                var tint: Float32 = 90.0 / 255.0
                                var halo = Color(
                                    1.0 - (1.0 - point_color.red) * tint,
                                    1.0 - (1.0 - point_color.green) * tint,
                                    1.0 - (1.0 - point_color.blue) * tint,
                                    point_color.alpha,
                                )
                                scene.append_rounded_rect(
                                    -catalog_id, Rect(point.x - radius, point.y - radius, radius * 2, radius * 2),
                                    halo, radius,
                                )
                                scene.commands[len(scene.commands) - 1].set_opacity(point_opacity)
                            scene.append_rounded_rect(
                                catalog_id,
                                Rect(
                                    point.x - point_size * 0.5,
                                    point.y - point_size * 0.5,
                                    point_size,
                                    point_size,
                                ),
                                point_color,
                                point_size * 0.5,
                            )
                            var catalog_command = scene.commands[len(scene.commands) - 1]
                            catalog_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = catalog_command
                    if (
                        (
                            self.series[series_index].kind == PLOT_LINE
                            or self.series[series_index].kind == PLOT_STEP
                            or self.series[series_index].kind == PLOT_DENSITY
                            or self.series[series_index].kind == PLOT_ECDF
                            or self.series[series_index].kind == PLOT_REGRESSION
                        )
                        and rendered_index > 0
                        and self._line_rows_connect(
                            series_index, line_indices[rendered_index - 1], point_index,
                            len(line_indices) < self.series[series_index].count(),
                        )
                    ):
                        var previous_index = line_indices[rendered_index - 1]
                        var previous = self._screen_point(
                            self.series[series_index].points[previous_index]
                        )
                        if (
                            self.series[series_index].kind == PLOT_STEP
                            or self.series[series_index].kind == PLOT_ECDF
                        ):
                            scene.append_line(
                                3000 + self.series[series_index].id * 200 + point_index * 2,
                                previous,
                                Point(point.x, previous.y),
                                point_color,
                                self.series[series_index].line_width,
                            )
                            var horizontal_command = scene.commands[len(scene.commands) - 1]
                            horizontal_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = horizontal_command
                            scene.append_line(
                                3001 + self.series[series_index].id * 200 + point_index * 2,
                                Point(point.x, previous.y),
                                point,
                                point_color,
                                self.series[series_index].line_width,
                            )
                            var vertical_command = scene.commands[len(scene.commands) - 1]
                            vertical_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = vertical_command
                        else:
                            scene.append_line(
                                3000 + self.series[series_index].id * 100 + point_index,
                                previous,
                                point,
                                point_color,
                                self.series[series_index].line_width,
                            )
                            var line_command = scene.commands[len(scene.commands) - 1]
                            line_command.set_opacity(point_opacity)
                            scene.commands[len(scene.commands) - 1] = line_command
        scene.pop_clip()
        self._append_catalog_trace_labels(scene)

        if len(self.series) == 1 and self.series[0].visible and self.series[0].kind == PLOT_RADAR:
            self._append_radar_labels(scene)
        elif len(self.series) == 1 and self.series[0].visible:
            var occupied = List[Rect]()
            var label_order = List[Int]()
            var label_scene = Scene()
            var label_starts = List[Int]()
            var label_ends = List[Int]()
            if self.series[0].kind == PLOT_SANKEY and self.series[0].has_layout_domain:
                # Wave C appends its node rectangles in layout-label order.
                # Larger nodes claim scarce label space before tiny flows;
                # pixel-height ties and original indices preserve command identities.
                var node_start = len(self.series[0].points) - len(self.series[0].layout_labels)
                for i in range(len(self.series[0].layout_labels)):
                    label_order.append(i)
                    label_starts.append(0)
                    label_ends.append(0)
                for rank in range(1, len(label_order)):
                    var index = label_order[rank]
                    var node = self.series[0].points[node_start + index]
                    var span = round((node.y2 - node.y) * self.plot_area.height)
                    var position = rank
                    while position > 0:
                        var prior = self.series[0].points[node_start + label_order[position - 1]]
                        if round((prior.y2 - prior.y) * self.plot_area.height) >= span:
                            break
                        label_order[position] = label_order[position - 1]
                        position -= 1
                    label_order[position] = index
            for rank in range(len(self.series[0].layout_labels)):
                var i = label_order[rank] if len(label_order) > 0 else rank
                var label = self.series[0].layout_labels[i]
                var anchor = self._screen_point(PlotPoint(label.x,label.y))
                if self.series[0].kind == PLOT_GAUGE:
                    self._append_gauge_value(scene, 710000+i, label.text, anchor)
                    continue
                var bounds = Rect(anchor.x + label.dx, anchor.y + label.dy - 12, 0, 12)
                var align = TEXT_ALIGN_END if label.align_end else TEXT_ALIGN_START
                if self.series[0].kind == PLOT_CALENDAR_HEATMAP or self.series[0].kind == PLOT_SANKEY:
                    if len(label_order) > 0:
                        label_starts[i] = len(label_scene.commands)
                        self._append_flow_calendar_label(label_scene, occupied, 710000+i, label.text, bounds, align)
                        label_ends[i] = len(label_scene.commands)
                    else:
                        self._append_flow_calendar_label(scene, occupied, 710000+i, label.text, bounds, align)
                else:
                    scene.append_text_styled(
                        710000+i, label.text, bounds, self.axis_color, SceneTextStyle("DejaVu Sans", 12, align=align),
                    )
            # Priority controls admission only. Retain source label/backing order.
            for i in range(len(label_order)):
                for command_index in range(label_starts[i], label_ends[i]):
                    scene.append(label_scene.commands[command_index])

        for annotation_index in range(len(self.annotation_ids)):
            var annotation_position = Point(
                self.annotation_x[annotation_index],
                self.annotation_y[annotation_index],
            )
            if self.annotation_data_space[annotation_index]:
                annotation_position = Point(
                    self.x_scale.map(self.annotation_x[annotation_index]),
                    self.y_scale.map(self.annotation_y[annotation_index]),
                )
            scene.append_text(
                8000 + self.annotation_ids[annotation_index],
                self.annotation_texts[annotation_index],
                Rect(annotation_position.x, annotation_position.y, 180.0, 18.0),
                self.axis_color,
            )

        if self.title.count_codepoints() > 0:
            var title_width = self.bounds.width - 24
            if self._is_population_pyramid() and not self.title_style and measure_axis_line(self.title, SceneTextStyle(LABEL_FONT, 11)).advance > title_width:
                # Two portable text rows fit above the unchanged data area.
                # Only the scene is abbreviated; title/semantics retain it all.
                var capacity = max(0, Int(title_width / 7))
                if capacity > 0:
                    var split = capacity
                    for index in range(1, capacity + 1):
                        if self.title[codepoint=index] == " ":
                            split = index
                    var second = split + (1 if self.title[codepoint=split] == " " else 0)
                    scene.append_text_styled(400, String(self.title[codepoint=0:split]), Rect(self.bounds.x + 12, self.bounds.y + 4, title_width, 9), self.axis_color, SceneTextStyle(LABEL_FONT, 11))
                    scene.append_text_styled(401, _label_text(String(self.title[codepoint=second:]), title_width), Rect(self.bounds.x + 12, self.bounds.y + 16, title_width, 9), self.axis_color, SceneTextStyle(LABEL_FONT, 11))
            elif self.title_style and self.title_style.value().align == TEXT_ALIGN_CENTER:
                var style = self.title_style.value()
                var line = self._title_measurements.line(self.title, style)
                scene.append_text_styled(400, self.title, Rect(self.plot_area.x + self.plot_area.width / 2,
                    self.bounds.y + 5, title_width, ceil(max(line.cap_height, line.above))), self.axis_color, style)
            else:
                _append_plot_text(
                    scene,
                    400,
                    self.title,
                    Rect(self.bounds.x + 12.0, self.bounds.y + 4.0, title_width, 20.0),
                    self.axis_color,
                    self.title_style,
                )
        if self.show_legend:
            var legend_x = self.bounds.x + 56.0
            var legend_y = self.bounds.y + self.bounds.height - 24.0
            for series_index in range(len(self.series)):
                if not self.series[series_index].visible:
                    continue
                if len(self.series) == 1 and self.series[0].kind == PLOT_RADAR and self.series[0].has_layout_domain:
                    self._append_radar_legend(scene, legend_y)
                    continue
                if len(self.series) == 1 and self.series[0].kind == PLOT_FUNNEL and self.series[0].has_layout_domain:
                    self._append_funnel_legend(scene, legend_y)
                    continue
                if len(self.series[series_index].category_labels) > 0:
                    var entries = len(self.series[series_index].legend_labels)
                    var legend_left = self.plot_area.x
                    var legend_width = self.plot_area.width
                    if self._is_population_pyramid() and self.plot_area.width < 5 * 48:
                        legend_left = self.bounds.x + 12
                        legend_width = self.bounds.width - 24
                    var slot = legend_width / Float32(max(1, entries))
                    if self.plot_area.width <= 0 or legend_y < self.plot_area.y + self.plot_area.height + 18:
                        continue
                    for i in range(entries):
                        var label = _label_text(self.series[series_index].legend_labels[i], slot - 18)
                        if label != "":
                            var x = legend_left + Float32(i) * slot
                            scene.append_rect(500 + i, Rect(x, legend_y, 9, 9), self.series[series_index].legend_colors[i])
                            scene.append_text_styled(600 + i, label, Rect(x + 13, legend_y, slot - 13, 9), self.axis_color, SceneTextStyle(LABEL_FONT, 11))
                    continue
                scene.append_line(
                    500 + self.series[series_index].id,
                    Point(legend_x, legend_y + 7.0),
                    Point(legend_x + 14.0, legend_y + 7.0),
                    self.series[series_index].color,
                    self.series[series_index].line_width,
                )
                _append_plot_text(
                    scene,
                    600 + self.series[series_index].id,
                    self.series[series_index].label,
                    Rect(legend_x + 18.0, legend_y, 100.0, 18.0),
                    self.axis_color,
                    self.label_style,
                )
                legend_x += 128.0
        return scene^

    def has_specialized_layout(self) -> Bool:
        for index in range(len(self.series)):
            if self.series[index].has_layout_domain:
                return True
        return False

    def hit_test(self, point: Point, tolerance: Float32 = 8.0) -> PlotHit:
        """Find the nearest data point within a screen-space tolerance."""
        var result = PlotHit()
        var limit = tolerance if tolerance > 0.0 else 0.0
        var limit_squared = limit * limit
        var best = limit_squared
        for series_index in range(len(self.series)):
            if not self.series[series_index].visible:
                continue
            var bullet = self.series[series_index].kind == PLOT_BULLET and self.series[series_index].has_layout_domain
            for point_index in range(self.series[series_index].count()):
                if not self.point_is_renderable(self.series[series_index].points[point_index]):
                    continue
                var source = self.series[series_index].points[point_index]
                if not source.interactive:
                    continue
                if not self.source_style_allows_hit(series_index, point_index):
                    continue
                var screen = self._screen_point(
                    self.series[series_index].points[point_index]
                )
                var dx = point.x - screen.x
                var dy = point.y - screen.y
                var distance = dx * dx + dy * dy
                if source.glyph.value != PlotGlyphKind.ROW.value:
                    var endpoint = source
                    endpoint.x = source.x2
                    endpoint.y = source.y2
                    var end = self._screen_point(endpoint)
                    if source.glyph.value == PlotGlyphKind.POLYGON.value or source.glyph.value == PlotGlyphKind.POLYLINE.value:
                        var closed = source.glyph.value == PlotGlyphKind.POLYGON.value
                        var inside = False
                        distance = Float32(1e30)
                        for j in range(len(source.vertices) if closed else len(source.vertices)-1):
                            var a = PlotPoint(source.vertices[j].x,source.vertices[j].y)
                            var b = PlotPoint(source.vertices[(j+1)%len(source.vertices)].x,source.vertices[(j+1)%len(source.vertices)].y)
                            var pa = self._screen_point(a)
                            var pb = self._screen_point(b)
                            if (pa.y > point.y) != (pb.y > point.y):
                                if point.x < (pb.x-pa.x)*(point.y-pa.y)/(pb.y-pa.y)+pa.x:
                                    inside = not inside
                            var vx = pb.x-pa.x
                            var vy = pb.y-pa.y
                            var denom = vx*vx+vy*vy
                            var t = Float32(0.0)
                            if denom > 0.0:
                                t = max(Float32(0.0), min(Float32(1.0), ((point.x-pa.x)*vx+(point.y-pa.y)*vy)/denom))
                            distance = min(distance, (pa.x+t*vx-point.x)**2+(pa.y+t*vy-point.y)**2)
                        if closed and inside:
                            distance = 0.0
                    elif source.glyph.value == PlotGlyphKind.RECT.value or (
                        bullet and source.glyph.value == PlotGlyphKind.SEGMENT.value and screen.y == end.y
                    ):
                        if ((self.series[series_index].kind == PLOT_MARIMEKKO
                             or self.series[series_index].kind == PLOT_TREEMAP)
                            and (screen.x == end.x or screen.y == end.y)):
                            continue
                        # Clamp horizontal targets directly so exact hits tie with the underlying fill.
                        var left = min(screen.x, end.x)
                        var top = min(screen.y, end.y)
                        var right = max(screen.x, end.x)
                        var bottom = max(screen.y, end.y)
                        if self.series[series_index].kind == PLOT_CANDLESTICK:
                            # Match the minimum rectangle drawn for a narrow or flat body.
                            right = max(right, left+1)
                            bottom = max(bottom, top+1)
                        var near_x = max(left, min(point.x, right))
                        var near_y = max(top, min(point.y, bottom))
                        distance = (near_x-point.x)**2 + (near_y-point.y)**2
                    elif source.glyph.value == PlotGlyphKind.TRIANGLE.value:
                        endpoint.x = source.x3
                        endpoint.y = source.y3
                        var third = self._screen_point(endpoint)
                        var area = (end.x-screen.x)*(third.y-screen.y)-(end.y-screen.y)*(third.x-screen.x)
                        if abs(area)<0.000001: continue
                        var a = ((end.x-point.x)*(third.y-point.y)-(end.y-point.y)*(third.x-point.x))/area
                        var b = ((third.x-point.x)*(screen.y-point.y)-(third.y-point.y)*(screen.x-point.x))/area
                        if a>=0 and b>=0 and a+b<=1: distance=0
                        else: continue
                    elif source.glyph.value == PlotGlyphKind.SEGMENT.value:
                        var vx = end.x-screen.x
                        var vy = end.y-screen.y
                        var denominator = vx*vx+vy*vy
                        var amount: Float32 = 0.0
                        if denominator > 0.0:
                            amount = max(Float32(0.0), min(Float32(1.0), ((point.x-screen.x)*vx+(point.y-screen.y)*vy)/denominator))
                        distance = (screen.x+amount*vx-point.x)**2 + (screen.y+amount*vy-point.y)**2
                if distance <= best:
                    best = distance
                    result.series_id = self.series[series_index].id
                    result.point_index = point_index
                    result.row_key = self.series[series_index].points[point_index].row_key
                    result.distance_squared = distance
        return result

    def accessibility(self) -> AccessibilitySnapshot:
        """Expose the plot and each series as a semantic canvas subtree."""
        var snapshot = AccessibilitySnapshot()
        var label = self.title if self.title.count_codepoints() > 0 else "Plot"
        var canvas = Semantics(1, ROLE_CANVAS, label)
        canvas.bounds = self.bounds
        canvas.value = String("series=", len(self.series))
        snapshot.append(canvas)
        for index in range(len(self.series)):
            var series = Semantics(
                10000 + self.series[index].id,
                ROLE_LABEL,
                self.series[index].label,
            )
            series.parent_id = 1
            series.bounds = self.plot_area
            series.value = String("points=", self.series[index].count())
            if self.series[index].kind == PLOT_CONTOUR or self.series[index].kind == PLOT_CONTOURF or self.series[index].kind == PLOT_TRICONTOUR:
                var scalar_labels = List[String]()
                for point in self.series[index].points:
                    var duplicate = False
                    for existing in scalar_labels:
                        duplicate = duplicate or existing == point.text
                    if not duplicate:
                        scalar_labels.append(point.text)
                        series.value += String("; ",point.text)
            snapshot.append(series)
            if self.series[index].has_layout_domain:
                var seen = List[Int]()
                for point_index in range(self.series[index].count()):
                    var point = self.series[index].points[point_index]
                    if not point.interactive:
                        continue
                    var keys = point.selection_keys()
                    if len(keys) == 0:
                        keys.append(point.row_key)
                    for row_key in keys:
                        var duplicate = False
                        for key in seen:
                            if key == row_key:
                                duplicate = True
                        if duplicate:
                            continue
                        seen.append(row_key)
                        var identity = point_index if len(point.source_keys) == 0 else len(seen)-1
                        var row = Semantics(500000 + index*100000 + identity, ROLE_LABEL, point.text)
                        row.parent_id = 10000 + self.series[index].id
                        row.bounds = self.plot_area
                        row.value = point.tooltip if len(point.source_keys) == 0 else String("source key=",row_key,"; ",point.tooltip)
                        snapshot.append(row)

        return snapshot^
