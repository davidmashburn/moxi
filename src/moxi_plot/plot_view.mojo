"""Composable plot view boundary for Moxi layout and event hosts."""

from moxi.accessibility import AccessibilitySnapshot, Semantics, ROLE_TABLE, ROLE_LABEL
from moxi.component import Component
from moxi.column_view import ColumnView
from moxi.event import (
    CLICK_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    SCROLL_KIND,
    TOUCH_BEGIN_KIND,
    TOUCH_END_KIND,
    TOUCH_UPDATE_KIND,
    Event,
)
from moxi.geometry import Rect
from moxi.execution import ExecutionWorkCounters, LocalizedExecution
from .plot_data import PlotDataSnapshot, PlotDataTable
from .plot_theme import PlotTheme
from .plot_runtime import PlotRuntime, _PlotDispatchResult
from moxi.plot_render import PlotRenderPacket
from moxi.plot_selection import PlotSelection
from .plot_series import PlotHit
from .plot_spec import PlotSpec, plot_from_spec
from .plot_marks import PLOT_PARALLEL, PLOT_BUMP, PLOT_ARC_DIAGRAM
from .plot_wave_b import _wave_b
from .plot_spec_types import PlotLayoutVersion
from .plot_layout_c import _wave_c
from .plot_data import COLUMN_STRING, COLUMN_CATEGORY
from moxi.scene import Scene


comptime PLOT_VIEW_CANVAS_ID = 1


def _wave_b_spec(spec: PlotSpec) -> Bool:
    return len(spec.layers) == 1 and spec.layers[0].layout_version.value == PlotLayoutVersion.SPECIALIZED.value and _wave_b(spec.layers[0].mark)


def _catalog_trace_spec(spec: PlotSpec) -> Bool:
    if len(spec.layers) != 1 or spec.layers[0].layout_version.value != PlotLayoutVersion.SPECIALIZED.value:
        return False
    var mark = spec.layers[0].mark
    return mark == PLOT_PARALLEL or mark == PLOT_BUMP or mark == PLOT_ARC_DIAGRAM


def _validate_replacement(spec: PlotSpec) -> Bool:
    """Whether this recipe needs source validation before replacing snapshots."""
    # Wave C recipes validate the whole source, including mesh topology.
    for layer in spec.layers:
        if layer.layout_version.value == PlotLayoutVersion.SPECIALIZED.value and _wave_c(layer.mark):
            return True
    return (
        spec.transform_count() > 0
        or spec.facet_row != ""
        or spec.facet_column != ""
        or _wave_b_spec(spec)
        or _catalog_trace_spec(spec)
    )


