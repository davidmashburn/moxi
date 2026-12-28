"""Stateful plot interaction over the backend-neutral event vocabulary."""

from std.collections import List

from moxi.accessibility import AccessibilitySnapshot, ROLE_LABEL, Semantics
from moxi.event import (
    CLICK_KIND,
    KEY_DOWN_KIND,
    KEY_DOWN,
    KEY_ESCAPE,
    KEY_ENTER,
    KEY_LEFT,
    KEY_RIGHT,
    KEY_UP,
    KEY_SPACE,
    MOD_COMMAND,
    MOD_CONTROL,
    MOD_OPTION,
    MOD_SHIFT,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    SCROLL_KIND,
    TOUCH_BEGIN_KIND,
    TOUCH_END_KIND,
    TOUCH_UPDATE_KIND,
    Event,
)
from moxi.geometry import Point, Rect
from .plot_series import PlotHit
from .plotting import Plot, SelectedMarkers
from .plot_point import PlotGlyphKind
from .plot_linear_axis import LinearAxisOrder
from .plot_marks import PLOT_SCATTER, PLOT_DOT, PLOT_BUBBLE
from moxi.plot_render import PlotRenderPacket
from moxi.plot_selection import PlotSelection
from .plot_spec import (
    INTERACTION_BRUSH,
    INTERACTION_CLICK_SELECT,
    INTERACTION_HOVER,
    INTERACTION_KEYBOARD,
    INTERACTION_LASSO,
    INTERACTION_PAN_ZOOM,
    PlotSpec,
)
from moxi.scene import Scene


comptime PLOT_INDEX_CELL_SIZE: Float32 = 32.0


comptime _PRESS_IDLE = 0
comptime _PRESS_ACTIVE = 1
comptime _PRESS_RETIRED = 2


struct _PlotDispatchResult(ImplicitlyCopyable):
    """A terminal can belong to the plot without changing its scene."""

    var scene_changed: Bool
    var consumed: Bool

    def __init__(out self, scene_changed: Bool = False, consumed: Bool = False):
        self.scene_changed = scene_changed
        self.consumed = consumed


struct PlotIndexCandidate(ImplicitlyCopyable):
    """A source point candidate returned by the screen-space index."""

    var series_index: Int
    var point_index: Int

    def __init__(out self, series_index: Int, point_index: Int):
        self.series_index = series_index
        self.point_index = point_index


struct PlotIndexCell:
    """Source references for one fixed-size screen-space bucket."""

    var series_indices: List[Int]
    var point_indices: List[Int]

    def __init__(out self):
        self.series_indices = List[Int]()
        self.point_indices = List[Int]()


