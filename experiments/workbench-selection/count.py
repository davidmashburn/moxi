"""Count mounted selection or filter work in an isolated copy of the workbench."""
import argparse
from enum import IntEnum
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


class Counter(IntEnum):
    ROW_BUILDS = 0
    HISTOGRAM_RANGE_ROWS = 1
    HISTOGRAM_MEMBERSHIP_ROWS = 2
    PROVIDER_ELEMENTS_COPIED = 3
    SORTS = 4
    VISIBILITY_ROWS = 5
    LINKED_UPDATES = 6
    PLOT_POINTS = 7
    RECYCLER_KEYS_INITIALIZED = 8
    HISTOGRAM_KEY_LOOKUPS = 9
    VISIBILITY_KEY_CHECKS = 10
    RECYCLER_EXTENTS_INITIALIZED = 11
    RECYCLER_MEASUREMENT_FLAGS_INITIALIZED = 12
    RECYCLER_OFFSETS_INITIALIZED = 13
    VISIBLE_REBUILDS = 14
    FILTER_SOURCE_ROWS = 15
    SORT_INPUT_ROWS = 16
    CACHE_SOURCE_KEYS = 17
    CACHE_AXIS_ENTRIES = 18
    CACHE_VISIBLE_INDICES = 19


def insert(path, function, anchor, code, within=""):
    """Find one statement within a named function or type, or fail on drift."""
    source = path.read_text()
    start = source.index(function, source.index(within))
    end = source.find("\n\n    def ", start + len(function))
    if end == -1:
        end = len(source)
    section = source[start:end]
    if section.count(anchor) != 1:
        raise ValueError(f"Expected one {anchor!r} inside {function!r}")
    indent = " " * (len(anchor) - len(anchor.lstrip()))
    section = section.replace(anchor, indent + code + "\n" + anchor)
    source = source[:start] + section + source[end:]
    ffi = "from std.ffi import external_call"
    if ffi not in source:
        source = source.replace("\nfrom ", "\n" + ffi + "\nfrom ", 1)
    path.write_text(source)


def count(path, function, anchor, counter, amount="1", within=""):
    call = f'_ = external_call["probe_add", Int](Int({counter.value}), Int({amount}))'
    insert(path, function, anchor, call, within)


