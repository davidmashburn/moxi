# Authoring guide examples

Read the [guide](../../docs/authoring/README.md), then run from the repository root:

```sh
python3 examples/authoring/run.py
```

`counter.mojo`, `editors.mojo`, and `shared.mojo` introduce individual patterns.
Their models live in [moxi_demo/authoring_examples](../../src/moxi_demo/authoring_examples/)
and are shared by the runners, native windows, and Playground pages. Open
`pixi run demo` and choose **Editors** under Getting started. Pin First, reverse, then edit the pin.
Continue with Counter, Form, Shared document, or Workspace.
The Demo tab shows the running model alongside an excerpt; Source names the
complete model file. Counter and Form also retain `pixi run counter-demo` and
`pixi run form-demo`. The other standalone lessons run with `pixi run authoring-editors`,
`pixi run authoring-shared`, and `pixi run authoring-workspace`.

`workspace.mojo` combines the introductory patterns in one application. Groups
share a document, and each keyed group owns keyed drafts. Add, close, reverse,
and reset use ordinary methods. One handwritten route supplies the shared
document.

For lower-level component composition and layout, open Nested Containers,
Composed, Rows, Alignment, Wrapped Text, or Wx Style in the Playground.
Plotting, scene, Metal, fractal, and Live Script pages use specialized rendering
and host paths.

To compare editor implementations, run the [pin and reorder check](../../experiments/declarative-groups/editors-lesson/follow-up/README.md).
It checks both displayed copies, the untouched sibling, and queued input across repinning.

`check.mojo` verifies the introductory examples. `workspace_check.mojo` checks
nested reorder, current-value action dispatch, retirement of whole groups and
individual drafts, surviving sibling actions, root reset, and pointer editing
after scrolling. `draft_revert_check.mojo` checks dirty status after a sibling
save, draft and group Revert through nested reordering, preserved keys and order
for added and empty drafts, and rejection after group removal and replacement.
The runner compiles and executes all four applications and all three checks
against production `moxi.authoring`.
The checks also run in the standard test and portable headless CI lanes.

The workspace check locates controls by internal structural paths and declaration
positions. That is test scaffolding, not code application authors need to write;
changing the example's control order can require updating those selectors. The
automated checks are headless: they exercise hit testing and scroll preservation,
but do not establish native visual fit, human usability, or rendering performance.

For an interactive macOS window using the same counter model:

```sh
pixi run --locked authoring-counter-build
./dist/moxi-authoring-counter
```

`window.mojo` connects the model to the existing `App.run` loop. Native reset
support is currently macOS AppKit only; the guide explains other backend limits.

For the nested workspace on macOS:

```sh
pixi run --locked authoring-workspace-build
./dist/moxi-authoring-workspace
```

`workspace_window.mojo` uses the same `Workspace` model in a 640 by 720 window.
The ordinary column scrolls automatically; there is no example-specific scroll
state. Try this sequence:

1. Click inside Alpha's first draft, select its text, and type a new title. The
   saved title stays unchanged until you click Apply. Status becomes Dirty when
   local text differs from the saved title. Apply can make another draft dirty
   without changing that draft's text; Revert copies the current saved title into
   just the selected draft.
2. Reverse drafts, then reverse groups. Scroll to Alpha and find the edited text
   still attached to its original draft.
3. Add a draft, close the first draft, and reset drafts. Reset creates a fresh
   draft; it does not change the shared saved title.
4. Add and close groups. Scroll to reach lower controls; shrinking the content
   clamps the scroll offset.

The November 1 native smoke check verified pointer editing, Apply, nested
reorder, scrolling, and draft reset. The layout is deliberately a long form,
not a finished workspace design: repeated actions and labels use considerable
vertical space. An accessibility-driven click on a text field did not focus it
in this check; a coordinate pointer click did. Button accessibility activation
worked. A subsequent native probe isolated a missing accessibility-focus input
path: focus setters now queue an addressed `FocusEvent`, while fields continue
to reject button-style AXPress. Regression checks cover focus/blur, same-batch
typing, retired/disabled targets, and publication without input feedback. The
exact operation behind the automation tool's original click remains unknown;
this is not an accessibility conformance claim. Physical IME, window resizing,
performance, and unassisted human authoring were not evaluated in this smoke check.

