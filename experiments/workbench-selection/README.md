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

For N unfiltered fixture rows, both implementations did the following work per
selection. Counts were identical across all six activations at each size.

| Consumer | Observed work |
| --- | --- |
| Table | The fixed viewport and overscan produced 15 rows. Constructing the recycler initialized N positional keys. Its extent and offset arrays add further setup work outside the counters. |
| Selection status | Two requests for the hidden-selection count visited 2N visible rows in total. |
| Linked histogram | Finding the range visited N rows, then projecting the selected observation onto bins visited N more. |
| Linked plots | Applying the two selections examined N scatter points and 18 histogram points. |

The next experiment is to reuse histogram range and bin membership across
selection changes. Measure projection separately from applying the result to
plot marks. Check against full recomputation after filtering, changing the Y
field and importing data, including hidden selections and missing values.

## Protocol and reproduction

Run from the repository root. The baseline is `25b4840`; the candidate changes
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
