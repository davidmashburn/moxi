"""Measure a single-key hit index over a fixed workbench plot snapshot."""

from std.collections import Dict, List
from std.time import perf_counter_ns
from moxi import Color, PlotSelection, Rect, test_check
from moxi_demo.data_workbench import DataWorkbenchState
from moxi_demo.workbench_data import make_workbench_fixture
from moxi_plot import Plot, PlotHit, PlotRuntime
from moxi_plot.plot_point import PlotSelectionPolicy


struct SnapshotHitIndex:
    var hits: Dict[Int, List[PlotHit]]

    def __init__(out self, plot: Plot) raises:
        self.hits = Dict[Int, List[PlotHit]]()
        for series_index in range(len(plot.series)):
            ref series = plot.series[series_index]
            if not series.visible:
                continue
            for i in range(series.count()):
                ref point = series.points[i]
                if not point.interactive:
                    continue
                for j in range(point.selection_key_count()):
                    var key = point.selection_key_at(j)
                    if key < 0:
                        continue
                    if key not in self.hits:
                        self.hits[key] = List[PlotHit]()
                    ref matches = self.hits[key]
                    if series.has_layout_domain:
                        var duplicate = False
                        for previous in matches:
                            if previous.series_id == series.id:
                                duplicate = True
                                break
                        if duplicate:
                            continue
                    var hit = PlotHit()
                    hit.row_key = key
                    hit.point_index = i
                    hit.series_id = series.id
                    matches.append(hit)

    def apply(self, mut runtime: PlotRuntime, single: PlotSelection):
        runtime.linked_selection = single.clone()
        runtime.selected_hits = self.hits.get(single.key_at(0), List[PlotHit]())
        runtime.selected = runtime.selected_hits[len(runtime.selected_hits) - 1] if len(runtime.selected_hits) else PlotHit()


def check(index: SnapshotHitIndex, mut runtime: PlotRuntime, single: PlotSelection):
    runtime.set_linked_selection(single)
    var expected = runtime.selected_hits.copy()
    index.apply(runtime, single)
    test_check(len(runtime.selected_hits) == len(expected))
    for i in range(len(expected)):
        test_check(expected[i].row_key == runtime.selected_hits[i].row_key)
        test_check(expected[i].point_index == runtime.selected_hits[i].point_index)
        test_check(expected[i].series_id == runtime.selected_hits[i].series_id)


def check_snapshot() raises:
    var runtime = PlotRuntime(Rect(0, 0, 320, 240))
    for i in range(3):
        var id = runtime.plot.add_series(String(i), Color(1, 0, 0, 1))
        _ = runtime.plot.add_point_with_key(id, 0, 0, 20000)
        _ = runtime.plot.add_point_with_key(id, 1, 1, 7)
        _ = runtime.plot.add_point_with_key(id, 2, 2, 400)
        runtime.plot.series[i].points[0].selection_policy = PlotSelectionPolicy.CONTRIBUTORS
        runtime.plot.series[i].points[0].source_keys = [7, 400, 7]
    runtime.plot.series[0].points[2].interactive = False
    runtime.plot.series[1].has_layout_domain = True
    runtime.plot.series[2].visible = False
    var index = SnapshotHitIndex(runtime.plot)
    var keys: List[Int] = [7, 400, 20000, 18]
    for key in keys:
        var single = PlotSelection()
        _ = single.add(key)
        check(index, runtime, single)


def run(size: Int) raises:
    var state = DataWorkbenchState(make_workbench_fixture(size))
    var single = List[PlotSelection]()
    var bins = List[PlotSelection]()
    for i in range(2):
        var selection = PlotSelection()
        _ = selection.add(state.data.visible_key_at(i))
        bins.append(state._histogram_selection_for_observations(selection))
        single.append(selection^)
    for rep in range(6):
        var start = perf_counter_ns()
        var scatter_index = SnapshotHitIndex(state.scatter_view.runtime.plot)
        var histogram_index = SnapshotHitIndex(state.histogram_view.runtime.plot)
        var build_ns = perf_counter_ns() - start
        for i in range(2):
            check(scatter_index, state.scatter_view.runtime, single[i])
            check(histogram_index, state.histogram_view.runtime, bins[i])
        var missing = PlotSelection()
        _ = missing.add(size + 1)
        check(scatter_index, state.scatter_view.runtime, missing)
        comptime batch = 32
        start = perf_counter_ns()
        for j in range(batch):
            state.scatter_view.runtime.set_linked_selection(single[j % 2])
            state.histogram_view.runtime.set_linked_selection(bins[j % 2])
        var scan_ns = (perf_counter_ns() - start) // batch
        test_check(state.scatter_view.runtime.selected.row_key == single[1].key_at(0))
        start = perf_counter_ns()
        for j in range(batch):
            scatter_index.apply(state.scatter_view.runtime, single[j % 2])
            histogram_index.apply(state.histogram_view.runtime, bins[j % 2])
        var apply_ns = (perf_counter_ns() - start) // batch
        test_check(state.scatter_view.runtime.selected.row_key == single[1].key_at(0))
        test_check(state.histogram_view.runtime.selected.row_key == bins[1].key_at(0))
        # Keep both indices alive past the lookup timer. Mojo may otherwise
        # destroy their per-key lists at last use, inside the timed batch.
        check(scatter_index, state.scatter_view.runtime, single[0])
        check(histogram_index, state.histogram_view.runtime, bins[0])
        if rep > 0:
            print("scan_apply_ns", size, scan_ns)
            print("index_build_ns", size, build_ns)
            print("index_apply_ns", size, apply_ns)


def main() raises:
    check_snapshot()
    run(100)
    run(1000)
    run(10000)