struct PlotRuntime:
    """Own viewport, indexed interaction, and pointer state for one plot.

    The source plot remains authoritative.  This runtime adds retained
    screen-space state around it: a spatial index for pointer queries and a
    packet cache for frames where only hover/selection overlays changed.
    """

    var plot: Plot
    var hovered: PlotHit
    var selected: PlotHit
    var dragging: Bool
    var _pan_moved: Bool
    var brushing: Bool
    var brush_additive: Bool
    var lassoing: Bool
    var lasso_additive: Bool
    var last_pointer: Point
    var brush_origin: Point
    var brush_current: Point
    var show_crosshair: Bool
    var show_tooltip: Bool
    var selected_hits: List[PlotHit]
    var lasso_points: List[Point]
    var linked_selection: PlotSelection
    var hover_enabled: Bool
    var brush_enabled: Bool
    var pan_zoom_enabled: Bool
    var _pressed_mark: Optional[PlotHit]
    var _press: Int
    var _pressed_inside_plot: Bool
    var click_painted_circles: Bool
    var clear_on_double_click: Bool
    var click_select_enabled: Bool
    var keyboard_enabled: Bool
    var lasso_enabled: Bool
    var pan_x_only: Bool
    var pan_y_only: Bool
    var brush_additive_default: Bool
    var click_additive_default: Bool
    var lasso_additive_default: Bool
    var index_revision: Int
    var index_origin_x: Float32
    var index_origin_y: Float32
    var index_columns: Int
    var index_rows: Int
    var index_cells: List[PlotIndexCell]
    var index_rebuild_count: Int
    var last_query_candidate_count: Int
    var cached_packet: PlotRenderPacket
    var cached_marker_selection: SelectedMarkers
    var cached_packet_revision: Int
    var packet_cache_valid: Bool
    var packet_rebuild_count: Int

    def __init__(out self, bounds: Rect):
        self.plot = Plot(bounds)
        self.hovered = PlotHit()
        self.selected = PlotHit()
        self.dragging = False
        self._pan_moved = False
        self.brushing = False
        self.brush_additive = False
        self.lassoing = False
        self.lasso_additive = False
        self.last_pointer = Point(0.0, 0.0)
        self.brush_origin = Point(0.0, 0.0)
        self.brush_current = Point(0.0, 0.0)
        self.show_crosshair = True
        self.show_tooltip = True
        self.selected_hits = List[PlotHit]()
        self.lasso_points = List[Point]()
        self.linked_selection = PlotSelection()
        # Direct PlotRuntime users retain the original permissive behavior.
        # PlotView calls configure(spec) to opt into declarative gating.
        self.hover_enabled = True
        self.brush_enabled = True
        self.pan_zoom_enabled = True
        self.click_select_enabled = True
        self.keyboard_enabled = True
        self.lasso_enabled = True
        self.pan_x_only = False
        self.pan_y_only = False
        self.brush_additive_default = False
        self._pressed_mark = None
        self._press = _PRESS_IDLE
        self._pressed_inside_plot = False
        self.click_painted_circles = False
        self.clear_on_double_click = False
        self.click_additive_default = True
        self.lasso_additive_default = False
        self.index_revision = -1
        self.index_origin_x = 0.0
        self.index_origin_y = 0.0
        self.index_columns = 0
        self.index_rows = 0
        self.index_cells = List[PlotIndexCell]()
        self.index_rebuild_count = 0
        self.last_query_candidate_count = 0
        self.cached_packet = PlotRenderPacket(
            bounds,
            self.plot.plot_area,
        )
        self.cached_marker_selection = SelectedMarkers()
        self.cached_packet_revision = -1
        self.packet_cache_valid = False
        self.packet_rebuild_count = 0

    def configure(mut self, spec: PlotSpec):
        """Apply declarative interaction tools to this runtime.

        A spec with no interactions is intentionally inert.  This makes the
        serialized grammar an actual behavior contract while the lower-level
        PlotRuntime constructor remains convenient for imperative callers.
        """
        self.hover_enabled = False
        self.brush_enabled = False
        self.pan_zoom_enabled = False
        self.click_select_enabled = False
        self.keyboard_enabled = False
        self.lasso_enabled = False
        self.pan_x_only = False
        self.pan_y_only = False
        self.brush_additive_default = False
        self._pressed_mark = None
        self._pressed_inside_plot = False
        self.click_painted_circles = False
        self.clear_on_double_click = False
        self.click_additive_default = True
        self.lasso_additive_default = False
        self.show_crosshair = False
        self.show_tooltip = False
        for index in range(spec.interaction_count()):
            var interaction = spec.interaction(index)
            if interaction.kind == INTERACTION_HOVER:
                self.hover_enabled = True
                self.show_crosshair = interaction.crosshair
                self.show_tooltip = interaction.tooltip
            elif interaction.kind == INTERACTION_BRUSH:
                self.brush_enabled = True
                self.brush_additive_default = interaction.additive
            elif interaction.kind == INTERACTION_PAN_ZOOM:
                self.pan_zoom_enabled = True
                self.pan_x_only = interaction.x_only
                self.pan_y_only = interaction.y_only
            elif interaction.kind == INTERACTION_CLICK_SELECT:
                self.click_select_enabled = True
                self.click_additive_default = interaction.additive
                self.click_painted_circles = interaction.painted_circles
                self.clear_on_double_click = interaction.clear_on_double_click
            elif interaction.kind == INTERACTION_KEYBOARD:
                self.keyboard_enabled = True
            elif interaction.kind == INTERACTION_LASSO:
                self.lasso_enabled = True
                self.lasso_additive_default = interaction.additive

    def _hit_changed(self, left: PlotHit, right: PlotHit) -> Bool:
        return (
            left.series_id != right.series_id
            or left.point_index != right.point_index
            or left.row_key != right.row_key
        )

    def _selection_rect(self) -> Rect:
        var left = self.brush_origin.x
        var top = self.brush_origin.y
        var right = self.brush_current.x
        var bottom = self.brush_current.y
        if right < left:
            var swap = left
            left = right
            right = swap
        if bottom < top:
            var swap = top
            top = bottom
            bottom = swap
        return Rect(left, top, right - left, bottom - top)

    def _index_column(self, x: Float32) -> Int:
        var column = Int((x - self.index_origin_x) / PLOT_INDEX_CELL_SIZE)
        if column < 0:
            column = 0
        if column >= self.index_columns:
            column = self.index_columns - 1
        return column

    def _index_row(self, y: Float32) -> Int:
        var row = Int((y - self.index_origin_y) / PLOT_INDEX_CELL_SIZE)
        if row < 0:
            row = 0
        if row >= self.index_rows:
            row = self.index_rows - 1
        return row

    def _ensure_spatial_index(mut self):
        """Build a fixed screen-space grid only after model/viewport changes."""
        var width = self.plot.plot_area.width
        var height = self.plot.plot_area.height
        if width <= 0.0:
            width = 1.0
        if height <= 0.0:
            height = 1.0
        var columns = Int(width / PLOT_INDEX_CELL_SIZE)
        if Float32(columns) * PLOT_INDEX_CELL_SIZE < width:
            columns += 1
        var rows = Int(height / PLOT_INDEX_CELL_SIZE)
        if Float32(rows) * PLOT_INDEX_CELL_SIZE < height:
            rows += 1
        if columns < 1:
            columns = 1
        if rows < 1:
            rows = 1
        if (
            self.index_revision == self.plot.revision
            and self.index_origin_x == self.plot.plot_area.x
            and self.index_origin_y == self.plot.plot_area.y
            and self.index_columns == columns
            and self.index_rows == rows
        ):
            return

        self.index_origin_x = self.plot.plot_area.x
        self.index_origin_y = self.plot.plot_area.y
        self.index_columns = columns
        self.index_rows = rows
        self.index_cells = List[PlotIndexCell](capacity=columns * rows)
        for _ in range(columns * rows):
            self.index_cells.append(PlotIndexCell())

        for series_index in range(len(self.plot.series)):
            if not self.plot.series[series_index].visible:
                continue
            for point_index in range(self.plot.series[series_index].count()):
                var point = self.plot.series[series_index].points[point_index]
                if not point.interactive or not self.plot.point_is_renderable(point):
                    continue
                var screen = self.plot.screen_point(point)
                var cell_index = (
                    self._index_row(screen.y) * self.index_columns
                    + self._index_column(screen.x)
                )
                self.index_cells[cell_index].series_indices.append(series_index)
                self.index_cells[cell_index].point_indices.append(point_index)
        self.index_revision = self.plot.revision
        self.index_rebuild_count += 1

    def _query_rect(mut self, region: Rect) -> List[PlotIndexCandidate]:
        """Return source candidates from grid cells overlapping ``region``."""
        var result = List[PlotIndexCandidate]()
        self.last_query_candidate_count = 0
        self._ensure_spatial_index()
        if self.index_columns == 0 or self.index_rows == 0:
            return result^

        var left = region.x
        var top = region.y
        var right = region.x + region.width
        var bottom = region.y + region.height
        var plot_left = self.plot.plot_area.x
        var plot_top = self.plot.plot_area.y
        var plot_right = plot_left + self.plot.plot_area.width
        var plot_bottom = plot_top + self.plot.plot_area.height
        if left < plot_left:
            left = plot_left
        if top < plot_top:
            top = plot_top
        if right > plot_right:
            right = plot_right
        if bottom > plot_bottom:
            bottom = plot_bottom
        if right < left or bottom < top:
            return result^

        var first_column = self._index_column(left)
        var last_column = self._index_column(right)
        var first_row = self._index_row(top)
        var last_row = self._index_row(bottom)
        for row in range(first_row, last_row + 1):
            for column in range(first_column, last_column + 1):
                var cell_index = row * self.index_columns + column
                for item in range(len(self.index_cells[cell_index].point_indices)):
                    result.append(
                        PlotIndexCandidate(
                            self.index_cells[cell_index].series_indices[item],
                            self.index_cells[cell_index].point_indices[item],
                        )
                    )
        self.last_query_candidate_count = len(result)
        return result^

    def _lasso_bounds(self) -> Rect:
        if len(self.lasso_points) == 0:
            return Rect(0.0, 0.0, 0.0, 0.0)
        var left = self.lasso_points[0].x
        var right = left
        var top = self.lasso_points[0].y
        var bottom = top
        for index in range(1, len(self.lasso_points)):
            var point = self.lasso_points[index]
            if point.x < left:
                left = point.x
            if point.x > right:
                right = point.x
            if point.y < top:
                top = point.y
            if point.y > bottom:
                bottom = point.y
        return Rect(left, top, right - left, bottom - top)

    def _hit_test_index(mut self, point: Point, tolerance: Float32 = 8.0) -> PlotHit:
        """Use exact glyph distance for specialized layouts, indexed anchors otherwise."""
        if self.plot.has_specialized_layout():
            return self.plot.hit_test(point, tolerance)
        var result = PlotHit()
        var limit = tolerance if tolerance > 0.0 else 0.0
        var limit_squared = limit * limit
        var best = limit_squared
        var candidates = self._query_rect(
            Rect(point.x - limit, point.y - limit, limit * 2.0, limit * 2.0)
        )
        for candidate_index in range(len(candidates)):
            var candidate = candidates[candidate_index]
            var source_point = self.plot.series[candidate.series_index].points[
                candidate.point_index
            ]
            if not self.plot.point_is_renderable(source_point):
                continue
            if not self.plot.source_style_allows_hit(candidate.series_index, candidate.point_index):
                continue
            var screen = self.plot.screen_point(source_point)
            var dx = point.x - screen.x
            var dy = point.y - screen.y
            var distance = dx * dx + dy * dy
            if distance <= best:
                best = distance
                result.series_id = self.plot.series[candidate.series_index].id
                result.point_index = candidate.point_index
                result.row_key = source_point.row_key
                result.distance_squared = distance
        return result

    def hit_test(mut self, point: Point, tolerance: Float32 = 8.0) -> PlotHit:
        """Indexed nearest-point query for interactive hosts."""
        return self._hit_test_index(point, tolerance)

    def spatial_index_rebuilds(self) -> Int:
        """Return how often the retained screen-space index was rebuilt."""
        return self.index_rebuild_count

    def last_query_candidates(self) -> Int:
        """Return candidates returned by the most recent indexed query."""
        return self.last_query_candidate_count

    def _current_series_index(self, hit: PlotHit, *, include_hidden: Bool = False) -> Int:
        """Resolve a retained hit only while the same mark owns its key."""
        var index = self.plot.series_index(hit.series_id)
        if index < 0:
            return -1
        ref series = self.plot.series[index]
        if (not series.visible and not include_hidden) or hit.point_index < 0 or hit.point_index >= series.count():
            return -1
        ref point = series.points[hit.point_index]
        if not point.interactive:
            return -1
        if point.row_key == hit.row_key:
            return index
        # Linked aggregate selections can name any contributing source row.
        for i in range(point.selection_key_count()):
            if point.selection_key_at(i) == hit.row_key:
                return index
        return -1

    def _hit_is_selected(self, hit: PlotHit) -> Bool:
        return hit.found() and self.linked_selection.contains(hit.row_key)

    def _replace_selection(mut self, hit: PlotHit):
        self.selected_hits = List[PlotHit]()
        self.linked_selection.clear()
        if hit.found():
            self.selected_hits.append(hit)
            _ = self.linked_selection.add(hit.row_key)
        self.selected = hit

    def _toggle_selection(mut self, hit: PlotHit):
        if not hit.found():
            return
        var removed = self.linked_selection.remove(hit.row_key)
        if removed:
            # Shift toggles a stable row, including every projected marker.
            var retained = List[PlotHit]()
            for selected in self.selected_hits:
                if selected.row_key != hit.row_key:
                    retained.append(selected)
            self.selected_hits = retained^
        elif hit.row_key < 0:
            # Local points without a linked key toggle within their series.
            for index in range(len(self.selected_hits)):
                var point = self.selected_hits[index]
                if point.series_id == hit.series_id and point.row_key == hit.row_key:
                    _ = self.selected_hits.pop(index)
                    removed = True
                    break
        if removed:
            if len(self.selected_hits) == 0:
                self.selected = PlotHit()
            else:
                self.selected = self.selected_hits[len(self.selected_hits) - 1]
            return
        self.selected_hits.append(hit)
        _ = self.linked_selection.add(hit.row_key)
        self.selected = hit

    def _apply_brush(mut self):
        var region = self._selection_rect()
        if not self.brush_additive:
            self.selected_hits = List[PlotHit]()
            self.linked_selection.clear()
        var candidates = self._query_rect(region)
        for candidate_index in range(len(candidates)):
            var candidate = candidates[candidate_index]
            var point = self.plot.series[candidate.series_index].points[
                candidate.point_index
            ]
            var screen = self.plot.screen_point(point)
            if not region.contains(screen):
                continue
            var hit = PlotHit()
            hit.series_id = self.plot.series[candidate.series_index].id
            hit.point_index = candidate.point_index
            hit.row_key = point.row_key
            hit.distance_squared = 0.0
            if not self._hit_is_selected(hit):
                self.selected_hits.append(hit)
                _ = self.linked_selection.add(hit.row_key)
        if len(self.selected_hits) > 0:
            self.selected = self.selected_hits[len(self.selected_hits) - 1]
        else:
            self.selected = PlotHit()

    def _point_in_lasso(self, target: Point) -> Bool:
        """Use an even-odd winding test for a closed pointer polygon."""
        if len(self.lasso_points) < 3:
            return False
        var inside = False
        var previous = len(self.lasso_points) - 1
        for current in range(len(self.lasso_points)):
            var first = self.lasso_points[current]
            var second = self.lasso_points[previous]
            if first.y != second.y:
                var crosses = (first.y > target.y) != (second.y > target.y)
                if crosses:
                    var x_at_y = (
                        (second.x - first.x) * (target.y - first.y)
                        / (second.y - first.y)
                        + first.x
                    )
                    if target.x < x_at_y:
                        inside = not inside
            previous = current
        return inside

    def _apply_lasso(mut self):
        if not self.lasso_additive:
            self.selected_hits = List[PlotHit]()
            self.linked_selection.clear()
        var candidates = self._query_rect(self._lasso_bounds())
        for candidate_index in range(len(candidates)):
            var candidate = candidates[candidate_index]
            var point = self.plot.series[candidate.series_index].points[
                candidate.point_index
            ]
            if not self._point_in_lasso(self.plot.screen_point(point)):
                continue
            var hit = PlotHit()
            hit.series_id = self.plot.series[candidate.series_index].id
            hit.point_index = candidate.point_index
            hit.row_key = point.row_key
            if not self._hit_is_selected(hit):
                self.selected_hits.append(hit)
                _ = self.linked_selection.add(hit.row_key)
        if len(self.selected_hits) > 0:
            self.selected = self.selected_hits[len(self.selected_hits) - 1]
        else:
            self.selected = PlotHit()

    def _sync_linked_selection(mut self):
        self.linked_selection.clear()
        for index in range(len(self.selected_hits)):
            _ = self.linked_selection.add(self.selected_hits[index].row_key)

    def selection(self) -> PlotSelection:
        """Return the current stable-key selection for a linked view."""
        return self.linked_selection.clone()

    def set_linked_selection(mut self, selection: PlotSelection, *, initial_fit: Bool = False):
        """Apply linked keys. An initial fit includes their mark sizes in chart layout."""
        self.linked_selection = selection.clone()
        self.selected_hits = List[PlotHit]()
        var series_count = len(self.plot.series) if selection.count() else 0
        for series_index in range(series_count):
            ref series = self.plot.series[series_index]
            if not series.visible:
                continue
            for point_index in range(series.count()):
                ref point = series.points[point_index]
                if not point.interactive:
                    continue
                for key_index in range(point.selection_key_count()):
                    var row_key = point.selection_key_at(key_index)
                    if not selection.contains(row_key):
                        continue
                    var duplicate = False
                    if series.has_layout_domain:
                        for chosen in self.selected_hits:
                            if chosen.series_id == series.id and chosen.row_key == row_key:
                                duplicate = True
                    if duplicate:
                        continue
                    var hit = PlotHit()
                    hit.series_id = series.id
                    hit.point_index = point_index
                    hit.row_key = row_key
                    hit.distance_squared = 0.0
                    self.selected_hits.append(hit)
        if len(self.selected_hits) > 0:
            self.selected = self.selected_hits[len(self.selected_hits) - 1]
        else:
            self.selected = PlotHit()
        if initial_fit and self.plot._fits_scatter_symbols():
            self.plot.update_plot_area(selected=self._selected_markers())
            self.plot._touch()

    def _focus_first(mut self) -> Bool:
        for series_index in range(len(self.plot.series)):
            if not self.plot.series[series_index].visible:
                continue
            if self.plot.series[series_index].count() == 0:
                continue
            var hit = PlotHit()
            hit.series_id = self.plot.series[series_index].id
            hit.point_index = 0
            hit.row_key = self.plot.series[series_index].points[0].row_key
            self.hovered = hit
            return True
        return False

    def _move_layout_focus(mut self, key: Int) -> Bool:
        # One focus stop per source row, independent of primitive decomposition.
        var stops = List[PlotHit]()
        for series_index in range(len(self.plot.series)):
            if not self.plot.series[series_index].visible:
                continue
            var seen = List[Int]()
            for point_index in range(self.plot.series[series_index].count()):
                var point = self.plot.series[series_index].points[point_index]
                if not point.interactive:
                    continue
                var keys = point.selection_keys()
                if len(keys) == 0:
                    keys.append(point.row_key)
                for row_key in keys:
                    var duplicate = False
                    for row in seen:
                        if row == row_key:
                            duplicate = True
                    if duplicate:
                        continue
                    seen.append(row_key)
                    var hit = PlotHit()
                    hit.series_id = self.plot.series[series_index].id
                    hit.point_index = point_index
                    hit.row_key = row_key
                    stops.append(hit)
        if len(stops) == 0:
            return False
        var current = -1
        for index in range(len(stops)):
            if stops[index].series_id == self.hovered.series_id and stops[index].row_key == self.hovered.row_key:
                current = index
        if current == -1:
            self.hovered = stops[0]
            return True
        var delta = -1 if key == KEY_LEFT or key == KEY_UP else 1
        var next = max(0, min(len(stops)-1, current+delta))
        self.hovered = stops[next]
        return next != current

    def _move_focus(mut self, key: Int) -> Bool:
        if self.plot.has_specialized_layout():
            return self._move_layout_focus(key)
        if self._current_series_index(self.hovered) < 0 and not self._focus_first():
            return False
        var series_index = self.plot.series_index(self.hovered.series_id)
        if series_index == -1:
            return False
        var next_series = series_index
        var next_point = self.hovered.point_index
        if key == KEY_LEFT:
            next_point -= 1
        elif key == KEY_RIGHT:
            next_point += 1
        elif key == KEY_UP:
            next_series -= 1
        elif key == KEY_DOWN:
            next_series += 1
        else:
            return False
        while next_series >= 0 and next_series < len(self.plot.series):
            if self.plot.series[next_series].visible and self.plot.series[next_series].count() > 0:
                if next_point < 0:
                    next_point = 0
                if next_point >= self.plot.series[next_series].count():
                    next_point = self.plot.series[next_series].count() - 1
                var hit = PlotHit()
                hit.series_id = self.plot.series[next_series].id
                hit.point_index = next_point
                hit.row_key = self.plot.series[next_series].points[next_point].row_key
                self.hovered = hit
                return True
            if key == KEY_UP:
                next_series -= 1
            elif key == KEY_DOWN:
                next_series += 1
            else:
                return False
        return False

    def selected_count(self) -> Int:
        """Return the number of stable data items in the current selection."""
        return len(self.selected_hits)

    def clear_selection(mut self):
        """Clear persistent selection without changing the viewport."""
        self.selected_hits = List[PlotHit]()
        self.selected = PlotHit()
        self.linked_selection.clear()

    def set_crosshair(mut self, enabled: Bool):
        self.show_crosshair = enabled

    def set_tooltip(mut self, enabled: Bool):
        self.show_tooltip = enabled

    def _has_pointer_gesture(self) -> Bool:
        return self.brush_enabled or self.pan_zoom_enabled or self.lasso_enabled

    def zoom_to_selection(mut self) -> Bool:
        """Fit both axes to the selected stable rows, if any are selected."""
        if len(self.selected_hits) == 0:
            return False
        var found = False
        var minimum_x: Float32 = 0.0
        var maximum_x: Float32 = 0.0
        var minimum_y: Float32 = 0.0
        var maximum_y: Float32 = 0.0
        for index in range(len(self.selected_hits)):
            var hit = self.selected_hits[index]
            var series_index = self._current_series_index(hit)
            if series_index == -1:
                continue
            var point = self.plot.series[series_index].points[hit.point_index]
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
        if not found:
            return False
        self.plot.set_x_domain(minimum_x, maximum_x)
        self.plot.set_y_domain(minimum_y, maximum_y)
        return True

    def _select_click(mut self, event: Event) -> Bool:
        var pressed = self._pressed_mark
        self._pressed_mark = None
        if not self.click_select_enabled:
            return False
        if self.clear_on_double_click and event.click_count == 2:
            var changed = self.selected_count() > 0 or self.linked_selection.count() > 0
            self.clear_selection()
            return changed
        var previous_selected = self.selected
        var previous_keys = self.linked_selection.count()
        var next_selected: PlotHit
        if self.click_painted_circles:
            next_selected = self.plot.hit_painted_circle(event.position, self._selected_markers())
            if pressed and self._hit_changed(pressed.value(), next_selected):
                # Two different circles share a mark group. A circle and the
                # frame share the plot background, which receives the click.
                if pressed.value().found() and next_selected.found():
                    return False
                next_selected = PlotHit()
            if not next_selected.found() and (
                not self.plot.contains_plot_frame(event.position)
                or (pressed and not self._pressed_inside_plot)
            ):
                return False
        else:
            next_selected = self._hit_test_index(event.position)
        var before = len(self.selected_hits)
        if self.click_additive_default and (event.modifiers & MOD_SHIFT) != 0:
            self._toggle_selection(next_selected)
        else:
            self._replace_selection(next_selected)
        return (
            self._hit_changed(previous_selected, next_selected)
            or before != len(self.selected_hits)
            or previous_keys != self.linked_selection.count()
        )

    def _reset_pointer(mut self) -> Bool:
        var changed = self.dragging or self.brushing or self.lassoing
        self._pressed_mark = None
        self._pressed_inside_plot = False
        self.dragging = False
        self._pan_moved = False
        self.brushing = False
        self.brush_additive = False
        self.lassoing = False
        self.lasso_additive = False
        self.lasso_points.clear()
        return changed

    def retire_pointer(mut self):
        """Discard old geometry but keep ownership of its eventual release."""
        if self._press == _PRESS_ACTIVE:
            self._press = _PRESS_RETIRED
        _ = self._reset_pointer()

    def dispatch(mut self, event: Event) -> Bool:
        """Apply one pointer/scroll/key event and report visible state change."""
        return self._dispatch_result(event).scene_changed

    def _dispatch_result(mut self, event: Event) -> _PlotDispatchResult:
        if event.kind == POINTER_DOWN_KIND or event.kind == TOUCH_BEGIN_KIND:
            if self.plot.bounds.contains(event.position):
                # Even a click-only plot can be replaced before release.
                self._press = _PRESS_ACTIVE
        if (
            event.kind == CLICK_KIND
            or event.kind == POINTER_UP_KIND
            or event.kind == DROP_KIND
            or event.kind == TOUCH_END_KIND
            or event.kind == POINTER_CANCEL_KIND
        ):
            var press = self._press
            self._press = _PRESS_IDLE
            if event.kind == POINTER_CANCEL_KIND:
                return _PlotDispatchResult(self._reset_pointer(), press != _PRESS_IDLE)
            if press == _PRESS_RETIRED:
                return _PlotDispatchResult(False, True)
            return _PlotDispatchResult(self._apply_event(event), press == _PRESS_ACTIVE)
        return _PlotDispatchResult(self._apply_event(event))

    def _apply_event(mut self, event: Event) -> Bool:
        if (
            event.kind == POINTER_DOWN_KIND
            and self.click_select_enabled and self.click_painted_circles
        ):
            self._pressed_mark = self.plot.hit_painted_circle(event.position, self._selected_markers())
            self._pressed_inside_plot = self.plot.contains_plot_frame(event.position)
        if event.kind == POINTER_DOWN_KIND or event.kind == TOUCH_BEGIN_KIND:
            if not self.plot.bounds.contains(event.position) or not self._has_pointer_gesture():
                return False
            self.lassoing = self.lasso_enabled and (
                (event.modifiers & MOD_OPTION) != 0
            )
            self.lasso_additive = self.lassoing and (
                self.lasso_additive_default
                or
                (event.modifiers & MOD_COMMAND) != 0
                or (event.modifiers & MOD_CONTROL) != 0
            )
            self.lasso_points = List[Point]()
            if self.lassoing:
                self.lasso_points.append(event.position)
            self.brushing = self.brush_enabled and (
                (event.modifiers & MOD_SHIFT) != 0
            ) and not self.lassoing
            self.brush_additive = self.brushing and (
                self.brush_additive_default
                or
                (event.modifiers & MOD_COMMAND) != 0
                or (event.modifiers & MOD_CONTROL) != 0
            )
            self._pan_moved = False
            self.dragging = self.pan_zoom_enabled and not self.brushing and not self.lassoing
            if self.brushing or self.lassoing:
                self._pressed_mark = None
            self.last_pointer = event.position
            self.brush_origin = event.position
            self.brush_current = event.position
            return self.brushing or self.lassoing or self.dragging
        if event.kind == DRAG_BEGIN_KIND:
            return self.dragging or self.brushing or self.lassoing
        if (
            event.kind == POINTER_MOVE_KIND
            or event.kind == DRAG_UPDATE_KIND
            or event.kind == TOUCH_UPDATE_KIND
        ):
            var changed = False
            if self.brushing:
                if (
                    self.brush_current.x != event.position.x
                    or self.brush_current.y != event.position.y
                ):
                    changed = True
                self.brush_current = event.position
            elif self.lassoing:
                self.lasso_points.append(event.position)
                changed = True
            elif self.dragging:
                var delta = Point(
                    event.position.x - self.last_pointer.x,
                    event.position.y - self.last_pointer.y,
                )
                if delta.x != 0 or delta.y != 0:
                    self._pan_moved = True
                if self.pan_x_only:
                    delta.y = 0.0
                if self.pan_y_only:
                    delta.x = 0.0
                self.plot.pan(delta)
                self.last_pointer = event.position
                changed = True
            var next_hover = self.hovered
            if self.brushing or self.lassoing or self.dragging:
                next_hover = PlotHit()
            elif self.hover_enabled and self.plot.bounds.contains(event.position):
                next_hover = self._hit_test_index(event.position)
            elif not self.hover_enabled:
                next_hover = PlotHit()
            if self._hit_changed(self.hovered, next_hover):
                changed = True
            self.hovered = next_hover
            return changed
        if (
            event.kind == POINTER_UP_KIND
            or event.kind == DROP_KIND
            or event.kind == TOUCH_END_KIND
        ):
            if self.lassoing:
                self.lasso_points.append(event.position)
                self._apply_lasso()
                self.lassoing = False
                self.dragging = False
                return True
            if self.brushing:
                self.brush_current = event.position
                self._apply_brush()
                self.brushing = False
                self.dragging = False
                return True
            if event.kind == DROP_KIND and self._pressed_mark and not self.dragging:
                return self._select_click(event)
            self._pressed_mark = None
            if not self.dragging:
                return False
            self.dragging = False
            return True
        if event.kind == CLICK_KIND:
            # App synthesizes a click from an in-bounds pointer release after
            # its generic control activation pass. Finish an active plot
            # gesture before treating that release as a point click.
            if self.lassoing:
                self.lasso_points.append(event.position)
                self._apply_lasso()
                self.lassoing = False
                self.dragging = False
                return True
            if self.brushing:
                self.brush_current = event.position
                self._apply_brush()
                self.brushing = False
                self.dragging = False
                return True
            if self.dragging:
                # App turns an in-bounds pointer release into CLICK after
                # releasing the retained control. A click has still armed
                # the pan gesture, so distinguish a stationary release from
                # a real drag before suppressing point selection.
                var stationary = (
                    not self._pan_moved
                    and self.last_pointer.x == event.position.x
                    and self.last_pointer.y == event.position.y
                )
                self.dragging = False
                if not stationary:
                    self._pressed_mark = None
                    return True
            return self._select_click(event)
        if event.kind == SCROLL_KIND:
            if not self.pan_zoom_enabled or not self.plot.bounds.contains(event.position):
                return False
            var factor = 1.0 + event.scroll_delta.y * 0.01
            if factor < 0.1:
                factor = 0.1
            self.plot.zoom(factor, event.position)
            return True
        if event.kind == KEY_DOWN_KIND and event.key == KEY_ESCAPE:
            if not self.keyboard_enabled:
                return False
            self.plot.reset_view()
            var changed = self.selected.found() or self.hovered.found() or len(self.selected_hits) > 0
            self.selected = PlotHit()
            self.hovered = PlotHit()
            self.selected_hits = List[PlotHit]()
            self.linked_selection.clear()
            return changed or True
        if event.kind == KEY_DOWN_KIND:
            if not self.keyboard_enabled:
                return False
            if event.key == KEY_LEFT or event.key == KEY_RIGHT or event.key == KEY_UP or event.key == KEY_DOWN:
                return self._move_focus(event.key)
            if (event.key == KEY_ENTER or event.key == KEY_SPACE) and self.hovered.found():
                # Space can still remove a linked key whose series was hidden.
                var removing = event.key == KEY_SPACE and self._hit_is_selected(self.hovered)
                if self._current_series_index(self.hovered, include_hidden=removing) < 0:
                    return False
            if event.key == KEY_ENTER:
                var previous_keys = self.linked_selection.count()
                var next_selected = self.hovered
                var changed = self._hit_changed(self.selected, next_selected) or len(self.selected_hits) != 1
                self._replace_selection(next_selected)
                return changed or previous_keys != self.linked_selection.count()
            if event.key == KEY_SPACE:
                var before = len(self.selected_hits)
                var previous_keys = self.linked_selection.count()
                var focus_hit = self.hovered
                self._toggle_selection(focus_hit)
                return before != len(self.selected_hits) or previous_keys != self.linked_selection.count()
        return False

    def _selected_markers(self) -> SelectedMarkers:
        var result = SelectedMarkers()
        if self.plot.restyle_selected_markers:
            for hit in self.selected_hits:
                var index = self._current_series_index(hit)
                if index < 0:
                    continue
                ref series = self.plot.series[index]
                if (series.kind == PLOT_SCATTER or series.kind == PLOT_DOT or series.kind == PLOT_BUBBLE) and series.points[hit.point_index].glyph.value == PlotGlyphKind.ROW.value:
                    _ = result.add((index, hit.point_index))
        return result^

    def build_scene(self, *, closed_axis_frame: Bool = False, linear_axis_order: LinearAxisOrder = LinearAxisOrder.INTERLEAVED) -> Scene:
        var markers = self._selected_markers()
        var scene = self.plot.build_scene(selected_markers=markers, closed_axis_frame=closed_axis_frame, linear_axis_order=linear_axis_order)
        # Selected points are drawn after the plot so the state remains visible
        # even when a dense layer has painted over the original marker.
        for selection_index in range(len(self.selected_hits)):
            var selected_hit = self.selected_hits[selection_index]
            var selected_series_index = self._current_series_index(selected_hit)
            if (selected_series_index, selected_hit.point_index) in markers:
                continue
            if selected_series_index != -1:
                var selected_point = self.plot.series[selected_series_index].points[selected_hit.point_index]
                var selected_position = self.plot.screen_point(selected_point)
                var diameter = self.plot.selection_diameter
                var radius = diameter / 2
                scene.append_rounded_rect(
                    910000 + selection_index,
                    Rect(selected_position.x - radius, selected_position.y - radius, diameter, diameter),
                    self.plot.interaction_colors.selection,
                    radius,
                )
        if self.hovered.found():
            var series_index = self._current_series_index(self.hovered)
            if series_index != -1:
                var point = self.plot.series[series_index].points[self.hovered.point_index]
                var position = self.plot.screen_point(point)
                if self.show_crosshair:
                    scene.append_line(
                        900000,
                        Point(position.x, self.plot.plot_area.y),
                        Point(position.x, self.plot.plot_area.y + self.plot.plot_area.height),
                        self.plot.interaction_colors.crosshair,
                        1.0,
                    )
                    scene.append_line(
                        900001,
                        Point(self.plot.plot_area.x, position.y),
                        Point(self.plot.plot_area.x + self.plot.plot_area.width, position.y),
                        self.plot.interaction_colors.crosshair,
                        1.0,
                    )
                scene.append_rounded_rect(
                    900010 + self.hovered.series_id,
                    Rect(position.x - 5.0, position.y - 5.0, 10.0, 10.0),
                    self.plot.interaction_colors.hover,
                    5.0,
                )
                if self.show_tooltip:
                    var tooltip = point.tooltip
                    if tooltip.count_codepoints() == 0:
                        tooltip = String(
                            self.plot.series[series_index].label,
                            "  x=",
                            point.x,
                            "  y=",
                            point.y,
                            "  key=",
                            point.row_key,
                        )
                    var tooltip_x = position.x + 10.0
                    var tooltip_y = position.y - 28.0
                    if tooltip_x + 190.0 > self.plot.bounds.x + self.plot.bounds.width:
                        tooltip_x = position.x - 200.0
                    if tooltip_y < self.plot.bounds.y:
                        tooltip_y = position.y + 10.0
                    scene.append_rounded_rect(
                        920000,
                        Rect(tooltip_x, tooltip_y, 190.0, 22.0),
                        self.plot.interaction_colors.tooltip_surface,
                        5.0,
                    )
                    scene.append_text(
                        920001,
                        tooltip,
                        Rect(tooltip_x + 6.0, tooltip_y + 3.0, 178.0, 16.0),
                        self.plot.interaction_colors.tooltip_text,
                    )
        if self.brushing:
            var brush = self._selection_rect()
            scene.append_rect(
                930000,
                brush,
                self.plot.interaction_colors.brush,
            )
        if self.lassoing and len(self.lasso_points) > 1:
            for index in range(1, len(self.lasso_points)):
                scene.append_line(
                    940000 + index,
                    self.lasso_points[index - 1],
                    self.lasso_points[index],
                    self.plot.interaction_colors.lasso,
                    1.5,
                )
            scene.append_line(
                940000 + len(self.lasso_points),
                self.lasso_points[len(self.lasso_points) - 1],
                self.lasso_points[0],
                self.plot.interaction_colors.lasso,
                1.5,
            )
        return scene^

    def _base_render_packet(mut self, markers: SelectedMarkers) -> PlotRenderPacket:
        """Return cached dense marks, rebuilding only after a plot revision."""
        if (
            not self.packet_cache_valid
            or self.cached_packet_revision != self.plot.revision
            or self.cached_marker_selection != markers
        ):
            self.cached_packet = self.plot.build_render_packet(markers)
            self.cached_marker_selection = markers.copy()
            self.cached_packet_revision = self.plot.revision
            self.packet_cache_valid = True
            self.packet_rebuild_count += 1
        return self.cached_packet.clone()

    def build_render_packet(mut self) -> PlotRenderPacket:
        """Build dense marks plus fast-path-safe interaction overlays."""
        var markers = self._selected_markers()
        var packet = self._base_render_packet(markers)
        for selection_index in range(len(self.selected_hits)):
            var selected_hit = self.selected_hits[selection_index]
            var series_index = self._current_series_index(selected_hit)
            if (series_index, selected_hit.point_index) in markers:
                continue
            if series_index != -1:
                var point = self.plot.series[series_index].points[selected_hit.point_index]
                packet.append_marker(
                    self.plot.screen_point(point),
                    self.plot.selection_diameter,
                    self.plot.interaction_colors.selection,
                    1.0,
                )
        if self.hovered.found():
            var series_index = self._current_series_index(self.hovered)
            if series_index != -1:
                var point = self.plot.series[series_index].points[self.hovered.point_index]
                var position = self.plot.screen_point(point)
                if self.show_crosshair:
                    packet.append_line(
                        Point(position.x, self.plot.plot_area.y),
                        Point(position.x, self.plot.plot_area.y + self.plot.plot_area.height),
                        self.plot.interaction_colors.crosshair,
                        1.0,
                    )
                    packet.append_line(
                        Point(self.plot.plot_area.x, position.y),
                        Point(self.plot.plot_area.x + self.plot.plot_area.width, position.y),
                        self.plot.interaction_colors.crosshair,
                        1.0,
                    )
                packet.append_marker(
                    position,
                    10.0,
                    self.plot.interaction_colors.hover,
                    1.0,
                )
        if self.brushing:
            packet.append_rect(
                self._selection_rect(),
                self.plot.interaction_colors.brush,
                1.0,
            )
        if self.lassoing:
            # Lasso paths are intentionally unclipped in the Scene contract;
            # keep that behavior until packets gain an explicit scope model.
            packet.fallback_required = True
        return packet^

    def build_overlay_scene(self) -> Scene:
        """Build interaction text that is intentionally separate from marks.

        Keeping tooltips out of the dense packet prevents a transient hover
        from invalidating the cached GPU mark layer.  Hosts draw this small
        scene after the packet; lasso paths still use the full Scene fallback.
        """
        var scene = Scene()
        if not self.hovered.found() or not self.show_tooltip:
            return scene^
        var series_index = self._current_series_index(self.hovered)
        if series_index == -1:
            return scene^
        var point = self.plot.series[series_index].points[self.hovered.point_index]
        var position = self.plot.screen_point(point)
        var tooltip = point.tooltip
        if tooltip.count_codepoints() == 0:
            tooltip = String(
                self.plot.series[series_index].label,
                "  x=",
                point.x,
                "  y=",
                point.y,
                "  key=",
                point.row_key,
            )
        var tooltip_x = position.x + 10.0
        var tooltip_y = position.y - 28.0
        if tooltip_x + 190.0 > self.plot.bounds.x + self.plot.bounds.width:
            tooltip_x = position.x - 200.0
        if tooltip_y < self.plot.bounds.y:
            tooltip_y = position.y + 10.0
        scene.append_rounded_rect(
            920000,
            Rect(tooltip_x, tooltip_y, 190.0, 22.0),
            self.plot.interaction_colors.tooltip_surface,
            5.0,
        )
        scene.append_text(
            920001,
            tooltip,
            Rect(tooltip_x + 6.0, tooltip_y + 3.0, 178.0, 16.0),
            self.plot.interaction_colors.tooltip_text,
        )
        return scene^

    def build_chrome_scene(self) -> Scene:
        """Build plot chrome while leaving dense marks to a fast renderer."""
        return self.plot.build_scene(False)

    def packet_rebuilds(self) -> Int:
        """Return the number of dense mark packet compilations."""
        return self.packet_rebuild_count

    def accessibility(self) -> AccessibilitySnapshot:
        var snapshot = self.plot.accessibility()
        if self.hovered.found():
            var hover = Semantics(20000, ROLE_LABEL, "Hovered data point")
            hover.parent_id = 1
            hover.focused = True
            hover.value = String(
                "series=",
                self.hovered.series_id,
                ", point=",
                self.hovered.point_index,
                ", key=",
                self.hovered.row_key,
            )
            snapshot.append(hover)
        if self.selected.found():
            var selection = Semantics(20001, ROLE_LABEL, "Selected data point")
            selection.parent_id = 1
            selection.selected = True
            selection.value = String(
                "series=",
                self.selected.series_id,
                ", point=",
                self.selected.point_index,
                ", key=",
                self.selected.row_key,
                ", selected-count=",
                len(self.selected_hits),
            )
            snapshot.append(selection)
        if self.lassoing:
            var lasso = Semantics(20002, ROLE_LABEL, "Lasso selection in progress")
            lasso.parent_id = 1
            lasso.value = String("vertices=", len(self.lasso_points))
            snapshot.append(lasso)
        return snapshot^
