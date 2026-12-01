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

Standalone Figure exports run in Python. Native component windows use the same PlotSpec contract and the optional compiled host described below. The support policy is documented in [the support matrix](support-matrix.md), and the clean-wheel gate is `pixi run python-check`.

### Third-party attribution

The specialized plotting implementations adapt the pinned MIT-licensed
`dataviz_mojo` algorithms identified in their source modules. The Python wheel
and source distribution retain the copyright and permission notice at
`moxi/licenses/DATAVIZ-LICENSE.txt`.

### Native Python components on macOS

Python owns the application and component instance. Pass that instance to
`moxi.run` on the main thread to open an AppKit window. Closing the window
returns control to the calling script, which can inspect the component or open
another window with it.

```python
import moxi
from moxi.component import ColumnView, Component, Node, NodeKind

class Counter(Component):
    def __init__(self):
        self.count = 0

    def build(self, bounds):
        view = ColumnView(bounds)
        view.add(Node(1, NodeKind.BUTTON, f"Count: {self.count}"))
        return view

    def update(self, event, layout):
        if event.target == 1 and event.is_activation:
            self.count += 1
            return True
        return False

counter = Counter()
moxi.run(counter, title="Counter")
print(counter.count)
```

From this checkout, `pixi run python-component-demo` opens the counter and
`pixi run python-graphics-demo` opens a canvas and interactive plot. The first
run builds the shared runtime. Edit the Python files and rerun either task to
use the changes with the same binary.

To install in a separate Python environment, build the companion wheel once
on Apple Silicon macOS and install both packages into a matching CPython
environment. From the checkout, with that environment active, run

```sh
pixi run python-host-wheel
python -m pip install --no-index --find-links dist/python-host/wheels moxi-python-host
python examples/python_graphics.py
```

The build places both the portable `moxi` package and its native companion in
`dist/python-host/wheels`. Copy both wheels to use the same install command on
another machine. The companion includes the AppKit host and its Mojo runtime libraries. Its
filename identifies the CPython ABI, architecture and minimum macOS version.
Consumer machines with matching environments can install wheels for both
packages and run application scripts without Pixi, Mojo or Xcode. The portable
Python package can also be installed on its own for standalone figure exports.

### The Python–Mojo boundary

Python supplies application state, declarative nodes with stable IDs, event
callbacks, canvas commands and plot inputs. Mojo lays out the view tree, routes
input, retains widget state and generates native drawing commands. AppKit
presents the result and exposes the controls to accessibility clients. A
component can implement retained or localized updates, clipboard operations,
pointer interception and keyed timers. Event callbacks receive a snapshot of
the laid-out node bounds.

For custom drawing, create a `moxi.drawing.Scene` using rectangles, rounded
rectangles, circles, lines and text in node-local coordinates,
then call `view.add_canvas(node_id, scene, height=...)`. For an interactive plot,
call `view.add_plot(node_id, spec, data, height=...)` with a `moxi.PlotSpec` and
named columns. If the data stays the same across component rebuilds, prepare
`PlotSnapshot(spec, data)` once and pass it as `view.add_plot(node_id, snapshot)`.
The snapshot captures the spec and columns at construction. Reuse it to keep
plot state and avoid converting the data again. Construct a new snapshot to
replace it. The window uses the native Mojo plot implementation. Plot styles
that require paths display a capability message in the window. Static
`moxi.plot(...)` exports use the Python renderer. A separate experiment
provides compiled offscreen rendering for a subset of numeric plots.
See the [runnable component](../examples/python_graphics.py) and the
[experimental offscreen API](../experiments/python-native/README.md).

Existing factory-based modules still run under the standalone Mojo launcher.
Build it with `pixi run python-component-build` and invoke
`pixi run env PYTHONPATH=python dist/moxi-python-component path/to/component.py`.
The launcher calls the module’s zero-argument `create_component()` factory.
