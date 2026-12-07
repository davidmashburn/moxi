"""Measure mounted row activation with exactly one selected row at a time."""

from std.collections import List
from std.time import perf_counter_ns
from moxi import App, Rect, PlotSelection, Event, SemanticActionEvent, ACTION_PRESS, test_check
from moxi_demo.data_workbench import (
    DataWorkbenchState, DATA_WORKBENCH_SORT_ID, DATA_WORKBENCH_TABLE_ROW_BASE,
)
from moxi_demo.workbench_data import make_workbench_fixture


def activate(mut app: App[DataWorkbenchState], target: Int):
    test_check(app.dispatch(Event(SemanticActionEvent(target, ACTION_PRESS))))


def check_rows(app: App[DataWorkbenchState], selected_source: Int, bounds: Rect):
    # Rebuild all declarations outside the timed section. Independently derive
    # each expected marker from the event's source ID, including deselection.
    var full = app.component.build(bounds)
    var rows = 0
    var selected_rows = 0
    for node in app.view.children:
        if node.id < DATA_WORKBENCH_TABLE_ROW_BASE:
            continue
        var source = node.id - DATA_WORKBENCH_TABLE_ROW_BASE
        var selected = source == selected_source
        test_check(node.text.startswith("●" if selected else "○"))
        var found = False
        for expected in full.children:
            if expected.id == node.id:
                test_check(node.text == expected.text)
                test_check(node.style.fill.red == expected.style.fill.red)
                test_check(node.style.fill.green == expected.style.fill.green)
                test_check(node.style.fill.blue == expected.style.fill.blue)
                test_check(node.style.fill.alpha == expected.style.fill.alpha)
                found = True
                break
        test_check(found)
        rows += 1
        selected_rows += Int(selected)
    var full_rows = 0
    for node in full.children:
        if node.id >= DATA_WORKBENCH_TABLE_ROW_BASE:
            full_rows += 1
    test_check(rows == full_rows)
    test_check(rows > 1 and selected_rows == Int(selected_source >= 0))
    test_check(app.component.selected_row_count() == selected_rows)
    var scatter = app.component.scatter_view.runtime.selection()
    var histogram = app.component.histogram_view.runtime.selection()
    test_check(scatter.count() == selected_rows and histogram.count() == selected_rows)
    if selected_source >= 0:
        test_check(scatter.contains(app.component.data.key_at(selected_source)))


def measure_stages(mut state: DataWorkbenchState, size: Int):
    var observations = List[PlotSelection]()
    var bins = List[PlotSelection]()
    for i in range(2):
        var single = PlotSelection()
        _ = single.add(state.data.visible_key_at(i))
        bins.append(state._histogram_selection_for_observations(single))
        observations.append(single^)
    comptime batch = 32
    for repetition in range(6):
        var checksum = 0
        var start = perf_counter_ns()
        for i in range(batch):
            var projected = state._histogram_selection_for_observations(observations[i % 2])
            checksum += projected.key_at(0)
        var project_ns = (perf_counter_ns() - start) // batch
        test_check(checksum == (bins[0].key_at(0) + bins[1].key_at(0)) * (batch // 2))
        start = perf_counter_ns()
        for i in range(batch):
            state.scatter_view.runtime.set_linked_selection(observations[i % 2])
            state.histogram_view.runtime.set_linked_selection(bins[i % 2])
        var apply_ns = (perf_counter_ns() - start) // batch
        test_check(state.scatter_view.runtime.selection().keys == observations[1].keys)
        start = perf_counter_ns()
        state._refresh_visuals()
        var refresh_ns = perf_counter_ns() - start
        if repetition > 0:
            print("project_ns", size, project_ns)
            print("apply_ns", size, apply_ns)
            print("refresh_ns", size, refresh_ns)


def run(size: Int):
    var bounds = Rect(0, 0, 1180, 820)
    var app = App[DataWorkbenchState](DataWorkbenchState(make_workbench_fixture(size)), bounds)
    activate(app, DATA_WORKBENCH_SORT_ID)
    for repetition in range(6):
        var source = app.component.data.visible_source_index_at(repetition % 2)
        var target = DATA_WORKBENCH_TABLE_ROW_BASE + source
        var start = perf_counter_ns()
        activate(app, target)
        var elapsed = perf_counter_ns() - start
        check_rows(app, source, bounds)
        if repetition > 0:
            print("select_ns", size, elapsed)
        activate(app, target)
        check_rows(app, -1, bounds)
    measure_stages(app.component, size)


def main():
    run(100)
    run(1000)
    run(10000)
