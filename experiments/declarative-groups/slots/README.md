# Named slots for a draft card

[Card](card.mojo) owns a local draft and routes actions against the current shared
document. It always renders the toolbar, then chooses detail or empty according
to whether the card has a draft. Each slot runs inside its own identity scope.
A [typed Mojo surface](blocks/surface.mojo) and a [saved recipe](data/card.calls)
supply the same starting view. For the unassisted authoring trial, start with
the [participant brief](TRIAL.md).

In [custom.calls](examples/custom.calls), changing only the recipe adds a Close
draft button and replaces the empty message with a message and Start a draft
button. Omitting detail inherits the editable Draft field. An omitted toolbar
inherits Save, and an omitted empty slot inherits No draft. An explicitly empty
slot renders nothing. Unknown and repeated slot names fail compilation.
The editor requires the detail slot, where the component guarantees a draft.
Adding a new domain operation requires supplying a typed card action and
exposing it in the recipe vocabulary.

Run from this directory:

```sh
python3 -B check_compiler.py
bash run.sh blocks baseline
bash run.sh data/card.calls baseline
bash run.sh examples/custom.calls custom
bash native_check.sh
```

The two baseline checks edit and save the first card. The custom check opens the
third card, edits the inherited detail field, saves the shared document and closes
that card. The target check also captures a Revert, saves a different title from
another card, edits that sibling again and delivers the captured action. Both
private candidate solutions passed. The starting recipe failed the target check
on the missing dirty warning. Human participation is pending.

The macOS check opens a 480 × 520 pt Moxi window and presses Start a draft and
Close draft via AppKit accessibility. It verifies the third card opens and the
custom empty state returns. The two captured states show the same card
[before opening](evidence/empty.png) and [after opening](evidence/open.png).
Set `MOXI_LIFECYCLE_CAPTURE_DIR` to an existing directory to capture a new pair.