def run(root, tmp, filter_edits):
    src = tmp / "src"
    shutil.copytree(root / "src", src)
    demo = src / "moxi_demo/data_workbench.mojo"
    count(demo, "def build(self, index:", "        var row_key =", Counter.ROW_BUILDS)
    source = demo.read_text()
    refresh = "def _refresh_cache("
    if refresh in source:
        count(demo, refresh, "        self.cached_keys =", Counter.CACHE_SOURCE_KEYS, "self.data.row_count()")
        count(demo, refresh, "        self.cached_visible_sources =", Counter.CACHE_VISIBLE_INDICES, "self.data.visible_count()")
        for column in ("cached_x", "cached_y", "cached_x_valid", "cached_y_valid"):
            count(demo, refresh, f"            self.{column}.append(", Counter.CACHE_AXIS_ENTRIES)
    if "if visibility_only:" in source:
        count(demo, "def _refresh_visuals(", "            self.cached_visible_sources =", Counter.CACHE_VISIBLE_INDICES, "self.data.visible_count()")

    source_row = "            var source = self.data.visible_source_index_at(visible_index)"
    count(demo, "def _histogram_parameters(", source_row, Counter.HISTOGRAM_RANGE_ROWS)
    projection = "def _histogram_selection_for_observations("
    if "var histogram_bin_by_key:" in demo.read_text():
        count(demo, projection, "            var key = self.data.visible_key_at(visible_index)",
              Counter.HISTOGRAM_MEMBERSHIP_ROWS)
        count(demo, projection, "            var bin_index = self.histogram_bin_by_key.get",
              Counter.HISTOGRAM_KEY_LOOKUPS)
    else:
        count(demo, projection, source_row, Counter.HISTOGRAM_MEMBERSHIP_ROWS)

    # Recognize both the baseline owned constructor and the measured borrowed implementation.
    builder = demo.read_text().split("struct WorkbenchRowBuilder", 1)[1].split("    def build(", 1)[0]
    if "self.keys = keys.copy()" in builder:
        for line in builder.splitlines():
            if line.endswith(".copy()"):
                value = line.split(" = ")[1].removesuffix(".copy()")
                method = "def __init__(out self, *, copy:" if value.startswith("copy.") else "def __init__("
                count(demo, method, line, Counter.PROVIDER_ELEMENTS_COPIED,
                      f"len({value})", within="struct WorkbenchRowBuilder")
    elif "var state: Pointer[DataWorkbenchState, Self.origin]" not in builder or ".copy()" in builder:
        raise ValueError("Unrecognized row builder; review copy probe sites")

    model = src / "moxi_plot/numeric_table.mojo"
    if not model.is_file():  # Archived sources before the table extraction.
        model = src / "moxi_demo/workbench_data.mojo"
    count(model, "def _rebuild_visible(", "        self.visible_rows =", Counter.VISIBLE_REBUILDS)
    count(model, "def _rebuild_visible(", "            var include = True", Counter.FILTER_SOURCE_ROWS)
    count(model, "def _sort_visible_in_place(", "        var scratch =", Counter.SORT_INPUT_ROWS, "count")
    count(model, "def _sort_visible_in_place(", "        var field_index =", Counter.SORTS)
    count(model, "def selected_visible_count(", "            if self.selected.contains", Counter.VISIBILITY_ROWS)
    dense_key_check = "                if key < 0 or self.key_at(key) != key:"
    if dense_key_check in model.read_text():
        count(model, "def selected_visible_count(", dense_key_check, Counter.VISIBILITY_KEY_CHECKS)
    runtime = src / "moxi_plot/plot_runtime.mojo"
    count(runtime, "def set_linked_selection(", "        self.linked_selection =", Counter.LINKED_UPDATES)
    count(runtime, "def set_linked_selection(", "                if not point.interactive:", Counter.PLOT_POINTS)

    recycler = src / "moxi/layout_primitives.mojo"
    for anchor, counter in (
        ("            self.keys.append(index)", Counter.RECYCLER_KEYS_INITIALIZED),
        ("            self.item_extents.append(", Counter.RECYCLER_EXTENTS_INITIALIZED),
        ("            self.measured.append(0)", Counter.RECYCLER_MEASUREMENT_FLAGS_INITIALIZED),
        ("        self.prefix_offsets.append(0.0)", Counter.RECYCLER_OFFSETS_INITIALIZED),
        ("            self.prefix_offsets.append(\n", Counter.RECYCLER_OFFSETS_INITIALIZED),
    ):
        count(recycler, "def __init__(", anchor, counter, within="struct VirtualRecycler:")

    bench = tmp / ("filter.mojo" if filter_edits else "benchmark.mojo")
    shutil.copyfile(HERE / bench.name, bench)
    insert(bench, "def run(size:", "        var start =", '_ = external_call["probe_reset", Int]()')
    report_at = "        test_check(changed)" if filter_edits else "        check_rows(app, source"
    insert(bench, "def run(size:", report_at, '_ = external_call["probe_report", Int](size)')
    obj = tmp / "counts.o"
    subprocess.run(["cc", "-O2", f"-DNUM_COUNTS={len(Counter)}", "-c", HERE / "counts.c", "-o", obj], check=True)
    binary = tmp / "bench"
    subprocess.run(["pixi", "run", "mojo", "build", "-I", src, "-Xlinker", obj, bench, "-o", binary],
                   cwd=ROOT, check=True)
    subprocess.run([binary], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-root", type=Path, default=ROOT)
    parser.add_argument("--filter-edits", action="store_true")
    args = parser.parse_args()
    print("work rows", *(c.name.lower() for c in Counter), flush=True)
    with tempfile.TemporaryDirectory() as directory:
        run(args.source_root.resolve(), Path(directory), args.filter_edits)
