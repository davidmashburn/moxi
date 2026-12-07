"""Check mounted fixed-height windows and isolate table setup cost."""

from std.collections import List
from std.time import perf_counter_ns
from moxi import (
    ACTION_PRESS, App, Event, Point, Rect, ScrollEvent, SemanticActionEvent,
    TextInputEvent, VirtualListState, VirtualRecycler, test_check,
)
from moxi_demo.data_workbench import (
    DATA_WORKBENCH_SORT_ID, DATA_WORKBENCH_TABLE_PORTAL_ID,
    DATA_WORKBENCH_TABLE_ROW_BASE, DATA_WORKBENCH_TABLE_ROW_HEIGHT,
    DATA_WORKBENCH_THRESHOLD_ID, DataWorkbenchState,
)
from moxi_demo.workbench_data import make_workbench_fixture


def check_window(app: App[DataWorkbenchState], label: String):
    var count = app.component.visible_row_count()
    var oracle = VirtualRecycler(count, DATA_WORKBENCH_TABLE_ROW_HEIGHT, 2)
    var portal = app.view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID)
    _ = oracle.update(app.component.table_offset, portal.height, portal.width)
    var rows = 0
    print("window", label, count, app.component.table_offset, oracle.active_count())
    for node in app.view.children:
        if node.id < DATA_WORKBENCH_TABLE_ROW_BASE:
            continue
        test_check(rows < oracle.active_count())
        var slot = oracle.active_slot(rows)
        var source = app.component.data.visible_source_index_at(slot.index)
        test_check(node.id == DATA_WORKBENCH_TABLE_ROW_BASE + source)
        # Compare these records from the two builds for exact mounted parity.
        print("row", node.id, node.bounds.x, node.bounds.y, node.bounds.width,
              node.bounds.height, node.text, node.semantics.value)
        rows += 1
    test_check(rows == oracle.active_count())


def scroll_to(mut app: App[DataWorkbenchState], offset: Float32):
    var portal = app.view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID)
    var event = Event(ScrollEvent(
        Point(portal.x + 2.0, portal.y + 2.0),
        Point(0.0, offset - app.component.table_offset),
    ))
    test_check(app.dispatch(event))


def check_positions(mut app: App[DataWorkbenchState], label: String):
    check_window(app, label + " top")
    var middle = Float32(app.component.visible_row_count() // 2) * DATA_WORKBENCH_TABLE_ROW_HEIGHT
    scroll_to(app, middle)
    check_window(app, label + " middle")
    scroll_to(app, middle + 0.5)
    check_window(app, label + " fractional")
    scroll_to(app, 1e7)
    check_window(app, label + " end")


def check_mounted():
    var app = App[DataWorkbenchState](
        DataWorkbenchState(make_workbench_fixture(1000)), Rect(12, 8, 1180, 806)
    )
    check_positions(app, "source")
    test_check(app.dispatch(Event(SemanticActionEvent(DATA_WORKBENCH_SORT_ID, ACTION_PRESS))))
    check_positions(app, "sorted")
    var threshold = Event(TextInputEvent("6.0", 0, 4))
    threshold.set_target(DATA_WORKBENCH_THRESHOLD_ID)
    test_check(app.dispatch(threshold))
    test_check(app.component.visible_row_count() > 20 and app.component.visible_row_count() < 1000)
    check_positions(app, "filtered")
    test_check(app.resize(Rect(12, 8, 900, 620)))
    check_window(app, "resized")
    var no_rows = Event(TextInputEvent("100", 0, 3))
    no_rows.set_target(DATA_WORKBENCH_THRESHOLD_ID)
    test_check(app.dispatch(no_rows))
    test_check(app.component.visible_row_count() == 0)
    check_window(app, "empty")


def measure_setup(size: Int):
    # Retain every result until after the timer. Include construction and
    # insertion into reserved storage, exclude window updates and teardown.
    comptime batch = 32
    # Scalar state is small enough to batch more instances above clock resolution.
    comptime window_batch = 4096
    for repetition in range(6):
        var recyclers = List[VirtualRecycler](capacity=batch)
        var start = perf_counter_ns()
        for _ in range(batch):
            recyclers.append(VirtualRecycler(size, DATA_WORKBENCH_TABLE_ROW_HEIGHT, 2))
        var recycler_ns = (perf_counter_ns() - start) // batch
        var windows = List[VirtualListState](capacity=window_batch)
        start = perf_counter_ns()
        for _ in range(window_batch):
            windows.append(VirtualListState(size, DATA_WORKBENCH_TABLE_ROW_HEIGHT, 2))
        var window_ns = (perf_counter_ns() - start) // window_batch
        for i in range(window_batch):
            test_check(windows[i].scroll.content_height == Float32(size) * DATA_WORKBENCH_TABLE_ROW_HEIGHT)
        for i in range(batch):
            test_check(recyclers[i].keys[size - 1] == size - 1)
            test_check(recyclers[i].measured[size - 1] == 0)
            test_check(recyclers[i].item_height(size - 1) == windows[i].item_extent)
            test_check(recyclers[i].content_extent() == windows[i].scroll.content_height)
        if repetition > 0:
            print("setup_ns", size, recycler_ns, window_ns)


def main():
    check_mounted()
    measure_setup(100)
    measure_setup(1000)
    measure_setup(10000)