## Make this counter yours

Start at the Moxi checkout root on Apple Silicon macOS with the
[quick start prerequisites](../../README.md#quick-start). Use one Bash session
with Mojo 1.1.0 on PATH (for example, enter `pixi shell` first) and no other
Moxi installation or import overrides. The example runner `examples/authoring/counter.mojo`
imports the demo package. Copy the [model](../../src/moxi_demo/authoring_examples/counter.mojo)
instead, so both the check and window import your local `counter.mojo`.

```bash
repo="$PWD"
work=$(mktemp -d "$HOME/my-counter.XXXXXX")
echo "$work"
mkdir "$work"/{source,lib,app}
cp -R src/moxi "$work/source/"
(cd "$work/source" && mojo precompile moxi -o ../lib/moxi.mojoc)
cp src/moxi_demo/authoring_examples/counter.mojo "$work/app/"
cp examples/authoring/{check_counter,window}.mojo "$work/app/"
cd "$work/app"
mojo run -I ../lib check_counter.mojo
```

Expect `PASS: Count: 1`. The check captures and delivers the Increment button
action. In your local `counter.mojo`, change `self.count = 0` to `self.count = 10`
and `self.count += 1` to `self.count += 2`. Rerun the last command. It should
exit nonzero with `FAIL: increment is visible`. In `check_counter.mojo`, change
`root.count == 1` to `root.count == 12` and rerun for `PASS: Count: 12`.

Still in `$work/app`, build the same model into a window without launching it.
Only the compiled core is on the extra Mojo import path. Compile the AppKit
host from the matching checkout so Clang can find its headers and includes.

```bash
clang -O3 -Wall -Wextra -Werror -fobjc-arc -fmodules \
  -c "$repo/native/macos_window.m" -o ../lib/host.o
mojo build -I ../lib -Xlinker ../lib/host.o -Xlinker -framework \
  -Xlinker Cocoa window.mojo -o counter-app
```

## Embedded page lifetime

Playground remains a `Component` application. It mounts each authoring model
through `ComponentSlot[HandlerHost[...]]`, forwards clipboard and request
reconciliation, and preserves models while switching pages. Reset replaces only
the selected model. The native loop finishes its current input batch before
publishing replacements, so already-queued input cannot act on a new model and
unrelated navigation, resize, or request work is retained. Addressed callbacks
from retired controls are rejected by monotonic, disjoint control IDs.

Request reconciliation retires stale owned work; live asynchronous completion
delivery requires a separate owner-based route that Playground does not provide.
These lessons schedule no requests. See the
[embedding contract](../../docs/authoring/application-guide.md#mounting-a-model-inside-a-component-application)
before adding asynchronous work to an embedded lesson.

Form keeps its name/hint, Unicode editing, selection, clipboard, composition,
and submission behavior. Its presentation now uses the authoring column's
16-pixel padding and standard control heights instead of the old panel frame.
Workspace uses the existing content portal to scroll its complete nested form.
`tests/demo_authoring.mojo` covers embedded editing, identity, and scrolling;
`tests/native_demo_authoring.mojo` covers native queue order, reset, and late
accessibility callbacks. These probes do not establish physical IME or VoiceOver
conformance.

## Workbench boundary

The Data Workbench toolbar/filter/import region remains a lower-level component.
Its threshold editor feeds numeric parsing, data filtering, table scroll reset,
and plot refresh; its import editor shares clipboard and layout handling with
that region. Moving only these controls into authoring would add a state/output
adapter while losing the existing compact row layout. The current authoring
column does not simplify this boundary. Revisit after a standalone panel has a
clear ownership and commit contract; this migration adds no Workbench wrapper.
