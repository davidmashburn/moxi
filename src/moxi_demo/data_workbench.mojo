"""Native-friendly numerical data workbench component.

The component keeps the workflow state in one place and presents three linked
surfaces: a PlotView scatter plot, a PlotView histogram, and a virtualized
table. Hosts ask the plots to refresh after rendering the retained Moxi view
and publish their combined output when a layer changes.
"""

from std.collections import Dict, List, Optional
from std.math import floor
from std.memory import Pointer
from std.origin import Origin

from moxi.local_files import temporary_path
from moxi import (
    BUTTON_KIND,
    CLICK_KIND,
    COMPOSITION_END_KIND,
    COMPOSITION_UPDATE_KIND,
    Color,
    ColumnView,
    Component,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    Event,
    KEY_DOWN_KIND,
    MOD_COMMAND,
    MOD_SHIFT,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    Point,
    Rect,
    SCROLL_KIND,
    Scene,
    SvgSceneRenderer,
    TextInputControl,
    TextInputState,
    TEXT_INPUT_KIND,
    VirtualItemBuilder,
    VirtualListState,
    ViewNode,
)
from moxi.controls_basic import ButtonControl
from moxi_plot import PlotDataTable, PlotSpec, PlotView, PlotSelection

from moxi_plot.numeric_table import CsvLoadResult, NumericTable as WorkbenchData, parse_decimal
from .workbench_data import make_workbench_fixture
from .workbench_files import read_workbench_csv, write_workbench_export


comptime DATA_WORKBENCH_TITLE_ID = 100
comptime DATA_WORKBENCH_STATUS_ID = 101
comptime DATA_WORKBENCH_X_LABEL_ID = 102
comptime DATA_WORKBENCH_Y_LABEL_ID = 103
comptime DATA_WORKBENCH_FILTER_LABEL_ID = 104
comptime DATA_WORKBENCH_CSV_LABEL_ID = 105
comptime DATA_WORKBENCH_X_FIELD_ID = 110
comptime DATA_WORKBENCH_Y_FIELD_ID = 111
comptime DATA_WORKBENCH_FILTER_FIELD_ID = 112
comptime DATA_WORKBENCH_THRESHOLD_ID = 113
comptime DATA_WORKBENCH_CLEAR_FILTER_ID = 114
comptime DATA_WORKBENCH_IMPORT_PATH_ID = 120
comptime DATA_WORKBENCH_IMPORT_ID = 121
comptime DATA_WORKBENCH_SORT_ID = 122
comptime DATA_WORKBENCH_EXPORT_CSV_ID = 123
comptime DATA_WORKBENCH_EXPORT_SVG_ID = 124
comptime DATA_WORKBENCH_PLOT_ROW_ID = 130
comptime DATA_WORKBENCH_SCATTER_CANVAS_ID = 131
comptime DATA_WORKBENCH_HISTOGRAM_CANVAS_ID = 132
comptime DATA_WORKBENCH_TABLE_HEADER_ID = 140
comptime DATA_WORKBENCH_TABLE_PORTAL_ID = 141
comptime DATA_WORKBENCH_TABLE_SLOT_ID = 142
comptime DATA_WORKBENCH_TABLE_ROW_BASE = 4_000_000
comptime DATA_WORKBENCH_TABLE_ROW_HEIGHT: Float32 = 28.0
comptime DATA_WORKBENCH_HISTOGRAM_BINS = 18


struct _HistogramParameters(ImplicitlyCopyable):
    """The range used by the plotting histogram's fixed bin count."""

    var valid: Bool
    var minimum: Float32
    var maximum: Float32
    var width: Float32

    def __init__(out self):
        self.valid = False
        self.minimum = 0.0
        self.maximum = 0.0
        self.width = 1.0


struct WorkbenchRowBuilder[origin: Origin](VirtualItemBuilder):
    """Read the workbench's columns while building the current viewport."""

    var state: Pointer[DataWorkbenchState, Self.origin]

    def __init__(out self, ref[Self.origin] state: DataWorkbenchState):
        self.state = Pointer(to=state)

    def build(self, index: Int, key: Int, bounds: Rect) -> ViewNode:
        # The table key stays positional. Resolve it to the source-row
        # index for values and widget identity so sorting never reuses a row's
        # control id for a different source row.
        ref state = self.state[]
        var source = state.data.visible_source_index_at(key)
        var row_key = state.data.key_at(source)
        var x = state.data.value_at(state.x_field, source)
        var y = state.data.value_at(state.y_field, source)
        var x_is_valid = state.data.value_is_valid(state.x_field, source)
        var y_is_valid = state.data.value_is_valid(state.y_field, source)
        var checked = source >= 0 and state.data.selected.contains(row_key)
        var mark = "○"
        if checked:
            mark = "●"
        var x_text = String(x) if x_is_valid else "missing"
        var y_text = String(y) if y_is_valid else "missing"
        var text = String(
            mark, "  row ", row_key, "   ", state.x_field, " = ", x_text,
            "   ", state.y_field, " = ", y_text,
        )
        var node = ButtonControl(
            DATA_WORKBENCH_TABLE_ROW_BASE + source,
            text,
            bounds.height,
        ).node()
        node.semantics.value = String("source row ", source)
        node.style.fill = Color(0.13, 0.24, 0.36, 1.0) if checked else (
            Color(0.10, 0.14, 0.21, 1.0) if index % 2 == 0 else Color(0.12, 0.16, 0.23, 1.0)
        )
        node.style.corner_radius = 2.0
        return node


def _copy_workbench_data(source: WorkbenchData) -> WorkbenchData:
    """Copy the model through its public storage contract for App snapshots."""
    return source.clone()


