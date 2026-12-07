# What a table-row selection costs

Selecting one mounted row in the sorted data workbench builds 15 row views at
each fixture size. The original row provider copied every element of six column
lists twice during that dispatch. Borrowing the workbench state for the lifetime
of the virtual list removes those copies. Other parts of selection still visit
the entire dataset.

| Total rows | Row views built | Sorts | Provider elements copied, owned → borrowed | Median dispatch, owned → borrowed (µs) |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 15 | 0 | 1,200 → 0 | 41 → 42 |
| 1,000 | 15 | 0 | 12,000 → 0 | 129.5 → 114 |
| 10,000 | 15 | 0 | 120,000 → 0 | 953 → 1,000 |

The timing samples show no consistent improvement across sizes. The change
removes a measured source of allocation and copying. These measurements do
not establish a latency improvement.

## Where the remaining work goes

For N unfiltered fixture rows, the owned and borrowed providers did the following work per
selection. Counts were identical across all six activations at each size.

| Consumer | Observed work |
| --- | --- |
| Table | The fixed viewport and overscan produced 15 rows. Constructing the recycler initialized N positional keys. Its extent and offset arrays add further setup work outside the counters. |
| Selection status | Two requests for the hidden-selection count visited 2N visible rows in total. |
| Linked histogram | Finding the range visited N rows, then projecting the selected observation onto bins visited N more. |
| Linked plots | Applying the two selections examined N scatter points and 18 histogram points. |

## Histogram selection experiment

The workbench now indexes each visible observation with a valid Y value by
stable key when it refreshes the histogram. Selecting one row looks up its bin.
Filtering, changing fields and replacing the data rebuild the index. Sorting
only changes the traversal order used for multi-row and reverse selection.
The index holds one entry per visible valid observation. Building it adds a
pass over visible rows when the histogram has a valid range.

Each of six instrumented activations at each size went from two histogram
scans (2N row visits) to zero row visits and one lookup. Both builds applied
the linked selections to N + 18 marks and constructed 15 table rows.

| Rows | Project one row (µs) | Apply both linked selections (ms) | Mounted dispatch (ms) | Full plot-data refresh (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 4.03 → 0.38 | 0.021 → 0.021 | 0.086 → 0.081 | 0.125 → 0.140 |
| 1,000 | 45.36 → 0.36 | 0.286 → 0.215 | 0.233 → 0.254 | 1.171 → 1.029 |
| 10,000 | 494.28 → 0.38 | 4.118 → 3.496 | 2.626 → 2.195 | 10.744 → 12.886 |

Each pair shows the borrowed-provider baseline at `1e370ef` followed by the
indexed workbench. Each cell is the median of 20 samples per variant and size.
The measured projection cost stays below half a microsecond across this sweep.
Dispatch and refresh timings vary by size. At 10,000 rows refresh took about
2.14 ms longer. Applying linked selections still visits all 10,018 marks.
That makes the plot runtime's selection-to-mark lookup the next experiment.
Check the selected hit order and mark visibility against the existing scan
before adopting an index there.

Projection and application are timed in separate batches of 32, alternating
two preselected observations. Application uses precomputed bins. A refresh
sample rebuilds both plots from the same fixture with an empty model selection.
These are independent workloads with different starting states and cannot be
summed to obtain dispatch time. The dispatch sample uses the ordinary mounted
semantic press described below. Native presentation is outside these timings.
[Raw histogram timing samples](histogram-timings.json)

To reproduce the histogram experiment, run the following from the repository
root with the indexed implementation checked out. Use the uninstrumented
binaries for timing and the counting runner for work totals.

```sh
(
    set -e
    experiment=experiments/workbench-selection
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    git archive 1e370ef src | tar -xf - -C "$tmpdir"
    python3 "$experiment/count.py" --source-root "$tmpdir"
    python3 "$experiment/count.py"
    pixi run mojo build -O3 -I "$tmpdir/src" "$experiment/benchmark.mojo" -o "$tmpdir/baseline"
    pixi run mojo build -O3 -I src "$experiment/benchmark.mojo" -o "$tmpdir/indexed"
    for variant in baseline indexed indexed baseline baseline indexed indexed baseline; do
        "$tmpdir/$variant"
    done
)
```

## Row-provider experiment protocol

Run from the repository root at `fb1f346`. The baseline is `25b4840`; the candidate changes
the workbench row provider to borrow its input. The measurements used native
arm64 macOS and Mojo 1.1.0 (8189361e) on 2026-12-07.

```sh
experiment=experiments/workbench-selection
tmpdir=$(mktemp -d)
git archive 25b4840 src | tar -xf - -C "$tmpdir"
python3 "$experiment/count.py" --source-root "$tmpdir"
python3 "$experiment/count.py"
pixi run mojo build -O3 -I "$tmpdir/src" "$experiment/benchmark.mojo" -o "$tmpdir/owned"
pixi run mojo build -O3 -I src "$experiment/benchmark.mojo" -o "$tmpdir/borrowed"
for variant in owned borrowed borrowed owned owned borrowed borrowed owned; do
    "$tmpdir/$variant"
done
```

The benchmark sorts once, fixes the viewport at 1180 × 820 and uses the
workbench's existing multi-select control with one selected row at a time.
Each sample activates one of the first two sorted rows through App's semantic
press path, starting with an empty selection. A second, untimed activation
deselects it. After both operations the benchmark checks all mounted row
markers against the expected source ID, compares row text and fill with a
fresh component build, and checks the linked selection counts and scatter key.

The timing covers App dispatch and retained view update. Sorting, setup,
correctness checks, paint, native input and presentation are outside it. Each
process discards one warm-up per size and records five samples. The table uses
the median of 20 observations per variant and size, across four processes in
alternating order. [Raw samples](timings.json) are in nanoseconds, grouped by
variant, process and row count.

The counting runner adds probes to a temporary source copy and compiles a
separate binary. Use its `work` records for counts and the uninstrumented
binaries for timing. Provider copies count column elements, not bytes or all
allocations in the app. This fixture uses dense keys and no active filter.
