"""Measure a mounted threshold edit on an already-filtered, sorted table."""

from std.time import perf_counter_ns
from moxi import (
    ACTION_PRESS, App, Event, Rect, SemanticActionEvent, SoftwareSceneRenderer,
    TextInputEvent, scene_from_paint, test_check,
)
from moxi_demo.data_workbench import (
    DATA_WORKBENCH_HISTOGRAM_CANVAS_ID, DATA_WORKBENCH_SCATTER_CANVAS_ID,
    DATA_WORKBENCH_SORT_ID, DATA_WORKBENCH_THRESHOLD_ID, DataWorkbenchState,
)
from moxi_demo.workbench_data import make_workbench_fixture


def threshold_event(text: String) -> Event:
    var event = Event(TextInputEvent(text, 0, 4))
    event.set_target(DATA_WORKBENCH_THRESHOLD_ID)
    return event


def run(size: Int) raises:
    var data = make_workbench_fixture(size)
    test_check(data.select_key(6) and data.select_key(7))
    var app = App[DataWorkbenchState](DataWorkbenchState(data), Rect(0, 0, 1180, 820))
    test_check(app.dispatch(Event(SemanticActionEvent(DATA_WORKBENCH_SORT_ID, ACTION_PRESS))))
    test_check(app.dispatch(threshold_event("3.50")))
    var renderer = SoftwareSceneRenderer(1180, 820)
    for edit in range(8):
        var narrow = edit % 2 == 0
        var event = threshold_event("4.50" if narrow else "3.50")
        var start = perf_counter_ns()
        var changed = app.dispatch(event)
        var dispatch_ns = perf_counter_ns() - start
        test_check(changed)
        # Time the same retained and plot raster passes as the workbench
        # software benchmark. Keep both pixel checksums outside the timers.
        start = perf_counter_ns()
        renderer.render_scene(scene_from_paint(app.paint()))
        var render_ns = perf_counter_ns() - start
        var controls = renderer.checksum()
        start = perf_counter_ns()
        renderer.render_scene(app.component.combined_scene(
            app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID),
            app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID),
        ))
        render_ns += perf_counter_ns() - start
        var plots = renderer.checksum()
        test_check(app.component.sort_descending)
        test_check(app.component.selected_row_count() == 2)
        test_check(app.component.hidden_selected_row_count() == Int(narrow))
        if edit >= 2:
            print("filter_ns", size, edit, dispatch_ns, render_ns)
            print("result", size, edit, app.component.visible_row_count(),
                  app.component.hidden_selected_row_count(), controls, plots)


def main() raises:
    run(1000)
    run(10000)