struct PlotView(Component):
    """Compile a ``PlotSpec`` and own its interactive runtime state.

    A plot is a scene-producing child rather than a ``ColumnView`` component,
    so it cannot be put directly into ``TypedSubtreeExecutor``. It still uses
    the same localized dependency scheduler: the view owns one execution
    scope, source/spec changes enqueue a dirty token, and a host explicitly
    consumes that token with ``rebuild_if_dirty()``. The existing
    ``replace_*`` methods remain eager compatibility shims over that boundary.
    """

    var _theme: PlotTheme
    var runtime: PlotRuntime
    var data: PlotDataSnapshot
    var spec: PlotSpec
    var specification_version: Int
    var execution: LocalizedExecution
    var reactive_component_id: Int
    var reactive_scope_id: Int
    var pending_data: PlotDataSnapshot
    var pending_spec: PlotSpec
    var pending_data_valid: Bool
    var pending_spec_valid: Bool
    var _retained_scene: Scene
    var _scene_dirty: Bool
    var _scene_plot_revision: Int

    def __init__(
        out self,
        spec: PlotSpec,
        data: PlotDataTable,
        bounds: Rect,
        component_id: Int = 0,
        scope_id: Int = 0,
        theme: PlotTheme = PlotTheme(),
    ):
        self._theme = theme
        self.runtime = PlotRuntime(bounds)
        self.data = data.snapshot()
        self.spec = spec.clone()
        self.runtime.plot = plot_from_spec(self.spec, self.data.table, bounds, self._theme)
        self.runtime.configure(self.spec)
        self.specification_version = spec.version
        self.execution = LocalizedExecution()
        self.reactive_component_id = component_id if component_id >= 0 else 0
        self.reactive_scope_id = scope_id if scope_id >= 0 else 0
        var empty_pending_data = PlotDataTable()
        self.pending_data = PlotDataSnapshot(empty_pending_data)
        self.pending_spec = PlotSpec()
        self.pending_data_valid = False
        self.pending_spec_valid = False
        self._retained_scene = Scene()
        self._scene_dirty = True
        self._scene_plot_revision = 0
        _ = self.execution.add_scope(self.reactive_scope_id)
        _ = self.execution.add_dependency(
            self.reactive_component_id,
            self.reactive_scope_id,
        )

    def __init__(out self, *, copy: Self):
        """Copy the declarative boundary without sharing mutable buffers."""
        self._theme = copy._theme
        var bounds = copy.runtime.plot.bounds
        self.runtime = PlotRuntime(bounds)
        self.data = copy.data.clone()
        self.spec = copy.spec.clone()
        self.runtime.plot = plot_from_spec(
            self.spec,
            self.data.table,
            bounds,
            self._theme,
        )
        self.runtime.configure(self.spec)
        self.specification_version = copy.specification_version
        self.execution = LocalizedExecution()
        self.reactive_component_id = copy.reactive_component_id
        self.reactive_scope_id = copy.reactive_scope_id
        var empty_pending_data = PlotDataTable()
        self.pending_data = PlotDataSnapshot(empty_pending_data)
        self.pending_spec = PlotSpec()
        self.pending_data_valid = copy.pending_data_valid
        self.pending_spec_valid = copy.pending_spec_valid
        self._retained_scene = Scene()
        self._scene_dirty = True
        self._scene_plot_revision = 0
        if self.pending_data_valid:
            self.pending_data = copy.pending_data.clone()
        if self.pending_spec_valid:
            self.pending_spec = copy.pending_spec.clone()
        _ = self.execution.add_scope(self.reactive_scope_id)
        _ = self.execution.add_dependency(
            self.reactive_component_id,
            self.reactive_scope_id,
        )
        if self.pending_data_valid or self.pending_spec_valid:
            _ = self.execution.invalidate_scope(self.reactive_scope_id)

    def dispatch(mut self, event: Event) -> Bool:
        """Forward a backend-neutral event and report whether state changed."""
        return self._dispatch_result(event).scene_changed

    def _dispatch_result(mut self, event: Event) -> _PlotDispatchResult:
        var result = self.runtime._dispatch_result(event)
        self._scene_dirty = self._scene_dirty or result.scene_changed
        return result

    def build(self, bounds: Rect) -> ColumnView:
        """Build a canvas host so the plot can use Moxi's component runtime."""
        var root = ColumnView(bounds, 0.0, 0.0)
        root.add_canvas(PLOT_VIEW_CANVAS_ID, self.spec.title, bounds.height)
        root.layout()
        return root^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        """Dispatch through the component contract used by Moxi reactivity."""
        return self._update_result(event, view).scene_changed

    def _update_result(mut self, event: Event, view: ColumnView) -> _PlotDispatchResult:
        var canvas = view.bounds_for(PLOT_VIEW_CANVAS_ID)
        var pointer_event = (
            event.kind == CLICK_KIND
            or event.kind == POINTER_DOWN_KIND
            or event.kind == POINTER_MOVE_KIND
            or event.kind == POINTER_UP_KIND
            or event.kind == POINTER_CANCEL_KIND
            or event.kind == DRAG_BEGIN_KIND
            or event.kind == DRAG_UPDATE_KIND
            or event.kind == DROP_KIND
            or event.kind == SCROLL_KIND
            or event.kind == TOUCH_BEGIN_KIND
            or event.kind == TOUCH_UPDATE_KIND
            or event.kind == TOUCH_END_KIND
        )
        if pointer_event:
            if event.target != -1 and event.target != PLOT_VIEW_CANVAS_ID:
                return _PlotDispatchResult()
            if event.target == -1 and not canvas.contains(event.position):
                # An untargeted release outside ends the gesture without
                # committing a selection. Dispatch also retires its overlay.
                if (
                    event.kind == POINTER_CANCEL_KIND
                    or event.kind == POINTER_UP_KIND
                    or event.kind == DROP_KIND
                    or event.kind == TOUCH_END_KIND
                ):
                    var cancel = event
                    cancel.kind = POINTER_CANCEL_KIND
                    return self._dispatch_result(cancel)
                return _PlotDispatchResult()
        self.set_bounds(canvas)
        return self._dispatch_result(event)

    def update_retained(mut self, event: Event, view: ColumnView) -> Bool:
        """Update the scene without rebuilding its stable canvas host."""
        # Falling through to update would deliver a consumed release twice.
        var result = self._update_result(event, view)
        return result.scene_changed or result.consumed

    def build_scene(self) -> Scene:
        """Build the current renderer-neutral scene."""
        return self.runtime.build_scene()

    def invalidate_scene(mut self):
        """Mark the retained scene stale after editing the runtime directly."""
        self._scene_dirty = True

    def refresh_scene(mut self, bounds: Rect) -> Bool:
        """Refresh this plot's retained scene and report whether it changed.

        Compose the retained output with ``append_retained_scene``. Changes
        through PlotView are tracked automatically. Call ``invalidate_scene``
        after changing the accessible runtime directly.
        """
        self.set_bounds(bounds)
        if not self._scene_dirty and self._scene_plot_revision == self.runtime.plot.revision:
            return False
        self._retained_scene = self.build_scene()
        self._scene_dirty = False
        self._scene_plot_revision = self.runtime.plot.revision
        return True

    def append_retained_scene(self, mut target: Scene, clip_id: Int):
        """Compose the output of the most recent ``refresh_scene`` call."""
        target.append_clipped(self._retained_scene, clip_id, self.runtime.plot.bounds)

    def set_linked_selection(mut self, selection: PlotSelection):
        """Project a shared selection onto this plot's stable row keys."""
        self.runtime.set_linked_selection(selection)
        self.invalidate_scene()

    def scene(mut self, bounds: Rect) -> Scene:
        """Update the plot viewport and return its current scene."""
        self.set_bounds(bounds)
        return self.build_scene()

    def build_render_packet(mut self) -> PlotRenderPacket:
        """Expose the optional dense-mark packet for a capable host."""
        return self.runtime.build_render_packet()

    def build_chrome_scene(self) -> Scene:
        """Build plot chrome for hosts that draw the packet separately."""
        return self.runtime.build_chrome_scene()

    def build_overlay_scene(self) -> Scene:
        """Build transient interaction text after a packet is drawn."""
        return self.runtime.build_overlay_scene()

    def accessibility(self) -> AccessibilitySnapshot:
        """Return the current semantic plot subtree."""
        var snapshot=self.runtime.accessibility()
        for layer in self.spec.layers:
            if layer.layout_version.value != PlotLayoutVersion.SPECIALIZED.value or not _wave_c(layer.mark): continue
            var table=Semantics(800000,ROLE_TABLE,"Source data")
            table.parent_id=1
            table.value=self.data.table.csv()
            snapshot.append(table)
            for i in range(self.data.row_count()):
                var row=Semantics(800001+i,ROLE_LABEL,String("Source key ",self.data.key_at(i)))
                row.parent_id=800000
                var value=String()
                for column_index in range(len(self.data.table.columns)):
                    if value!="": value+="; "
                    value+=self.data.table.columns[column_index].name+"="
                    if self.data.table.columns[column_index].kind==COLUMN_STRING or self.data.table.columns[column_index].kind==COLUMN_CATEGORY: value+=self.data.table.string_field_at(self.data.table.columns[column_index].name,i)
                    else: value+=String(self.data.table.float_field_at(self.data.table.columns[column_index].name,i))
                row.value=value
                snapshot.append(row)
        return snapshot^

    def set_bounds(mut self, bounds: Rect):
        if (
            self.runtime.plot.bounds.x == bounds.x
            and self.runtime.plot.bounds.y == bounds.y
            and self.runtime.plot.bounds.width == bounds.width
            and self.runtime.plot.bounds.height == bounds.height
        ):
            return
        self.invalidate_scene()
        # Press positions are in screen coordinates. Even when the geometry
        # can be reused, a new frame changes the data under the old press.
        self.runtime.retire_pointer()
        if _wave_b_spec(self.spec) or (_catalog_trace_spec(self.spec) and self.spec.layers[0].mark == PLOT_ARC_DIAGRAM):
            var selection = self.runtime.selection()
            var previous = self.runtime.plot^
            self.runtime.plot = plot_from_spec(self.spec, self.data.table, bounds, self._theme)
            # Fitted radial domains encode the frame aspect. Reusing them
            # stretches circles after resize. Preserve user viewports as a pair.
            if not previous._has_fitted_radial_domain():
                self.runtime.plot.set_x_domain(previous.x_scale.data_min, previous.x_scale.data_max)
                self.runtime.plot.set_y_domain(previous.y_scale.data_min, previous.y_scale.data_max)
            for series_index in range(len(self.runtime.plot.series)):
                for previous_index in range(len(previous.series)):
                    if previous.series[previous_index].id == self.runtime.plot.series[series_index].id:
                        self.runtime.plot.series[series_index].visible = previous.series[previous_index].visible
            self.runtime.set_linked_selection(selection)
            # The old hover references geometry that has been replaced.
            self.runtime.hovered = PlotHit()
            self.runtime.index_revision = -1
            self.runtime.packet_cache_valid = False
            self.runtime.cached_packet_revision = -1
        else:
            self.runtime.plot.set_bounds(bounds)

    def replace_spec(mut self, spec: PlotSpec, data: PlotDataTable):
        """Eagerly replace the source; invalid traces and transform inputs preserve state."""
        if _validate_replacement(spec):
            var candidate = spec.clone()
            if not candidate.validate_data(data):
                return
        self._clear_pending()
        _ = self.invalidate_reactive()
        _ = self.execution.take_dirty(self.reactive_component_id)
        self._replace_compiled(spec, data)
        _ = self.execution.clear_scope(self.reactive_scope_id)

    def _replace_compiled(mut self, spec: PlotSpec, data: PlotDataTable):
        """Commit a source/spec snapshot after scheduler dirty consumption."""
        self.runtime.retire_pointer()
        self.data = data.snapshot()
        self.spec = spec.clone()
        var bounds = self.runtime.plot.bounds
        self.runtime.plot = plot_from_spec(self.spec, self.data.table, bounds, self._theme)
        self.runtime.configure(self.spec)
        self.runtime.clear_selection()
        self.runtime.hovered = PlotHit()
        self.runtime.index_revision = -1
        self.runtime.packet_cache_valid = False
        self.runtime.cached_packet_revision = -1
        self.specification_version = spec.version
        self.invalidate_scene()

    def _clear_pending(mut self):
        """Release deferred snapshots after a local commit."""
        var empty_pending_data = PlotDataTable()
        self.pending_data = PlotDataSnapshot(empty_pending_data)
        self.pending_spec = PlotSpec()
        self.pending_data_valid = False
        self.pending_spec_valid = False

    def invalidate_reactive(mut self) -> Bool:
        """Invalidate this plot's localized dependency scope."""
        return self.execution.invalidate_scope(self.reactive_scope_id)

    def reactive_dirty(self) -> Bool:
        """Return whether the plot has an unconsumed local invalidation."""
        return self.execution.component_is_dirty(self.reactive_component_id)

    def request_spec(mut self, spec: PlotSpec, data: PlotDataTable) -> Bool:
        """Queue a declarative source replacement for a later local rebuild."""
        if _validate_replacement(spec):
            var candidate = spec.clone()
            if not candidate.validate_data(data):
                return False
        self.pending_spec = spec.clone()
        self.pending_data = data.snapshot()
        self.pending_spec_valid = True
        self.pending_data_valid = True
        return self.invalidate_reactive()

    def request_data(mut self, data: PlotDataTable) -> Bool:
        """Queue changed data and invalidate without compiling immediately."""
        if not self.pending_data_valid and self.data.table._matches(data):
            return False
        var candidate = self.pending_spec.clone() if self.pending_spec_valid else self.spec.clone()
        if _validate_replacement(candidate) and not candidate.validate_data(data):
            return False
        self.pending_data = data.snapshot()
        self.pending_data_valid = True
        return self.invalidate_reactive()

    def rebuild_if_dirty(mut self) -> Bool:
        """Consume this plot's dirty token and commit any queued snapshots."""
        if not self.reactive_dirty():
            return False

        var changed = self.pending_spec_valid or (
            self.pending_data_valid and not self.data.table._matches(self.pending_data.table)
        )
        if changed:
            _ = self.execution.take_dirty(self.reactive_component_id)
            var next_spec = self.pending_spec.clone() if self.pending_spec_valid else self.spec.clone()
            var next_data = self.pending_data.table
            self._replace_compiled(next_spec, next_data)
        else:
            _ = self.execution.discard_dirty(self.reactive_component_id)

        self._clear_pending()
        _ = self.execution.clear_scope(self.reactive_scope_id)
        return changed

    def replace_data(mut self, data: PlotDataTable) -> Bool:
        """Eagerly commit changed data without retaining a pending copy."""
        # Reapplying the current source can cancel a queued data change.
        # Validate that operation too, even if the original mesh was invalid.
        var same = self.data.table._matches(data)
        if same and (not self.pending_data_valid or self.pending_spec_valid):
            return False
        if _validate_replacement(self.spec):
            var candidate = self.spec.clone()
            if not candidate.validate_data(data):
                return False
        if same:
            self._clear_pending()
            _ = self.execution.discard_dirty(self.reactive_component_id)
            _ = self.execution.clear_scope(self.reactive_scope_id)
            return False
        self._clear_pending()
        _ = self.invalidate_reactive()
        _ = self.execution.take_dirty(self.reactive_component_id)
        var current_spec = self.spec.clone()
        self._replace_compiled(current_spec, data)
        _ = self.execution.clear_scope(self.reactive_scope_id)
        return True

    def reactive_work_counters(self) -> ExecutionWorkCounters:
        """Expose localized invalidation/build accounting for hosts and tests."""
        return self.execution.work_counters()

    def reset_view(mut self):
        """Fit the current viewport to the current source data."""
        self.runtime.plot.reset_view()

    def clear_hover(mut self):
        """Clear transient hover state without changing selection."""
        self.runtime.hovered = PlotHit()
        self.invalidate_scene()

    def selected_count(self) -> Int:
        return self.runtime.selected_count()

    def clear_selection(mut self):
        self.runtime.clear_selection()
        self.invalidate_scene()

    def data_table_csv(self) -> String:
        """Return the source table as a non-visual accessibility fallback."""
        return self.data.table.csv()


