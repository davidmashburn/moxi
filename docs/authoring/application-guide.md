# Building an application

This guide applies the [authoring strategy](README.md) to a document editor,
dashboard, or multi-pane tool. The runnable examples use `moxi.authoring`;
the host integrates with the existing `App` event loop.

## Choose the owner before the control

Start with the data, independently of UI declarations. A document owns saved
content. A pane owns its draft, validation message, and selection of a document.
An application or session owns the open documents and shared services. Retained
controls own interaction state such as caret position and active composition.

Put shared application state in the nearest owner that must coordinate its users.
Two drafts editing one document need one document owner, as in
[shared.mojo](../../examples/authoring/shared.mojo). Keeping a second
independent document copy in each pane would require a synchronization policy.
Copying a value for display is different from creating another authoritative owner.

Do not start with a universal store. Lift shared state when a second consumer
appears; keep independent drafts local. A larger application may benefit from a
store for undo, persistence, transaction rules, or cross-screen commands. That
store is an ordinary domain object. Neither this authoring API nor Xilem-style
reconciliation eliminates the need to decide where shared state belongs.

## Make changes through methods

Give commands domain names: `rename`, `apply`, `delete_document`, `reload`.
`render` reads values and declares controls. Keep validation and business rules in
methods that can be exercised without a renderer.

For a small program, a method can directly update its owner's fields. For a larger
one, use a domain method that checks permissions, document identity, and revision
before accepting an edit. The shared example deliberately uses last-write-wins;
it does not implement conflict detection. Two long-lived drafts usually need a
base revision and an explicit policy for stale Apply operations.

State outside normal control dispatch must enter through a publishing boundary.
`update_model(app, command)` runs a synchronous command, refreshes
declarations, and rebuilds the view. This ensures removed controls are retired
before queued work can be delivered. Directly mutating `app.component.root` and
later delivering queued work skips that guarantee.

### Derive status from current values

The shared-draft example needs no extra dirty flag or synchronization callback:

```mojo
def is_dirty(self, document: Document) -> Bool:
    return self.text != document.title

def revert(mut self, document: Document):
    self.text = document.title
```

`render` reads `is_dirty(document)` for the status label and declares
`ui.button("Revert", Self.revert)`. Apply writes the shared title; Revert reads
that title and replaces only this draft. If a sibling saves, a draft can become
dirty without changing its own text. This definition compares against the
**current saved value**, not the value when the pane opened. Products needing
conflict detection should model that original revision separately.

The host refreshes declarations after commands, so shared readers see the new
title. This is not a fine-grained subscription: the example demonstrates simple
ownership and derived values, without claiming constant-time shared updates.
The [routed check](../../examples/authoring/draft_revert_check.mojo) exercises
sibling Apply, Revert captured before that save, nested reordering, and rendered
Clean/Dirty status.

A group can apply the same command to its drafts without indexing:

```mojo
def revert_group(mut self, document: Document):
    for ref entry in self.drafts.entries:
        entry.value.revert(document)
```

Declare `ui.button("Revert group", Self.revert_group)` in the group's `render`.
The handler's second parameter receives the current shared context at delivery.
Each keyed entry contains an identity (`key`) and a draft (`value`); `for ref`
lets the method mutate that draft in place while preserving its identity. Prefer
direct or reference iteration when positions are not part of the operation.

## Keep controls named

`ui.text_input("Name", self.name, Self.rename)` draws a label and gives the
editor that accessible name. If the layout already declares a visible label,
use `show_label=False` to keep the accessible name without drawing it twice.
`ui.checkbox` supports the same option. Keep the text input's `show_label`
setting fixed within a mount: its visible label occupies a declaration slot.

## Compose with the smallest useful context

A pane declares the type of shared data it needs. A parent routes its actions into
the current child and shared owner. Use `field` for a direct child field with the
same context; use an explicit route when selecting a different owned object or
enforcing a mutation rule. These routes are ordinary functions, so their authority
and cost are visible.

Prefer a document or focused service context to the entire application. This
reduces coupling and makes permission boundaries easier to review. Context in this
API is a value passed during declarations and a current mutable owner
supplied during action dispatch; it is not dependency injection with automatic
ancestor lookup, nor a fine-grained subscription.