struct WorkbenchRowOrder(ImplicitlyCopyable):
    var value: Int

    comptime SOURCE = Self(0)
    comptime TABLE = Self(1)

    def __init__(out self, value: Int):
        self.value = value


struct WorkbenchPlotRows(ImplicitlyCopyable):
    """Bind a plot's input to filtered rows in source or table order."""

    var _order: WorkbenchRowOrder
    var _revision: Int
    var _x_field: String
    var _y_field: String

    def __init__(out self, order: WorkbenchRowOrder):
        self._order = order
        self._revision = -1
        self._x_field = ""
        self._y_field = ""

    def _source_revision(self, data: WorkbenchData) -> Int:
        if self._order.value == WorkbenchRowOrder.TABLE.value:
            return data.ordered_revision
        return data.filtered_revision

    def needs_histogram_projection(self, data: WorkbenchData, y_field: String) -> Bool:
        return self._revision != self._source_revision(data) or self._y_field != y_field

    def needs_projection(self, data: WorkbenchData, x_field: String, y_field: String) -> Bool:
        return self.needs_histogram_projection(data, y_field) or self._x_field != x_field

    def project(mut self, data: WorkbenchData, x_field: String, y_field: String) -> PlotDataTable:
        var source_order = self._order.value == WorkbenchRowOrder.SOURCE.value
        var visible = List[Bool]()
        if source_order:
            # A visibility mask restores source order without sorting by key.
            visible = List[Bool](capacity=data.row_count())
            for _ in range(data.row_count()):
                visible.append(False)
            for index in range(data.visible_count()):
                var source = data.visible_source_index_at(index)
                if source >= 0 and source < data.row_count():
                    visible[source] = True
        var count = data.visible_count()
        var keys = List[Int](capacity=count)
        var xs = List[Float32](capacity=count)
        var ys = List[Float32](capacity=count)
        var xs_valid = List[Bool](capacity=count)
        var ys_valid = List[Bool](capacity=count)
        for index in range(data.row_count() if source_order else count):
            if source_order and not visible[index]:
                continue
            var source = index if source_order else data.visible_source_index_at(index)
            keys.append(data.key_at(source))
            xs.append(data.value_at(x_field, source))
            ys.append(data.value_at(y_field, source))
            xs_valid.append(data.value_is_valid(x_field, source))
            ys_valid.append(data.value_is_valid(y_field, source))
        var table = PlotDataTable()
        _ = table.append_rows(keys, xs, ys, xs_valid, ys_valid)
        self._revision = self._source_revision(data)
        self._x_field = x_field
        self._y_field = y_field
        return table^


