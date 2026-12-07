# Live call-data toolbar

This experiment loads [toolbar.calls](toolbar.calls) in one running native Moxi
app. Editing labels, order, shortcuts or actions changes the displayed toolbar
without recompiling or restarting. The buttons operate on the app's current
draft and saved counter, so their effects remain visible across recipe changes.

From the repository root on macOS:

```sh
bash experiments/declarative-groups/live-toolbar/demo.sh
```

Edit `toolbar.calls` in any text editor. `cmd+k` increments the draft, `cmd+s`
initially saves it, and `cmd+r` initially reverts it. Button clicks use the same
actions. The file is checked every 250 milliseconds. `demo.sh /path/to/demo.calls`
opens a separate recipe instead of editing the checked-in fixture.

The saved vocabulary is deliberately small:

```python
toolbar(
    button("Apply draft", key="primary", action="apply", shortcut="cmd+s"),
    button("Revert draft", key="secondary", action="revert", shortcut="cmd+r"),
    button("Increment draft", key="increment", action="increment", shortcut="cmd+k"),
)
```

Only `apply`, `revert`, and `increment` actions and `cmd+s`, `cmd+r`, and `cmd+k`
shortcuts are supported. Keys and shortcuts must each be unique. A recipe has
one to six buttons, literal attributes, printable labels up to 42 characters,
and at most 16 KiB of UTF-8. Unknown vocabulary, unpacking, expressions, repeated
attributes, duplicate keys and duplicate shortcuts fail validation. Python's
AST reader parses the call-shaped data without executing it.

Each command's retained identity combines its author key and action. Renaming,
reordering or changing a shortcut keeps that command mounted. Replacing its
action retires the old target, including captured actions and queued targeted
events. Restoring the former action creates a fresh lifetime. A shortcut uses
the current accepted recipe and dispatches through the current `HandlerHost`
control. Exact Command modifier matching avoids stealing an unmodified or
Shift-modified key.

The loader reads one bounded snapshot, validates every command, converts action
and shortcut values to Mojo domain types, then publishes the complete recipe.
An invalid edit displays a diagnostic while retaining the complete previous
toolbar, shortcut map, and counter state. A subsequent valid save recovers
automatically. Temporary missing or unreadable files follow the same policy.

Repeatable checks:

```sh
bash experiments/declarative-groups/live-toolbar/check.sh
bash experiments/declarative-groups/live-toolbar/native_check.sh
```

The first command runs four Python boundary tests and a production `App` /
`HandlerHost` delivery check. The second compiles the current native host into
this experiment's ignored `dist/`, runs the same driver as the interactive
demo, injects synthetic mouse/Command events through AppKit's native callbacks,
and captures the actual running window. It uses a temporary recipe and never
edits the checked-in fixture. An optional argument selects the capture folder.

The [verification record](evidence/2026-12-07/verification.md) contains observed
results, the tested environment, screenshots and remaining limits. This is a
bounded experimental loader and a column of toolbar commands. General command
registries, file watching beyond polling, cross-platform keyboard conventions,
and adoption as a public authoring API remain outside this slice.