Passing context through many intermediate panes can still be repetitive. First
check whether those panes need to own state or merely factor a declaration
function. Introduce a shared access mechanism only after a real application exposes
the repetition. A global object with every service makes short examples easier but
does not establish scalable ownership.

For linked tables and plots, identify what each view consumes before sharing
derived data. Display order can belong to the table while plots use source
order, and a stable key can carry selection across both views. Data Workbench
and Investigation Tools exercise this design with `Component` and `App`.
[Performance lessons from both applications](../performance.md#keeping-work-proportional-to-the-interaction)

### Combine shared context with dynamic children

The [workspace example](../../examples/authoring/workspace.mojo) combines the
smaller examples: one saved document, several groups, and several local drafts
per group. All drafts use the existing `Draft` pane from `shared.mojo`.

The root owns the document and routes actions into its current groups and
document. Below that boundary, each group passes the same `Document` context
to its keyed drafts with `field`. `Keyed` routes by entry key at each level;
the application does not write a route for every draft or reserve globally
unique integer ranges. Two groups may both have a draft with local key 1.

Follow an Apply action from the outside in: the root selects its current
document and groups; the outer collection selects the group; the field route
selects that group's drafts; the inner collection selects the draft; the draft's
method writes its text into the document. Reordering moves entries, so these
selections still reach the same owners. Removal retires that path after
publication. The runtime checks the captured control's lifetime before invoking
the route.

This reduces repeated routing code while keeping ownership explicit. It still
requires `Pane.Context`, typed `UI` parameters, field names, and stable sibling
keys. Context flows through declarations even if an intermediate group does not
read the document. The example uses last-write-wins and full declaration
refresh; it does not add revision checks or fine-grained subscriptions.

## Give dynamic children durable identity

Use `Keyed` when children are inserted, removed, or reordered. Keep its entries
intact when moving them. Use `remove(key)` to close a child, `append(value)` to open
a new one, and `reset()` to discard all children while preserving the allocator.
Publish those changes before delivering pending work.

A stable key says “this is still the same child,” not “these values are equal.”
Changing an existing draft's text is a value update. Closing a document and opening
a different one in the same visible row is usually a new child lifetime. Remove
and append in that case, rather than replacing the value under the old key.

For hand-written dynamic declarations, use the runtime's structural scopes and
distinct stable keys. Do not derive identity from current sort order. Ordinary
fixed sibling positions are appropriate only while their logical structure is
fixed. A conditional same-kind control can otherwise inherit the previous
control's interaction state and pending action identity.

## Requests and native input

Keep side effects out of `render`. A handler can record a request intent; the host
starts work once and delivers a result through the owning scope. Work aimed at a
particular control must capture that target's identity when scheduled. Stamping
an old result with the current lifetime on arrival defeats stale-work protection.

There are two different decisions: whether a result still belongs to a live owner,
and whether it is still the latest result for that owner. Lifetime checks solve
the first. Search-as-you-type, for example, also needs request ordering or
cancellation so an older query cannot overwrite a newer result while the pane is
still open. Cancellation alone is not proof that a completion cannot arrive.

A full root reset must be one host transaction:

1. Invalidate old native input/IME state, including queued user input and
   marked-text state; preserve window lifecycle events such as resize.
2. Cancel and retire request scopes belonging to the old session.
3. Replace the root lifetime and clear its retained interaction/scroll state.
4. Publish the new layout, text-input state, and accessibility snapshot before
   accepting new work.

Use the supported entry point at the UI-thread host boundary, between dispatches:

```mojo
from moxi.authoring import reset

reset(app, Workspace(), window, renderer)
```

The supported backend clears queued user input and native interaction state
first, while preserving window lifecycle events such as resize. The host then
cancels its request scopes, replaces the root, clears retained interaction/scroll
state, and renders the replacement, including accessibility. Do not deliver an
event you polled before this transaction. Continue using the same `App` and
window binding; constructing another `App` is not a session reset.

Use `reset_headless(app, Workspace())` only without native input. It cancels owned
requests and resets App/model state, but does not flush a window or publish a
native snapshot. The built-in macOS AppKit window and `TestWindow` implement the
reset capability. A backend that does not opt in, including the built-in
non-macOS native variants, rejects native `reset` before changing the root.

Within a session, native keyboard and pointer input follows sequential dispatch:
click or Tab first, then typing uses the resulting focus. macOS accessibility
focus setters also enter this ordered stream as addressed `FocusEvent`s. Focus
changes neither activate a button nor edit a field. Explicit blur applies only
to its currently focused target and survives a view rebuild; Tab, pointer input,
or a new focus request can focus a control again. Native focus ingress currently
supports text fields. This is separate from AXPress, which fields do not expose.

Normalized event recordings now emit version 2 to preserve the focus flag. The
reader still accepts version 1 recordings; older readers must be upgraded before
consuming newly recorded events.

Explicitly targeted delayed work must additionally reject retired targets. A late accessibility
callback from an old retained object can arrive in a new native queue, so clearing
the queue alone is insufficient.

### Schedule a bounded action completion

The initial request adapter runs a parameterless button action when work succeeds:

```mojo
from moxi.authoring import schedule_action, complete_action

# The adapter obtains a live button target from its host binding.
var request = schedule_action(app, button_target, 1, "Refresh", 60.0)
# Check request.handle.is_valid(): capacity limits can reject scheduling.
# A worker adapter returns to the UI thread before completing:
_ = complete_action(app, request)
# App.run advances tasks normally. A headless driver can advance explicitly:
_ = app.advance_tasks(0.0)
```

`delay_seconds` is a deterministic completion timer; completion may be supplied
earlier. When `schedule_action` replaces its own action for the same target and
key, it retires the old timer or queued result without enqueuing a cancellation.
If the pending queue rejects the replacement, the prior queued action stays
eligible for delivery until a retry succeeds or its owner retires.
Ordinary scheduler replacements still expose stale results. The ready queue
remains bounded. If it fills, `complete_action` can accept a completion whose
result is dropped. Check `app.requests.dropped_count()` for capacity losses.

Removed controls and root reset discard their owned scopes and queued results,
while unrelated App requests remain current and keep their queue slots.
Retirement does not enqueue cancellation notifications for a vanished owner.
`RequestScheduler.discard_scope` implements this behavior.
Ordinary `cancel_scope` retains its cancellation-result behavior.
Consumed or overflow-dropped request results release their underlying task records.
Standalone tasks retain their explicit `forget_task` history contract.
`App.advance_tasks` is the only result-delivery consumer. Do not pop `app.requests`
from a second bridge. Failed/cancelled results retire the pending callback without
running its success action. Scheduling requires a live button target; other
control kinds are not supported by this adapter.

This is not a general payload, error, progress, or network store API. An application
with those needs must add an adapter with equivalent owner and ordering checks;
do not squeeze a payload into a parameterless action. Model handlers can record
intent for such an adapter without starting side effects in `render`.

Production tests exercise the actual macOS queue, renderer, late accessibility
callbacks, sequential input, request delivery, and reset. They inject events; they
do not establish physical keyboard/IME behavior or GTK parity.

## Preserve the distinction between data and a running host

Copy application data when a domain operation needs a copy. Do not use host copying
as the ordinary way to update a screen. A host copy is an independent delivery
owner, even if its model values and control IDs initially match. A move preserves
the existing owner. `App` itself is not implicitly copyable.

Persist domain values, not runtime control IDs, delivery scopes, or caret internals.
Loading a different document/session usually creates a new lifetime; refreshing
values for the same document may preserve it. Make that choice explicit at the
application boundary. The native Python host provides a [dataclass-based session
file](../python.md#resume-a-component-on-its-next-launch) for this pattern.

### Save a model and undo its edits

In Mojo the boundary is a struct you own. Put the data that should survive a
restart in a `SessionState`. Keep hover, pointer capture and other interaction
state on the component. For a component with a `model: Counter` field, one
call restores the model before the first view and saves it on normal exit.

```mojo
var session = SessionFile[Counter]("counter.json")
App[CounterComponent].run_session(component, bounds, window, renderer, session)
```

To enable undo independently, add a single declaration to the component
that owns the model. Import `HistoryOptions` and `HistoryMode` from `moxi`.

```mojo
struct CounterComponent(Component):
    comptime history_options = HistoryOptions[Counter, HistoryMode.TREE]
    var model: Counter

    # Keep the existing constructor, build and update methods.
```

`App` records changes to `model` during user input. A press, drag and release
form one edit. Cancellation keeps the movement already shown. Focus changes,
hover, frame ticks and background completions do not create edits. Keep
transient fields outside `model`. It must support independent value copies
and equality. No session file is required.

| Keep | Component declaration value |
| --- | --- |
| One undoable edit and its redo | `HistoryOptions[Counter, HistoryMode.SINGLE]` |
| All edits along the current path | `HistoryOptions[Counter]` |
| Up to 50 edits along the current path | `HistoryOptions[Counter, HistoryMode.LINEAR, 50]` |
| Alternate futures after undo | `HistoryOptions[Counter, HistoryMode.TREE]` |

The standard `App` window loops connect **Edit → Undo** and **Edit → Redo**
on macOS and GTK. Use ⌘Z and ⇧⌘Z on Mac, or Ctrl+Z and Ctrl+Shift+Z on Linux.
Native Mac text editors retain their own commands while focused. For optional
buttons in `build`, use `view.add_undo_button(2)` and `view.add_redo_button(3)`
with unused IDs. Moxi routes them and updates their enabled state.

For custom controls, `app.can_undo()`, `app.can_redo()`, `app.undo()` and
`app.redo()` use the same history. Inspect `app.redo_branches()` and pass
a zero-based branch to `app.redo(index)` to choose another future. To group
several operations explicitly, call `app.begin_history_edit(label)`, then
`app.commit_history_edit()` or `app.cancel_history_edit()`.

A custom event loop can use `AutomaticHistory` and `dispatch_with_history`
as in the [gearbox controller](../../examples/gearbox_demo/controller.mojo).
The [window loop](../../examples/gearbox.mojo) publishes command availability
with `window.set_history` whenever it renders.

For full control over recording, use standalone `History`. This example defines
the model, records an explicit edit and saves the result.

```mojo
from moxi import History, HistoryMode, SessionFile, SessionState

struct Counter(SessionState, ImplicitlyCopyable, Equatable):
    var count: Int

    def __init__(out self):
        self.count = 0

def increment(mut model: Counter) raises:
    model.count += 1

def main() raises:
    var session = SessionFile[Counter]("counter.json")
    var model = session.load()
    var history = History[Counter](mode=HistoryMode.TREE)
    _ = history.edit(model, "Increment", increment)
    session.save(model)
```

The struct's field names become JSON keys. A missing file gives you a fresh
model. Older files use constructor defaults for newly added fields. Implement
`validate(self) raises` when your model has rules such as “one angle per
shaft.” Restore also validates nested `SessionState` records retained from
constructor defaults, including those in lists, sets and optionals.

For an omitted custom `SessionValue` field, restore keeps the default without
calling the codec or inspecting its fields. If the custom type also implements
`SessionState`, restore calls its `validate()` method. Check the default's
internal fields there or in the enclosing model's validator.

A failed restore leaves the live model intact. A successful save replaces the
previous file atomically. When two windows use the same path, the last
successful save wins.

The codec handles strings, booleans, integers through 64 bits, finite
`Float32` and `Float64` values, nested records, `List`, `Set`, and
`Optional`. Implement `SessionValue` to give a type its own wire format.
The gearbox uses this for enum names so Python and Mojo can read the same file.

JSON `null` means an absent `Optional`. Saving a present value that also
encodes as `null` fails before replacing the previous file. For example,
to distinguish an unset field, an explicit clear and a value, use a custom
`SessionValue` with a tag for each state.

The callback passed to `edit` is one undo step. If it raises, the model
rolls back. For an edit spanning several events, call `begin` on the first
change and `commit` once at the end.

```mojo
history.begin(model, "Adjust counter")
model.count += 1
model.count += 2
_ = history.commit(model)
_ = history.undo(model)
_ = history.redo(model)
```

| Retain | Configure |
| --- | --- |
| One undoable edit and its redo | `mode=HistoryMode.SINGLE` |
| Every edit along the current path | `mode=HistoryMode.LINEAR` (default) |
| Up to N edits along the current path | `limit=N` |
| Alternate futures after undo | `mode=HistoryMode.TREE` |

`redo_branches(model)` lists the immediate choices in creation order.
`redo(model, index)` follows one. Plain `redo(model)` retraces the last-used
branch. `cancel(model)` rolls back an open edit. An edit that ends where it
started preserves redo. Restoring a session starts a new in-memory history
when the app constructs a fresh component. An external change to the tracked
model disables navigation until the next edit establishes a new starting point.

The save and undo boundaries can differ. For example, save a session struct
containing both a document and a zoom level, and pass only the document to
`History`. History relies on independent value copies and value equality.
Even single-step undo needs before and after values for one edit. A large
asset can be represented in the model by an immutable revision ID.

The [Mojo gearbox](../../examples/gearbox.mojo) runs with `pixi run gearbox-mojo`.
Crank, undo, shift ratio and undo again to see two redo branches. Reopen the
window to resume the mechanical state with fresh controls and history. Each
demo has its own file by default. To open a Python gearbox save in Mojo, run
`./dist/moxi-gearbox "$HOME/Library/Application Support/Moxi/gearbox.json"`
after building with `pixi run gearbox-mojo-build`. This saves subsequent edits
to that path. See the [Python version](../python.md#undo-and-redo-an-edit) for the same exercise.

## Check behavior, then measure work

Test commands without UI where possible. Add UI tests for the ownership boundaries
that matter: editing one draft leaves another alone; reordering preserves the
intended editor; closing a child rejects its pending work; root reset rejects old
work and accepts new work; a shared save obeys the domain's conflict policy.

The [authoring behavior checks](../../examples/authoring/README.md) include
[`check.mojo`](../../examples/authoring/check.mojo),
[`workspace_check.mojo`](../../examples/authoring/workspace_check.mojo), and
[`draft_revert_check.mojo`](../../examples/authoring/draft_revert_check.mojo).
They exercise real captured actions and targeted text delivery. Their control
lookup by kind and ordinal is test scaffolding, not application authoring code.

Measure model work, declaration work, layout, paint generation, and native drawing
separately before optimizing. A small state change can still trigger broad work;
ordinary fields do not automatically create a dependency graph. Cache or narrow
expensive boundaries only with a clear invalidation rule. The runtime must handle
selection, focus, and composition changes even when domain values look unchanged.

To evaluate an authoring change, run the same edit sequence against both
implementations. In the [pin and reorder check](../../experiments/declarative-groups/editors-lesson/follow-up/README.md),
queue text in the pin and reverse the list before delivery. Check both copies
*and the untouched sibling*: a route that writes to the first visible row
looks correct until the order changes. These experiments guide what the
examples teach; the production contract is tested separately.

To run the production contract checks from this repository:

```sh
pixi run --locked mojo run -I src tests/authoring.mojo
pixi run --locked native-authoring  # macOS: real backend with injected events
MOXI_AUTHORING_OPEN_WINDOW=1 pixi run --locked native-authoring  # attached-window smoke
python3 examples/authoring/run.py
```

The portable test also drives timers and input through `App.run`, so the API is
checked against the normal event loop. By default the native test checks the
backend queue and publication ABI without opening a window. The optional smoke
opens and closes a real AppKit window to exercise attached input-context cleanup.
Both modes inject events; neither verifies physical input or a real IME session.

## Mounting a model inside a Component application

Playground's [browser](../../src/moxi_demo/demo_browser.mojo) is a mixed-style
example: its shell remains a `Component`, while its application lessons use
`ComponentSlot[HandlerHost[Model]]`. Forward the slot's events and clipboard
operations, and forward each host's `reconcile_requests` from the parent.

For a child replacement, call `host.reset_model(Model())` and rebuild the parent
before dispatching more input. This retires controls and captured actions without
replacing the parent `App`. It does not clear a native queue. Playground defers
replacement until the current native input batch has drained, then rebuilds and
renders before accepting another batch. Use `reset(app, model, window, renderer)`
for a whole-window reset instead.

Multiple hosts need disjoint control IDs even after many resets or dynamic child
additions. Playground reserves an ID region above its fixed component IDs and
uses the same `id_stride` for all authoring hosts, with a distinct slot-offset
residue for each host. Standalone hosts use the default stride of one.
The root-oriented `schedule_action` helper still takes `App[HandlerHost[Model]]`;
Playground does not add asynchronous request APIs to these embedded lessons.
Request reconciliation retires stale work; it does not route live completions.
An embedded asynchronous host also needs an explicit owner-based completion
route, independent of the currently focused page. The Playground lessons do not
schedule requests, and its ordinary target-based event route does not provide
that contract.