struct DataWorkbenchState(Component):
    """Stateful data exploration surface backed by ``WorkbenchData``."""

    var data: WorkbenchData
    var x_field: String
    var y_field: String
    var filter_field: String
    var threshold_input: TextInputState
    var import_path_input: TextInputState
    var table_offset: Float32
    var sort_descending: Bool
    var plot_rows: WorkbenchPlotRows
    var scatter_view: PlotView
    var histogram_view: PlotView
    var selected_csv: String
    var svg_markup: String
    var status: String
    var histogram_bin_by_key: Dict[Int, Int]
    var _selection_press: Int
    var _histogram_press_bounds: Rect
    var _press_retired: Bool

    def __init__(out self, *, copy: Self):
        """Copy component state without requiring WorkbenchData to be copyable."""
        self.data = _copy_workbench_data(copy.data)
        self.x_field = copy.x_field
        self.y_field = copy.y_field
        self.filter_field = copy.filter_field
        self.threshold_input = copy.threshold_input
        self.import_path_input = copy.import_path_input
        self.table_offset = copy.table_offset
        self.sort_descending = copy.sort_descending
        self.plot_rows = copy.plot_rows
        self.scatter_view = PlotView(copy=copy.scatter_view)
        self.histogram_view = PlotView(copy=copy.histogram_view)
        self.selected_csv = copy.selected_csv
        self.svg_markup = copy.svg_markup
        self.status = copy.status
        self.histogram_bin_by_key = copy.histogram_bin_by_key.copy()
        self._selection_press = copy._selection_press
        self._histogram_press_bounds = copy._histogram_press_bounds
        self._press_retired = copy._press_retired

    def __init__(out self, fixture: WorkbenchData):
        """Create a workbench around caller-owned data for tests and hosts."""
        self.data = fixture
        self.x_field = self.data.field_name(0)
        self.y_field = self.data.field_name(1) if self.data.field_count() > 1 else self.x_field
        self.filter_field = self.data.filter_field
        if self.filter_field.count_codepoints() == 0 and self.data.field_count() > 0:
            self.filter_field = self.data.field_name(0)
        self.threshold_input = TextInputState("0.70")
        self.import_path_input = TextInputState()
        self.table_offset = 0.0
        self.sort_descending = False
        self._selection_press = -1
        self._histogram_press_bounds = Rect(0, 0, 0, 0)
        self._press_retired = False
        self.plot_rows = WorkbenchPlotRows(WorkbenchRowOrder.SOURCE)
        self.selected_csv = ""
        self.svg_markup = ""
        self.status = String(
            "Fixture loaded · ",
            self.data.row_count(),
            " rows · choose fields, filter, select, and export",
        )
        self.histogram_bin_by_key = Dict[Int, Int]()
        self.scatter_view = PlotView(
            PlotSpec("Scatter"), PlotDataTable(), Rect(0.0, 0.0, 1.0, 1.0)
        )
        self.histogram_view = PlotView(
            PlotSpec("Histogram"), PlotDataTable(), Rect(0.0, 0.0, 1.0, 1.0)
        )
        self._refresh_visuals()

    def __init__(out self):
        self = Self(make_workbench_fixture())

    def _scatter_spec(self) -> PlotSpec:
        var spec = PlotSpec(String("Scatter · ", self.x_field, " × ", self.y_field))
        _ = spec.add_scatter(
            "observations",
            "x",
            "y",
            Color(0.27, 0.67, 0.95, 0.92),
        )
        _ = spec.add_hover(True, True)
        _ = spec.add_brush(False)
        _ = spec.add_click_select(True)
        return spec^

    def _histogram_spec(self) -> PlotSpec:
        var spec = PlotSpec(String("Histogram · ", self.y_field))
        _ = spec.add_histogram(
            "distribution",
            "y",
            18,
            Color(0.36, 0.82, 0.64, 0.86),
        )
        _ = spec.add_hover(False, True)
        _ = spec.add_click_select(True)
        return spec^

    def _histogram_bin_for_value(
        self,
        value: Float32,
        minimum: Float32,
        width: Float32,
    ) -> Int:
        var bin_index = Int(floor((value - minimum) / width))
        if bin_index < 0:
            bin_index = 0
        if bin_index >= DATA_WORKBENCH_HISTOGRAM_BINS:
            bin_index = DATA_WORKBENCH_HISTOGRAM_BINS - 1
        return bin_index

    def _histogram_parameters(self) -> _HistogramParameters:
        var result = _HistogramParameters()
        for visible_index in range(self.data.visible_count()):
            var source = self.data.visible_source_index_at(visible_index)
            if source < 0 or not self.data.value_is_valid(self.y_field, source):
                continue
            var value = self.data.value_at(self.y_field, source)
            if not result.valid:
                result.minimum = value
                result.maximum = value
                result.valid = True
            else:
                if value < result.minimum:
                    result.minimum = value
                if value > result.maximum:
                    result.maximum = value
        if not result.valid:
            return result^
        if result.maximum == result.minimum:
            result.minimum -= 0.5
            result.maximum += 0.5
        result.width = (result.maximum - result.minimum) / Float32(
            DATA_WORKBENCH_HISTOGRAM_BINS
        )
        if result.width <= 0.0:
            result.width = 1.0
        return result^

    def _refresh_histogram_projection(mut self):
        """Index visible observations and fit the plot to the same bin edges.

        ``Plot.fit_to_data`` fits positional x values, while histogram bars
        use ``x2`` for their right edge. The final bar therefore needs an
        application-provided upper bound equal to the computed data maximum.
        """
        self.histogram_bin_by_key = Dict[Int, Int]()
        var parameters = self._histogram_parameters()
        if not parameters.valid:
            return
        for visible_index in range(self.data.visible_count()):
            var source = self.data.visible_source_index_at(visible_index)
            if self.data.value_is_valid(self.y_field, source):
                self.histogram_bin_by_key[self.data.key_at(source)] = (
                    self._histogram_bin_for_value(
                        self.data.value_at(self.y_field, source),
                        parameters.minimum,
                        parameters.width,
                    )
                )
        self.histogram_view.runtime.plot.set_x_domain(
            parameters.minimum,
            parameters.maximum,
        )
        var maximum_count: Float32 = 1.0
        if len(self.histogram_view.runtime.plot.series) > 0:
            for index in range(
                len(self.histogram_view.runtime.plot.series[0].points)
            ):
                var count = self.histogram_view.runtime.plot.series[0].points[index].y
                if count > maximum_count:
                    maximum_count = count
        self.histogram_view.runtime.plot.set_y_domain(0.0, maximum_count)

    def _histogram_selection_for_observations(
        self,
        observations: PlotSelection,
    ) -> PlotSelection:
        var result = PlotSelection()
        if observations.count() == 0:
            return result^
        if observations.count() == 1:
            var bin_index = self.histogram_bin_by_key.get(observations.key_at(0), -1)
            _ = result.add(bin_index)
            return result^
        # Selection keys are ordered. Emit bins in current table order even
        # when the observations were selected before the table was sorted.
        for visible_index in range(self.data.visible_count()):
            var key = self.data.visible_key_at(visible_index)
            if observations.contains(key):
                _ = result.add(self.histogram_bin_by_key.get(key, -1))
        return result^

    def _observations_for_histogram_selection(
        self,
        bins: PlotSelection,
        *,
        toggled_from: Optional[PlotSelection] = None,
    ) -> PlotSelection:
        var result = PlotSelection()
        if bins.count() == 0 and not toggled_from:
            return result^
        for visible_index in range(self.data.visible_count()):
            var key = self.data.visible_key_at(visible_index)
            var bin_index = self.histogram_bin_by_key.get(key, -1)
            var selected = bins.contains(bin_index)
            # Shift changes only the toggled bin. Other bins can be partly
            # selected, and observations with missing Y have no bin at all.
            if toggled_from and toggled_from.value().contains(bin_index) == selected:
                selected = self.data.is_selected_key(key)
            if selected:
                _ = result.add(key)
        return result^

    def _painted_histogram_bin(self, cursor: Point) -> Int:
        # Match the renderer's one-pixel minimum and back-to-front paint
        # order. Narrow Float32 ranges can give several bars the same X.
        ref plot = self.histogram_view.runtime.plot
        if not plot.plot_area.contains(cursor) or len(plot.series) == 0:
            return -1
        var baseline = plot.y_scale.map(0.0)
        ref points = plot.series[0].points
        for index in range(len(points) - 1, -1, -1):
            var bar = points[index]
            if not bar.has_x2 or bar.y <= 0:
                continue
            var anchor = plot.screen_point(bar)
            bar.x = bar.x2
            var edge = plot.screen_point(bar).x
            var left = min(anchor.x, edge)
            var width = max(abs(edge - anchor.x), Float32(1))
            if left <= cursor.x and cursor.x < left + width and anchor.y <= cursor.y and cursor.y <= baseline:
                return index
        return -1

    def _dispatch_histogram(mut self, event: Event) -> Bool:
        if event.kind != CLICK_KIND:
            return self.histogram_view.dispatch(event)
        var before = self.histogram_view.runtime.selection()
        var bin_index = self._painted_histogram_bin(event.position)
        var after: PlotSelection
        var changed = False
        if bin_index >= 0:
            # Keep the painted identity. Picking its anchor again can find
            # a different bin, including an empty one at the same position.
            after = PlotSelection()
            if (event.modifiers & MOD_SHIFT) != 0:
                after = before.clone()
                _ = after.toggle(bin_index)
            else:
                _ = after.add(bin_index)
        else:
            changed = self.histogram_view.dispatch(event)
            after = self.histogram_view.runtime.selection()
        var bins_changed = not self._selection_equal(before, after)
        var rows: PlotSelection
        if (event.modifiers & MOD_SHIFT) != 0:
            if not bins_changed:
                return changed
            rows = self._observations_for_histogram_selection(after, toggled_from=before^)
        else:
            # Even an unchanged highlight can replace a partial selection.
            rows = self._observations_for_histogram_selection(after)
        if rows.count() == self.data.selected_visible_count():
            var same = True
            for key in rows.keys:
                if not self.data.is_selected_key(key):
                    same = False
                    break
            if same:
                if bins_changed:
                    # A zero-count bar can have a hittable anchor but no rows.
                    self.histogram_view.set_linked_selection(
                        self._histogram_selection_for_observations(self.data.selected)
                    )
                return changed
        self._replace_visible_selection(rows)
        return True

    def _refresh_visuals(mut self):
        if not self.plot_rows.needs_projection(self.data, self.x_field, self.y_field):
            return
        # Painted bars bypass the plot's click handler. A filter or Y change
        # can give the same bin index to a different group of observations.
        if (
            self._selection_press == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID
            and self.plot_rows.needs_histogram_projection(self.data, self.y_field)
        ):
            self._press_retired = True
        var table = self.plot_rows.project(self.data, self.x_field, self.y_field)
        self.scatter_view.replace_spec(self._scatter_spec(), table)
        self.histogram_view.replace_spec(self._histogram_spec(), table)
        self._refresh_histogram_projection()
        var selection = self.data.selected.clone()
        self.scatter_view.set_linked_selection(selection)
        self.histogram_view.set_linked_selection(
            self._histogram_selection_for_observations(selection)
        )
        if self.table_offset < 0.0:
            self.table_offset = 0.0

    def _replace_visible_selection(mut self, selection: PlotSelection):
        var previous = self.data.selected.clone()
        self.data.clear_selection()
        # Plot runtimes only contain currently visible marks. Keep selected
        # keys that the active filter hides, then replace the visible part
        # with the plot's linked selection.
        for index in range(len(previous.keys)):
            var key = previous.keys[index]
            var source = self.data.source_index_for_key(key)
            var visible = False
            for visible_index in range(self.data.visible_count()):
                if self.data.visible_source_index_at(visible_index) == source:
                    visible = True
                    break
            if not visible:
                _ = self.data.select_key(key)
        for index in range(len(selection.keys)):
            _ = self.data.select_key(selection.keys[index])
        var linked = self.data.selected.clone()
        self.scatter_view.set_linked_selection(linked)
        self.histogram_view.set_linked_selection(
            self._histogram_selection_for_observations(linked)
        )
        self.status = String(
            "Selected ",
            self.data.selected_count(),
            " rows (",
            self.data.hidden_selected_count(),
            " hidden by filter)",
        )

    def _sync_model_selection(mut self):
        self._replace_visible_selection(self.scatter_view.runtime.selection())

    def _target_is_plot(self, event: Event, target: Int, bounds: Rect) -> Bool:
        if not (
            event.kind == CLICK_KIND
            or event.kind == POINTER_DOWN_KIND
            or event.kind == POINTER_MOVE_KIND
            or event.kind == DRAG_BEGIN_KIND
            or event.kind == DRAG_UPDATE_KIND
            or event.kind == DROP_KIND
            or event.kind == POINTER_UP_KIND
            or event.kind == POINTER_CANCEL_KIND
        ):
            return False
        if event.target == target:
            return True
        return event.target == -1 and bounds.contains(event.position)

    def _toggle_source_row(mut self, source: Int) -> Bool:
        if source < 0 or source >= self.data.row_count():
            return False
        var key = self.data.key_at(source)
        var selected = self.data.toggle_selected_key(key)
        var selection = self.data.selected.clone()
        self.scatter_view.set_linked_selection(selection)
        self.histogram_view.set_linked_selection(
            self._histogram_selection_for_observations(selection)
        )
        self.status = String(
            "Selected " if selected else "Deselected ",
            self.data.selected_count(),
            " rows (",
            self.data.hidden_selected_count(),
            " hidden by filter)",
        )
        return True

    def _selection_equal(self, left: PlotSelection, right: PlotSelection) -> Bool:
        if left.count() != right.count():
            return False
        for index in range(left.count()):
            if left.key_at(index) != right.key_at(index):
                return False
        return True

    def _handle_text_input(mut self, event: Event, input_id: Int) -> Bool:
        if event.target != input_id:
            return False
        var input = self.threshold_input
        if input_id == DATA_WORKBENCH_IMPORT_PATH_ID:
            input = self.import_path_input
        if event.kind == COMPOSITION_UPDATE_KIND:
            input.set_composition(event.text, event.selection_start, event.selection_end)
            if input_id == DATA_WORKBENCH_IMPORT_PATH_ID:
                self.import_path_input = input
            else:
                self.threshold_input = input
            return True
        if event.kind == COMPOSITION_END_KIND:
            if not input.has_composition():
                return False
            input.clear_composition()
        elif event.kind == TEXT_INPUT_KIND:
            var changed = (
                input.replace_text_range(
                    event.text,
                    event.replacement_start,
                    event.replacement_end,
                )
                if event.replacement_start >= 0 and event.replacement_end >= 0
                else input.insert_text(event.text)
            )
            if input_id == DATA_WORKBENCH_IMPORT_PATH_ID:
                self.import_path_input = input
            else:
                self.threshold_input = input
            return changed
        elif event.kind == KEY_DOWN_KIND:
            var handled = input.handle_key(event.key, event.modifiers)
            if input_id == DATA_WORKBENCH_IMPORT_PATH_ID:
                self.import_path_input = input
            else:
                # Selection, navigation and composition can require a redraw
                # without changing the filter, especially after Clear.
                var edited = input.text != self.threshold_input.text
                self.threshold_input = input
                if edited:
                    return self._apply_threshold()
            return handled
        else:
            return False
        if input_id == DATA_WORKBENCH_IMPORT_PATH_ID:
            self.import_path_input = input
        else:
            self.threshold_input = input
        return True

    def _apply_threshold(mut self) -> Bool:
        # Only finite fixed decimals can replace the current threshold.
        # Reject overflow instead of applying an infinite filter.
        var parsed = parse_decimal(self.threshold_input.text, allow_exponent=False)
        if not parsed.valid:
            self.status = String("Filter error: threshold must be numeric")
            return True
        var threshold = parsed.value
        if not self.data.set_filter(self.filter_field, threshold):
            self.status = String("Filter error: unknown field ", self.filter_field)
            return True
        self.table_offset = 0.0
        self._refresh_visuals()
        self.status = String(
            "Filter ",
            self.filter_field,
            " > ",
            threshold,
            " · ",
            self.data.visible_count(),
            " visible · ",
            self.data.hidden_selected_count(),
            " selected hidden",
        )
        return True

    def _cycle_x_field(mut self):
        var index = self.data.field_index(self.x_field)
        if index < 0:
            index = 0
        index = (index + 1) % self.data.field_count()
        self.x_field = self.data.field_name(index)
        if self.x_field == self.y_field and self.data.field_count() > 1:
            index = (index + 1) % self.data.field_count()
            self.x_field = self.data.field_name(index)
        self._refresh_visuals()
        self.status = String("X field: ", self.x_field)

    def _cycle_y_field(mut self):
        var index = self.data.field_index(self.y_field)
        if index < 0:
            index = 0
        index = (index + 1) % self.data.field_count()
        self.y_field = self.data.field_name(index)
        if self.x_field == self.y_field and self.data.field_count() > 1:
            index = (index + 1) % self.data.field_count()
            self.y_field = self.data.field_name(index)
        self._refresh_visuals()
        self.status = String("Y field: ", self.y_field)

    def _cycle_filter_field(mut self) -> Bool:
        var index = self.data.field_index(self.filter_field)
        if index < 0:
            index = 0
        index = (index + 1) % self.data.field_count()
        self.filter_field = self.data.field_name(index)
        if self.data.filter_is_active():
            return self._apply_threshold()
        self.status = String("Filter field: ", self.filter_field)
        return True

    def _export_svg(mut self, bounds: Rect):
        self.svg_markup = ""
        var safe_width = Int(bounds.width) if bounds.width > 1.0 else 1
        var safe_height = Int(bounds.height) if bounds.height > 1.0 else 1
        var renderer = SvgSceneRenderer(safe_width, safe_height)
        # Only changes to the mounted frame retire a pending brush. Project
        # the export at a local origin, then restore the plot before rendering.
        self.scatter_view.set_bounds(bounds)
        var local_bounds = Rect(0.0, 0.0, bounds.width, bounds.height)
        self.scatter_view.runtime.plot.set_bounds(local_bounds)
        var scene = self.scatter_view.build_scene()
        self.scatter_view.runtime.plot.set_bounds(bounds)
        self.scatter_view.invalidate_scene()
        try:
            renderer.render_scene(scene)
            self.svg_markup = renderer.markup()
            self.status = String(
                "SVG ready · ",
                self.svg_markup.count_codepoints(),
                " characters",
            )
        except e:
            self.status = String("SVG export error: ", e)

    def build(self, bounds: Rect) -> ColumnView:
        var root = ColumnView(bounds, 14.0, 8.0)
        root.set_clip_to_bounds(True)
        root.add_label(
            DATA_WORKBENCH_TITLE_ID,
            "Moxi Data Workbench",
            34.0,
        )
        root.add_label(DATA_WORKBENCH_STATUS_ID, self.status, 28.0)

        var fields = root.add_row(210, 0.0, 42.0, 4.0, 6.0)
        root.add_label_to(fields, DATA_WORKBENCH_X_LABEL_ID, "X", 36.0)
        root.add_button_to(fields, DATA_WORKBENCH_X_FIELD_ID, String(self.x_field), 36.0)
        root.add_label_to(fields, DATA_WORKBENCH_Y_LABEL_ID, "Y", 36.0)
        root.add_button_to(fields, DATA_WORKBENCH_Y_FIELD_ID, String(self.y_field), 36.0)
        root.add_label_to(fields, DATA_WORKBENCH_FILTER_LABEL_ID, "Filter", 36.0)
        root.add_button_to(fields, DATA_WORKBENCH_FILTER_FIELD_ID, String(self.filter_field), 36.0)
        var threshold = TextInputControl(
            DATA_WORKBENCH_THRESHOLD_ID,
            self.threshold_input.text,
            self.threshold_input.cursor,
            self.threshold_input.anchor,
            36.0,
        )
        threshold.set_composition(
            self.threshold_input.composition,
            self.threshold_input.composition_selection_start,
            self.threshold_input.composition_selection_end,
        )
        root.add_to(fields, threshold.node())
        root.add_button_to(fields, DATA_WORKBENCH_CLEAR_FILTER_ID, "Clear", 36.0)
        root.set_fixed_width(DATA_WORKBENCH_X_LABEL_ID, 24.0)
        root.set_fixed_width(DATA_WORKBENCH_Y_LABEL_ID, 24.0)
        root.set_fixed_width(DATA_WORKBENCH_FILTER_LABEL_ID, 54.0)
        root.set_fixed_width(DATA_WORKBENCH_THRESHOLD_ID, 140.0)
        root.set_fixed_width(DATA_WORKBENCH_CLEAR_FILTER_ID, 80.0)
        root.set_accessibility_label(DATA_WORKBENCH_THRESHOLD_ID, "Filter threshold, keep values greater than")

        var actions = root.add_row(220, 0.0, 42.0, 4.0, 6.0)
        root.add_label_to(actions, DATA_WORKBENCH_CSV_LABEL_ID, "CSV", 36.0)
        var import_path = TextInputControl(
            DATA_WORKBENCH_IMPORT_PATH_ID,
            self.import_path_input.text,
            self.import_path_input.cursor,
            self.import_path_input.anchor,
            36.0,
        )
        import_path.set_composition(
            self.import_path_input.composition,
            self.import_path_input.composition_selection_start,
            self.import_path_input.composition_selection_end,
        )
        root.add_to(actions, import_path.node())
        root.add_button_to(actions, DATA_WORKBENCH_IMPORT_ID, "Import path", 36.0)
        root.add_button_to(actions, DATA_WORKBENCH_SORT_ID, "Sort Y", 36.0)
        root.add_button_to(actions, DATA_WORKBENCH_EXPORT_CSV_ID, "Export selected CSV", 36.0)
        root.add_button_to(actions, DATA_WORKBENCH_EXPORT_SVG_ID, "Export scatter SVG", 36.0)
        root.set_fixed_width(DATA_WORKBENCH_CSV_LABEL_ID, 54.0)
        root.set_fixed_width(DATA_WORKBENCH_IMPORT_ID, 96.0)
        root.set_fixed_width(DATA_WORKBENCH_SORT_ID, 80.0)
        root.set_fixed_width(DATA_WORKBENCH_EXPORT_CSV_ID, 170.0)
        root.set_fixed_width(DATA_WORKBENCH_EXPORT_SVG_ID, 170.0)
        root.set_accessibility_label(DATA_WORKBENCH_IMPORT_PATH_ID, "Local CSV file path")

        var plot_height: Float32 = 252.0
        var plot_row = root.add_row(DATA_WORKBENCH_PLOT_ROW_ID, 0.0, plot_height, 0.0, 8.0)
        root.add_canvas_to(plot_row, DATA_WORKBENCH_SCATTER_CANVAS_ID, "Scatter plot", plot_height)
        root.add_canvas_to(plot_row, DATA_WORKBENCH_HISTOGRAM_CANVAS_ID, "Histogram", plot_height)
        root.set_min_width(DATA_WORKBENCH_SCATTER_CANVAS_ID, 260.0)
        root.set_min_width(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID, 260.0)
        var canvas_width = (bounds.width - 36.0) / 2.0
        root.set_preferred_width(DATA_WORKBENCH_SCATTER_CANVAS_ID, canvas_width)
        root.set_preferred_width(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID, canvas_width)

        root.add_label(
            DATA_WORKBENCH_TABLE_HEADER_ID,
            String(
                "Rows · ",
                self.data.visible_count(),
                " visible / ",
                self.data.row_count(),
                " total · ",
                self.data.selected_count(),
                " selected · ",
                self.data.hidden_selected_count(),
                " hidden",
            ),
            28.0,
        )

        var table_height: Float32 = bounds.height - 470.0
        if table_height < 150.0:
            table_height = 150.0
        var window = VirtualListState(
            self.data.visible_count(),
            DATA_WORKBENCH_TABLE_ROW_HEIGHT,
            2,
        )
        window.set_viewport(bounds.width, table_height)
        window.scroll.set_offset(0.0, self.table_offset)
        var rows = window.visible()
        var table = ColumnView(
            Rect(bounds.x, bounds.y, bounds.width, table_height), 0.0, 0.0
        )
        var table_builder = WorkbenchRowBuilder(self)
        # The enclosing portal lays out these fixed-height declarations.
        for index in range(rows.start, rows.end):
            var row_bounds = Rect(
                0.0, Float32(index) * rows.item_extent, bounds.width, rows.item_extent
            )
            table.add(table_builder.build(index, index, row_bounds))
        _ = root.add_portal(DATA_WORKBENCH_TABLE_PORTAL_ID, table_height, 0.0, 0.0, 0.0)
        root.add_component_view_to(
            DATA_WORKBENCH_TABLE_PORTAL_ID,
            DATA_WORKBENCH_TABLE_SLOT_ID,
            table,
            0,
            table_height,
        )
        root.set_accessibility_label(DATA_WORKBENCH_TABLE_PORTAL_ID, "Virtualized data table")
        root.layout()
        return root^

    def _is_table_scroll(self, event: Event, view: ColumnView) -> Bool:
        return event.kind == SCROLL_KIND and (
            event.target == DATA_WORKBENCH_TABLE_PORTAL_ID
            or view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID).contains(event.position)
        )

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        # App turns a captured release into a click when the same control ID
        # survives. A new dataset can reuse both the control and the row key.
        if event.kind == POINTER_DOWN_KIND:
            self._selection_press = -1
            self._press_retired = False
            if (
                event.target >= DATA_WORKBENCH_TABLE_ROW_BASE
                or event.target == DATA_WORKBENCH_SCATTER_CANVAS_ID
                or event.target == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID
            ):
                self._selection_press = event.target
                if event.target == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID:
                    self._histogram_press_bounds = view.bounds_for(event.target)
        elif (
            event.kind == POINTER_CANCEL_KIND
            or event.kind == POINTER_UP_KIND
            or event.kind == DROP_KIND
        ):
            self._selection_press = -1
            self._press_retired = False
        elif event.kind == CLICK_KIND and event.target == self._selection_press:
            self._selection_press = -1
            if event.target == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID:
                # Painted bars handle clicks outside PlotRuntime, so also
                # reject a release mapped through a different canvas frame.
                var old = self._histogram_press_bounds
                var current = view.bounds_for(event.target)
                if (
                    old.x != current.x or old.y != current.y
                    or old.width != current.width or old.height != current.height
                ):
                    self._press_retired = True
            if self._press_retired:
                self._press_retired = False
                return False

        if self._handle_text_input(event, DATA_WORKBENCH_THRESHOLD_ID):
            if event.kind == TEXT_INPUT_KIND:
                return self._apply_threshold()
            return True
        if self._handle_text_input(event, DATA_WORKBENCH_IMPORT_PATH_ID):
            return True

        if event.target >= DATA_WORKBENCH_TABLE_ROW_BASE and event.is_activation():
            return self._toggle_source_row(event.target - DATA_WORKBENCH_TABLE_ROW_BASE)

        if self._target_is_plot(
            event,
            DATA_WORKBENCH_SCATTER_CANVAS_ID,
            view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID),
        ):
            self.scatter_view.set_bounds(view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID))
            var before_selection = self.scatter_view.runtime.selection()
            var changed = self.scatter_view.dispatch(event)
            var after_selection = self.scatter_view.runtime.selection()
            if changed and not self._selection_equal(before_selection, after_selection):
                self._sync_model_selection()
            return changed
        if self._target_is_plot(
            event,
            DATA_WORKBENCH_HISTOGRAM_CANVAS_ID,
            view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID),
        ):
            self.histogram_view.set_bounds(view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID))
            return self._dispatch_histogram(event)

        if self._is_table_scroll(event, view):
            self.table_offset += event.scroll_delta.y
            if self.table_offset < 0.0:
                self.table_offset = 0.0
            var max_offset = Float32(self.data.visible_count()) * DATA_WORKBENCH_TABLE_ROW_HEIGHT - view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID).height
            if max_offset < 0.0:
                max_offset = 0.0
            if self.table_offset > max_offset:
                self.table_offset = max_offset
            self.status = String("Table offset ", self.table_offset)
            return True

        if not event.is_activation():
            return False
        if event.target == DATA_WORKBENCH_X_FIELD_ID:
            self._cycle_x_field()
            return True
        if event.target == DATA_WORKBENCH_Y_FIELD_ID:
            self._cycle_y_field()
            return True
        if event.target == DATA_WORKBENCH_FILTER_FIELD_ID:
            return self._cycle_filter_field()
        if event.target == DATA_WORKBENCH_CLEAR_FILTER_ID:
            self.data.clear_filter()
            self.table_offset = 0.0
            self._refresh_visuals()
            self.status = "Filter cleared"
            return True
        if event.target == DATA_WORKBENCH_IMPORT_ID:
            if self.import_path_input.text.count_codepoints() == 0:
                self.status = "Import error: enter a local CSV path"
            else:
                try:
                    _ = self.load_csv_text(read_workbench_csv(self.import_path_input.text))
                except e:
                    self.status = String("Import error: ", e)
            return True
        if event.target == DATA_WORKBENCH_SORT_ID:
            self.sort_descending = not self.sort_descending
            if not self.data.sort_visible(self.y_field, self.sort_descending):
                self.status = String("Sort error: unknown field ", self.y_field)
            else:
                self.table_offset = 0.0
                self.status = String(
                    "Sorted ",
                    self.y_field,
                    " descending" if self.sort_descending else " ascending",
                )
            return True
        if event.target == DATA_WORKBENCH_EXPORT_CSV_ID:
            self.selected_csv = self.data.export_selected_csv()
            var path = temporary_path("moxi-workbench-selected.csv")
            if self.import_path_input.text.count_codepoints() > 0:
                path = String(self.import_path_input.text, ".selected.csv")
            try:
                write_workbench_export(path, self.selected_csv)
                self.status = String("Saved ", self.data.selected_count(), " selected rows to ", path)
            except e:
                self.status = String("CSV export error: ", e)
            return True
        if event.target == DATA_WORKBENCH_EXPORT_SVG_ID:
            self._export_svg(view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID))
            if self.svg_markup.count_codepoints() > 0:
                var path = temporary_path("moxi-workbench-scatter.svg")
                if self.import_path_input.text.count_codepoints() > 0:
                    path = String(self.import_path_input.text, ".scatter.svg")
                try:
                    write_workbench_export(path, self.svg_markup)
                    self.status = String("Saved scatter SVG to ", path)
                except e:
                    self.status = String("SVG export error: ", e)
            return True
        return False

    def update_retained(mut self, event: Event, view: ColumnView) -> Bool:
        # The plot runtimes and table offset are retained in component state;
        # update() owns event routing so App.dispatch tests exercise one path.
        return False

    def clipboard_copy(mut self, target: Int, view: ColumnView) -> String:
        if target == DATA_WORKBENCH_THRESHOLD_ID:
            var copied = self.threshold_input.selected_text()
            self.threshold_input.clipboard = copied
            return copied
        if target == DATA_WORKBENCH_IMPORT_PATH_ID:
            var copied = self.import_path_input.selected_text()
            self.import_path_input.clipboard = copied
            return copied
        if target >= DATA_WORKBENCH_TABLE_ROW_BASE:
            var source = target - DATA_WORKBENCH_TABLE_ROW_BASE
            if source >= 0 and source < self.data.row_count():
                var copied = String("missing")
                if self.data.value_is_valid(self.y_field, source):
                    copied = String(self.data.value_at(self.y_field, source))
                return copied
        return ""

    def clipboard_cut(mut self, target: Int, view: ColumnView) -> String:
        if target == DATA_WORKBENCH_THRESHOLD_ID and self.threshold_input.cut_selection():
            _ = self._apply_threshold()
            return self.threshold_input.clipboard
        if target == DATA_WORKBENCH_IMPORT_PATH_ID and self.import_path_input.has_selection():
            _ = self.import_path_input.cut_selection()
            return self.import_path_input.clipboard
        return ""

    def clipboard_paste(
        mut self,
        target: Int,
        text: String,
        view: ColumnView,
    ) -> Bool:
        if text.count_codepoints() == 0:
            return False
        if target == DATA_WORKBENCH_THRESHOLD_ID:
            self.threshold_input.clipboard = text
            if not self.threshold_input.insert_text(text):
                return False
            _ = self._apply_threshold()
            return True
        if target == DATA_WORKBENCH_IMPORT_PATH_ID:
            self.import_path_input.clipboard = text
            return self.import_path_input.insert_text(text)
        return False

    def load_csv_text(mut self, contents: String) -> CsvLoadResult:
        var result = self.data.load_csv_text(contents)
        if result.accepted:
            self._press_retired = self._selection_press != -1
            # A captured release may still arrive after the import.
            self.scatter_view.runtime.brushing = False
            self.x_field = self.data.field_name(0)
            self.y_field = self.data.field_name(1) if self.data.field_count() > 1 else self.x_field
            self.filter_field = self.data.field_name(0)
            self.threshold_input = TextInputState("0.0")
            self.table_offset = 0.0
            self._refresh_visuals()
            self.status = String(
                "Loaded CSV · ",
                result.rows,
                " rows · ",
                result.columns,
                " numeric fields",
            )
        else:
            self.status = String("Import error: ", result.message)
        return result

    def visible_row_count(self) -> Int:
        return self.data.visible_count()

    def total_row_count(self) -> Int:
        return self.data.row_count()

    def selected_row_count(self) -> Int:
        return self.data.selected_count()

    def hidden_selected_row_count(self) -> Int:
        return self.data.hidden_selected_count()

    def table_scroll_offset(self) -> Float32:
        return self.table_offset

    def selected_csv_text(self) -> String:
        return self.selected_csv

    def svg_text(self) -> String:
        return self.svg_markup

    def status_text(self) -> String:
        return self.status

    def scatter_scene(mut self, bounds: Rect) -> Scene:
        self.scatter_view.set_bounds(bounds)
        return self.scatter_view.build_scene()

    def histogram_scene(mut self, bounds: Rect) -> Scene:
        self.histogram_view.set_bounds(bounds)
        return self.histogram_view.build_scene()

    def refresh_plot_scenes(mut self, scatter_bounds: Rect, histogram_bounds: Rect) -> Int:
        """Refresh both retained layers and return the number rebuilt."""
        self._refresh_visuals()
        var scatter_changed = self.scatter_view.refresh_scene(scatter_bounds)
        var histogram_changed = self.histogram_view.refresh_scene(histogram_bounds)
        return Int(scatter_changed) + Int(histogram_changed)

    def retained_plot_scene(self) -> Scene:
        """Compose the refreshed layers into the host's single paint pass."""
        var result = Scene()
        self.scatter_view.append_retained_scene(result, DATA_WORKBENCH_SCATTER_CANVAS_ID)
        self.histogram_view.append_retained_scene(result, DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
        return result^

    def combined_scene(mut self, scatter_bounds: Rect, histogram_bounds: Rect) -> Scene:
        """Build a fresh combined scene for hosts and reference replays."""
        var result = Scene()
        var scatter = self.scatter_scene(scatter_bounds)
        result.append_clipped(scatter, DATA_WORKBENCH_SCATTER_CANVAS_ID, scatter_bounds)
        var histogram = self.histogram_scene(histogram_bounds)
        result.append_clipped(histogram, DATA_WORKBENCH_HISTOGRAM_CANVAS_ID, histogram_bounds)
        return result^

    def scene(mut self, bounds: Rect) -> Scene:
        return self.scatter_scene(bounds)
