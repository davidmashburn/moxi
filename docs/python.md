# Python support

From the repository root, install the Python package in a Python 3.9+ virtual
environment with `python -m pip install .`. To use `Figure.to_numpy()`, install
`python -m pip install '.[numpy]'` instead. Importing `moxi` requires neither a
Mojo compiler nor `canvas_mojo`.

Build a line chart from two columns and save it as SVG:

```python
import moxi

spec = moxi.PlotSpec("Telemetry")
spec.add_line("CPU", "time", "value")
figure = moxi.plot({"time": [0, 1, 2], "value": [1, 3, 2]}, spec)
figure.save("telemetry.svg")
# With the NumPy extra installed:
# pixels = figure.to_numpy()
```

The same value boundary covers the statistical recipe wave:

```python
recipe = moxi.PlotSpec("Distribution")
recipe.add_histogram("values", "value", bins=12)
figure = moxi.plot({"value": [1, 2, 2, 3, 5, 8]}, recipe)
png = figure.to_png()
```

The inventoried `dataviz_mojo` catalog is available through the same
row-oriented contract:

```python
catalog = moxi.PlotSpec("Schedule")
catalog.add_catalog_mark(
    "gantt", "tasks", "start", "duration", x2_field="end",
    color_field="team", opacity_field="confidence"
)
figure = moxi.plot({
    "start": [0, 1], "duration": [2, 3], "end": [2, 4],
    "team": ["red", "blue"], "confidence": [0.9, 0.7],
}, catalog)
figure.hit_test(120, 80)       # stable mark/layer/row anchor, or None
figure.accessibility()         # chart plus tabular mark summaries
```

Every catalog name has validation, static export geometry, row anchors, and a
shared parity/benchmark scenario. The optional `x2_field`, `y2_field`,
`size_field`, `color_field`/`fill_field`, `opacity_field`, `text_field`, and
statistic fields are carried by the same JSON schema. Row-native geometry is
implemented for the common interval, sector, edge, calendar, and sized-point
families. For supported specialized layouts, opt into version 1 with
`spec.specialize(layer_id)`. The [layout guides](capability-waves.md) give the input contract and reference evidence
for each family.

The Python package and the Mojo package share the versioned `PlotSpec` JSON contract. `moxi.render(spec_json, named_columns, width, height, format)` is the low-level boundary for services that want bytes without retaining a `Figure`.

Current Python exports are deterministic reference implementations for PNG, SVG, PDF, and raw RGBA, plus NumPy conversion. Core marks and the recipe wave (histogram, density, ECDF, regression, hexbin, and error bars) use executable transforms rather than raw-point placeholders. Mapping-like column data and row sequences are supported directly. pandas and NumPy are optional adapters; they are not import-time dependencies.

This is the stable value-boundary lane, not a CPython extension. A future native/limited-ABI binding may reuse this contract, but the Python API will not depend on compiler availability. The support policy is documented in [the support matrix](support-matrix.md), and the clean-wheel gate is `pixi run python-check`.

### Third-party attribution

The specialized plotting implementations adapt the pinned MIT-licensed
`dataviz_mojo` algorithms identified in their source modules. The Python wheel
and source distribution retain the copyright and permission notice at
`moxi/licenses/DATAVIZ-LICENSE.txt`.

### Native Python components on macOS

Run `pixi run python-component-demo` from this checkout to open the Python
counter in a native Moxi window. The first run builds the generic Mojo host.
Edit `examples/python_counter.py`, close the window, and rerun the task. Python
source is loaded at launch and changes to it do not rebuild the host. To run
your own file after building, use
`pixi run env PYTHONPATH=python dist/moxi-python-component path/to/component.py`.
The host executes local Python code in its own process.

Define a zero-argument `create_component()` returning a
`moxi.component.Component`. Its `build(bounds)` returns a `ColumnView` with
stable node IDs. Moxi lays out and paints the nodes, hit-tests them, manages
focus, and publishes native accessibility. The same Python instance receives
routed events in `update(event, layout)`. Return true to rebuild. Use
`event.is_activation` to support pointer, keyboard, and accessibility presses.

The bridge forwards the native component lifecycle, including retained and
localized updates, clipboard hooks, pointer interception, scroll reset, and
request reconciliation. Event callbacks receive a snapshot of laid-out node
bounds. Requests support starting and cancelling global keyed timers.
`NodeKind` lists the available native controls and containers. Custom scene
painting, scoped request handles, and the in-playground Run button are outside
this host's current surface. The standalone plotting wheel still works without
installing the host.
