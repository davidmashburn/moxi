# Source Atlas

Which readings went into a point on the plot? Follow the same IDs through a
table, a scatter plot and a slide diagram. Then change a reading and predict
which averages will move.

## Run locally

From the repository root in a macOS or Linux shell, use Python 3.12 and the
code in this checkout. You don't need to install packages or build Mojo.

```sh
PYTHONPATH="$PWD/python" python3 examples/coordinated-representations/app.py --port 0
```

Open the printed address in a browser. Port `0` asks the OS for a free port.
The server listens only on your computer. Press Ctrl+C to stop it.

## Trace a mean

1. Select **S-14** in the table with a click or Tab and Enter. Find it in
   **Slide positions** and look for the highlighted point. If Tab skips
   links on a Mac, try Option+Tab.
2. Choose **Group means**. Slide A is highlighted because it contains S-14.
   Choose the **Slide A** readout below the plot to select both
   contributors, S-14 and S-38. Their mean depth is 4.5 mm and their mean
   intensity is (32 + 76) / 2 = **54**.
3. Choose **Intensity ≥ 50**. S-14 stays selected but is marked **filtered**.
   Compare the unfiltered mean above the readout with the current value.
   Only S-38 contributes now, so the mean intensity is **76**.
   **Show all values** brings back S-14 and the mean of **54**.
4. Select **S-14** alone in the table and choose **Delete selection**. Its
   ID now reads **deleted**. Removing a filter cannot bring it back. Use
   Back to undo the deletion or **Reset collection** to start over.

The URL stores the collection, selected and deleted IDs, filter and grouping.
Reload restores that view. Switching to **Transit stops** starts a fresh view.
All data is synthetic. Deleting a row changes only the URL, never the source file.

## Change a reading in a copy

Stop the server. From the same repository root, make a temporary copy and
print the path to the file you'll edit.

```sh
example=examples/coordinated-representations
atlas=$(mktemp -d "${TMPDIR:-/tmp}/atlas.XXXXXX") &&
  cp "$example/app.py" "$example/model.py" "$example/style.css" "$atlas/" &&
  echo "$atlas/model.py"
```

In that copy, change `Source("S-14", "Slide A", 2, 32, 20, 30)` to
`Source("S-14", "Slide A", 2, 44, 20, 30)`. Save the file and run the copy
in the same shell.

```sh
PYTHONPATH="$PWD/python" python3 "$atlas/app.py" --port 0
```

Open the new address and choose **Group means**. Slide A should now read
(44 + 76) / 2 = **60**. The plot rescales its axes, so the point can stay in
the same place. Check the numbers in the Slide A readout. Why does **Intensity ≥ 50**
still give **76**? Both 32 and 44 fall below the cutoff.

## Try the same question with transit stops

Choose **Transit stops**, then **Group means**. Coastal has two stops.
T-02 recorded 7 and 11 boardings in two hours. T-19 recorded 14 and 32.
Will the plot average the four hourly counts (**16**) or the two stop
totals (**32**)?

The table sums the boardings at each stop first. The Coastal point averages
**18** and **46** to get **32**. Select it and choose **Boardings ≥ 30**. T-02 drops
out of the calculation, leaving **46**. Compare the two Coastal stops in
[model.py](model.py) with the readings you edited above.

## How the views connect

[model.py](model.py) groups visible rows and averages each axis separately.
[app.py](app.py) uses Moxi's `Figure.to_svg()` to draw the plot and
`Figure.hit_test()` to map each circle to its source IDs. The labels fit
these short IDs and group names. If you edit the data so two circles overlap, the
plot gives directions to the table instead of guessing which ID you meant.
The table and spatial diagram use ordinary HTML links and CSS.

For a Mojo-backed plot in Jupyter, try the [linked notebook](../linked_notebook/README.md).
Watch what happens when you clear a filter. Source Atlas keeps hidden rows
selected. The notebook drops them from the selection, so they return unselected.

## Verify the original example

From the repository root, run the standard-library tests over both collections,
including every combination of filtering, grouping and deleted rows.

```sh
PYTHONPATH="$PWD/python" python3 -m unittest discover -s examples/coordinated-representations -v
```

For the optional browser replay, use uv and an isolated environment. The replay
starts its own local server and checks the storyboard, narrow layout and
invalid references.

```sh
uv venv --python 3.12 .pixi/i18
uv pip install --python .pixi/i18/bin/python playwright==1.58.0
.pixi/i18/bin/python -m playwright install chromium
PYTHONPATH="$PWD/python" .pixi/i18/bin/python examples/coordinated-representations/replay.py --output dist/i18-replay
```
