"""Time the two row-cache refresh operations against the cached baseline."""

from std.time import perf_counter_ns
from moxi import test_check
from moxi_demo.data_workbench import DataWorkbenchState
from moxi_demo.workbench_data import make_workbench_fixture


@no_inline
def copy_visible(mut state: DataWorkbenchState):
    state.cached_visible_sources = state.data.visible_indices()


@no_inline
def refresh_all(mut state: DataWorkbenchState):
    state._refresh_cache()


def run(size: Int) raises:
    var state = DataWorkbenchState(make_workbench_fixture(size))
    var axis = state.y_field
    var field = state.filter_field
    test_check(state.data.sort_visible(axis, True))
    for edit in range(8):
        var threshold: Float32 = 4.50 if edit % 2 == 0 else 3.50
        test_check(state.data.set_filter(field, threshold))
        var start = perf_counter_ns()
        refresh_all(state)
        var full_ns = perf_counter_ns() - start
        test_check(len(state.cached_visible_sources) == state.visible_row_count())
        start = perf_counter_ns()
        for _ in range(64):
            copy_visible(state)
        var visible_ns = (perf_counter_ns() - start) // 64
        test_check(state.cached_visible_sources[0] == state.data.visible_source_index_at(0))
        if edit >= 2:
            print("cache_ns", size, edit, full_ns, visible_ns)


def main() raises:
    run(1000)
    run(10000)
