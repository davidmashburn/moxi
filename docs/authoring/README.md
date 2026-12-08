# Authoring Moxi applications

Write ordinary Mojo state and methods. Describe controls in `render`. Give changing
collections stable keys. Let the host manage retained controls and queued delivery.

The supported authoring API lives in `moxi.authoring`. The examples import it
using only the normal `src` package path. The lower-level `Component`/`App` API
remains available and is documented in [API.md](../API.md).

Run the [examples](../../examples/authoring/README.md) headlessly, or explore the
same models in the Playground. For a step-by-step build, use the
[application guide](application-guide.md). The [framework comparisons](comparisons.md)
and [UI architecture guide](ui-ingredients.md) explain the design choices.
## Start with two drafts

Run `pixi run demo` and select **Editors** in the starting lessons. The Playground
shows the Mojo declaration beside the live screen, or below it at narrow widths.

1. Click **Pin first draft**, then **Reverse**. First now appears second in the list.
2. Edit the pinned copy. Both copies of First update. Second keeps its text.
3. Focus the pinned editor and use **Move pin above**. Its keyed presentation moves with it.
4. Click **Pin first draft** again. The pin now edits Second. Input queued for
   the former pinned editor expires, even though a text field still occupies that spot.

The entry key identifies the draft within its collection. The enclosing
`with KeyedScope(ui, "pin"):` gives its pinned editor a separate input lifetime
from the list editor. Use a scope around a group that needs to retain its
identity across a reorder. Use direct Mojo calls for the controls inside it.
[Runnable model](../../src/moxi_demo/authoring_examples/editors.mojo)

For composition beyond one screen, continue to the [authoring forms guide](../../experiments/declarative-groups/AUTHORING.md)
for a card with typed slots and a toolbar that reloads a saved recipe.

## A counter

The complete model from [Counter model](../../src/moxi_demo/authoring_examples/counter.mojo):

```mojo
from moxi.authoring import Screen, UI

struct Counter(Screen):
    var count: Int

    def __init__(out self):
        self.count = 0

    def increment(mut self):
        self.count += 1

    def render(self, mut ui: UI[Self]):
        ui.label("Moxi Counter")
        ui.label("Count: " + String(self.count))
        ui.button("Increment", Self.increment)
```

`Counter` owns its count. Clicking the button calls `increment` on the current
counter. `render` describes what to show from the current values. It may run again,
so saving files, starting requests, and changing model state belong in commands or
event handlers.

`UI` is the declaration builder's type; `ui` is its local variable name. Neither
is the model. `Self.increment` names a method; the runtime supplies the current
model when it delivers the action. There is no captured pointer to an old counter.

The runnable example constructs its host with inferred types:

```mojo
from moxi import App, Rect
from moxi.authoring import HandlerHost

var app = App(HandlerHost(Counter()), Rect(0, 0, 320, 200))
```

The model owns application values. `HandlerHost` connects declarations to retained
controls and action routing. `App` provides layout, focus, scrolling, and event
dispatch. You construct these once at the application boundary; ordinary model
methods do not need to mention them.

From the repository root, run all four examples and their behavior checks:

```sh
python3 examples/authoring/run.py
```

The [native counter](../../examples/authoring/window.mojo) uses the same model
with `MacOSWindow`, `MacOSRenderer`, and `app.run(window, renderer)`:

```sh
pixi run --locked authoring-counter-build
./dist/moxi-authoring-counter
```

## Several editors

[editors.mojo](../../src/moxi_demo/authoring_examples/editors.mojo) adds a `Pane`, a small
model that renders as a child. Its `draft` is an ordinary string, and its `change`
method receives text input. A `Keyed[Editor]` owns several such models:

```mojo
self.editors = Keyed[Editor]()
_ = self.editors.append(Editor("First"))
_ = self.editors.append(Editor("Second"))
```

`append` allocates an entry key. Reverse the list with `self.editors.entries.reverse()`
so each key travels with its draft. Removing an entry retires its controls after publication.
Adding a new entry creates a new owner even if its draft text matches an old one.
Neither row position nor editable text is a stable key.

The parent's declaration is:

```mojo
field["editors"](ui, self, NoneType(), key=EDITORS)
```

`field` finds the named child field at compile time and routes actions into its
current value. `EDITORS` identifies this child within its parent; the collection
supplies each entry's identity beneath it. `NoneType()` means these editors need
no shared context. This is the API's explicit spelling; it is real remaining
ceremony, not a new language to learn.

