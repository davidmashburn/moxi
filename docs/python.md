# Python support

To try interactive plotting directly from a checkout, start with
[Source Atlas](../examples/coordinated-representations/README.md).
It uses `Figure.to_svg()` and `Figure.hit_test()` to link a scatter plot to
a table and a map. The example runs without installing the package.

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

For histogram, density, heatmap and hexbin hits, `source_rows` lists the
zero-based input rows contributing to the bin in input order. `row_index`
is the first of those rows. Empty bins have no selection target.

Histogram, heatmap and hexbin hits use inclusive bin rectangle bounds.
If several visible occupied bin rectangles contain a point, the one painted last
wins, both within a layer and across layers. Hit tolerance does not expand
these bounds. Empty neighboring bins do not suppress occupied edge hits.

Regression hits report the input rows with finite x/y pairs in `source_rows`,
in input order, and use the first contributor as `row_index`. `sample_index`
identifies the generated fit sample independently of input row identity.

Standard `add_box` hits report the finite input rows contributing to the selected
group in `source_rows`, in input order, with the first contributor as `row_index`.
The filled interquartile body uses inclusive bounds; whisker and median strokes
use the requested hit tolerance. Repeated values remain selectable through their
median stroke. Filled bodies take priority over nearby anchors and strokes, and
the last painted filled body wins when bodies overlap. Transparent fills do not
intercept their interiors; the existing dark whisker and median strokes remain
painted and selectable independently of fill alpha.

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

### Resume a component on its next launch

For native Mojo components, see [Save a model and undo its edits](authoring/application-guide.md#save-a-model-and-undo-its-edits).

For the counter above, declare the fields to save and pass one extra argument
when opening the window.

```python
from dataclasses import dataclass

@dataclass
class SavedCounter:
    count: int = 0

moxi.run(Counter(), session=moxi.SessionFile("counter.json", SavedCounter))
```

The schema names the component attributes Moxi reads and restores. A component
can inherit its schema to use the same field definitions for initialization and
persistence. The gearbox does this with `GearboxState`, which declares the
transmission, four shaft angles, and engaged clutches. The component constructs
its radial controls and pointer capture separately. Close the gearbox after
disengaging a clutch and turning its free gear. On relaunch the gear keeps that exact position, and the next drag starts
with a fresh pointer gesture. The readout is computed from the restored angles.
The demo stores its session in
`~/Library/Application Support/Moxi/gearbox.json`.
See the [complete gearbox example](../examples/gearbox.py).

Pass a fresh component to start each session with fresh transient state. Reusing
the same instance also reuses its in-memory controls. The host reads the file
before the first build and writes it after a normal window close. A missing file
uses the component's initial values. A malformed file raises an error before the
window opens and leaves the file available for recovery. To start fresh, move the file aside. For an explicit Save command,
call `session.save(component)` at the point you want a checkpoint.

To move the boundary, add a typed field to the saved dataclass or move it to the
component's transient attributes. Give new saved fields defaults so older files
can still open. Fields can hold strings, booleans, integers, finite floats,
enums, nested dataclasses, and typed lists or sets of those values. Choose a
different path for each independent session. If two instances share a path,
the last successful save wins.

### Undo and redo an edit

Add one class attribute to the counter above, after defining `SavedCounter`.
Leave the increment handler as it is.

```python
class Counter(Component):
    history = moxi.Undo(SavedCounter, limit=50)

    # Existing __init__, build and update methods stay the same.
```

The native Python host connects **Edit → Undo** and **Edit → Redo** on macOS,
including ⌘Z and ⇧⌘Z. Each instance has its own history. A click that changes
`count` is one edit. A drag from press to release is also one edit. A no-op
leaves redo available. Focus, hovering, frame ticks and background completions
do not create edits.

To put the same commands inside the view, add these optional buttons in
`build`. Moxi handles activation and disables each button when unavailable.

```python
view.add(moxi.UndoButton(2, self.history))
view.add(moxi.RedoButton(3, self.history))
```

Only the attributes named by the dataclass move together. A document can use
the same dataclass for saves and undo, or a smaller undo schema when the
selected tab should survive a restart but stay put while undoing an edit.
Saving and undo are independent. Choose retention on `moxi.Undo`.

| Configuration | What happens after undoing and making another edit |
| --- | --- |
| `mode=moxi.HistoryMode.SINGLE` | Keeps one undoable edit and its redo. The new edit replaces the previous one. |
| `limit=50` | Keeps the most recent 50 linear edits. A new edit discards the old redo path. |
| `mode=moxi.HistoryMode.LINEAR` (default) | Same redo behavior, with unlimited depth by default. |
| `mode=moxi.HistoryMode.TREE` | Keeps the old redo path as a sibling branch. |

In tree mode, `history.redo_branches` lists the immediate choices by label.
`history.redo(branch=0)` follows the first choice immediately. To select it for
the next Redo button, menu command or shortcut, call
`history.select_redo_branch(0)`. Without a selection, `redo()` retraces the
branch you last undid at that fork. An edit creates a new branch only when
the tracked state changes.

The [gearbox](../examples/gearbox.py) uses tree history. Crank once, undo,
shift ratio and undo again. Both outcomes are available at that fork. An
interrupted drag keeps the movement already shown as one undoable edit.

For a named edit inside or outside an input handler, use the same history directly.

```python
with self.history.edit("Reset counter"):
    self.count = 0
```

For explicit grouping across calls, use `begin(label)` and `commit()`, or
`cancel()` to restore the initial values. To control every boundary yourself,
construct `moxi.History(self, SavedCounter)` in `__init__` instead of declaring
`Undo`. Call `undo()` and `redo()` from your own handlers in that case.

History lives in memory. Reopening a saved component starts a new history at
the restored values. Track changes to the selected fields inside edits. If
their values change outside an edit, navigation stops and the next edit starts
a fresh history from those values.

History copies the selected attributes and compares them by value. Choose fields
that support `deepcopy` and boolean equality. A one-step limit bounds the number
of retained edits. A single edit to a large image can still require a large
copy. For large media, an application can keep immutable asset revision IDs in
the undo schema and manage the lifetime of the corresponding assets itself.
An alternative retention policy is a byte budget, as in GIMP. Moxi's linear
limit counts edits. [GIMP undo memory settings](https://docs.gimp.org/3.0/en/gimp-prefs-system-resources.html)

An undo tree preserves alternative local futures, as in Vim. Selective undo
reverses a chosen edit while preserving later independent work. In a shared
document it can also scope undo to one author's edits. Archagon's causal trees
represent dependencies among operations so replicas can merge. Restoring a previous whole-document snapshot
would lose the intervening edits. [Vim undo branches](https://vimhelp.org/undo.txt.html#undo-branches)
· [Qt undo limits and command grouping](https://doc.qt.io/qt-6/qundostack.html)
· [Yjs selective undo](https://docs.yjs.dev/api/undo-manager)
· [Archagon on causal trees](https://archagon.net/blog/2018/03/24/data-laced-with-history/)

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