struct PlotControl(Component):
    """Naming-compatible control wrapper for hosts that prefer a control API."""

    var view: PlotView

    def __init__(
        out self,
        spec: PlotSpec,
        data: PlotDataTable,
        bounds: Rect,
        theme: PlotTheme = PlotTheme(),
    ):
        self.view = PlotView(spec, data, bounds, theme=theme)

    def dispatch(mut self, event: Event) -> Bool:
        return self.view.dispatch(event)

    def build(self, bounds: Rect) -> ColumnView:
        return self.view.build(bounds)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return self.view.update(event, view)

    def update_retained(mut self, event: Event, view: ColumnView) -> Bool:
        return self.view.update_retained(event, view)

    def build_scene(self) -> Scene:
        return self.view.build_scene()

    def scene(mut self, bounds: Rect) -> Scene:
        return self.view.scene(bounds)

    def build_render_packet(mut self) -> PlotRenderPacket:
        return self.view.build_render_packet()

    def build_chrome_scene(self) -> Scene:
        return self.view.build_chrome_scene()

    def build_overlay_scene(self) -> Scene:
        return self.view.build_overlay_scene()

    def accessibility(self) -> AccessibilitySnapshot:
        return self.view.accessibility()

    def replace_spec(mut self, spec: PlotSpec, data: PlotDataTable):
        self.view.replace_spec(spec, data)

    def request_spec(mut self, spec: PlotSpec, data: PlotDataTable) -> Bool:
        return self.view.request_spec(spec, data)

    def replace_data(mut self, data: PlotDataTable) -> Bool:
        return self.view.replace_data(data)

    def request_data(mut self, data: PlotDataTable) -> Bool:
        return self.view.request_data(data)

    def rebuild_if_dirty(mut self) -> Bool:
        return self.view.rebuild_if_dirty()

    def reactive_dirty(self) -> Bool:
        return self.view.reactive_dirty()

    def reactive_work_counters(self) -> ExecutionWorkCounters:
        return self.view.reactive_work_counters()