Inside each row the text input comes first. The optional **Clear draft** button
comes last, so showing or hiding it cannot shift the input's declaration position.
Clear the draft and type again: the same editor stays mounted, but the returning
button is new. An action captured from the old Clear cannot erase the new text.
If the button must come *before* the input, wrap the conditional button in its own
`KeyedScope` to keep the input's position stable.

## Shared data and local drafts

[shared.mojo](../../src/moxi_demo/authoring_examples/shared.mojo) contains two drafts and
one document. `Desk` owns all three. Each draft receives a `Document` as its typed
context and edits the document only when Apply is clicked:

```mojo
def apply(mut self, mut document: Document):
    document.title = self.text
```

The parent supplies the route:

```mojo
def route_left(mut self, key: Int, action: Action[Draft, Document]):
    if key == LEFT:
        action(self.left, self.document)
```

And declares the child:

```mojo
ui.child(self.left, self.document, Self.route_left, key=LEFT)
```

The read context describes the current document. At dispatch, the route passes the
actual current parent-owned document for mutation. Applying the left draft changes
the saved title visible to both panes; the right draft keeps its unsaved text.
Revert reads that same current document and changes only the draft. There is no
ambient global store or hidden subscription in this example.

## A workspace with nested collections

[workspace.mojo](../../src/moxi_demo/authoring_examples/workspace.mojo) puts these patterns
together. A workspace owns one document and a `Keyed[Group]`; each group owns a
`Keyed[Draft]`. Drafts reuse the pane above. Add, close, reverse, and reset are
ordinary model methods. One root route supplies the shared document; `field`
and the two keyed collections handle the remaining routing. Group Revert receives
that same current document context and uses reference iteration to update each
live draft without changing its key.

Read [the application guide's walkthrough](application-guide.md#combine-shared-context-with-dynamic-children)
to trace Apply through the current owners. The headless checks cover ownership
and scrolled pointer input. To try the same model in a native macOS window, follow
the
[workspace run instructions](../../examples/authoring/README.md). It uses the
current vertical layout; it is a composition example, not a finished workspace
design.

## Updating values versus starting over

| Intent | Operation | Meaning |
| --- | --- | --- |
| Change existing state from a control | Model method | Same owner; host publishes the result |
| Change state from outside control dispatch | `update_model(app, command)` | Run a synchronous command and publish before draining queued work |
| Replace values of an existing owner | Assignment inside a command | Existing queued work can still address that owner |
| Discard a collection's children | `editors.reset()` inside a command | Fresh entries receive fresh keys |
| Start a new native root session | `reset(app, Root(), window, renderer)` | Retire old user input/IME state and owned requests, preserve window lifecycle events, replace the root, and publish output |
| Start a new headless root session | `reset_headless(app, Root())` | Retire owned requests and the old root/retained UI lifetime without a native backend |

For example, assigning a fresh `Counter()` resets the number but keeps the logical
counter. A previously captured increment can still increment it. Root `reset`
rejects that old captured action. Use assignment for updating the same thing;
use reset when old work must no longer apply.

Reset a `Keyed` collection using its method, rather than assigning a newly
constructed collection into an existing owner: restarting its allocator could
reuse identities. At a whole-root reset, fresh collection allocators are safe
because the host lifetime changes too.

Call native `reset` on the UI thread between event dispatches. The built-in
macOS AppKit window and `TestWindow` currently support it; a backend that does
not opt in rejects it before changing the application. The integrated reset
retires queued user input and marked-text state while preserving window
lifecycle events such as resize. `reset_headless` does not clear native input or
publish a native snapshot. See the
[application guide](application-guide.md#requests-and-native-input) for request
scheduling, supported boundaries, and validation limits. The [API inventory](api-status.md)
lists the supported exports; internal retained control records and erased
callback storage are implementation details.

## What this promises

The authoring strategy keeps state and behavior in ordinary Mojo code. It separates
application values from retained interaction state such as focus, selection, and
IME composition. Stable identity lets the latter survive appropriate updates.

This syntax does not promise automatic field tracking, constant-time routing, or
one render per mutation. Selective declaration and paint work are runtime
optimizations with separate evidence. Current examples establish behavior and
teach ownership; they are not performance benchmarks or a human usability study.
