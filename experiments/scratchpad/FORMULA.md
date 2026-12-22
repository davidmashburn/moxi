# Shared formula replay

Run from the Moxi checkout with sibling `ymo` and `mojj` checkouts.

```sh
pixi run --locked scratchpad-formula
```

## Concurrent insertion and reconnect

Both authors insert at the start of `square`. Actor 1 types `me` then `an`
as one undo group. Actor 2 inserts ` of ` and selects `square` backwards.
The replay delivers the second packet twice before the first. Ymo holds
the tail until the missing prefix arrives. Actor 1's insertion sorts first,
so the selection moves from anchor 10 and cursor 4 to anchor 14 and cursor
8 in `mean of square`. The other direction catches up by exchanging diffs.
Replaying the original packets must keep the selection and the result 11.

Each author undoes and redoes their own insertion while both views remain
mounted. The replay compares text, Ymo clocks and delete sets after sync.
A deletion can leave clocks equal even when the visible text differs.
The replay uses Ymo's manual clock and explicit group boundaries.

The fixture temporarily makes actor 2 a viewer. Typing, undo, redo and
an incoming update from that viewer are refused. A control document accepts
the same bytes and shows the extra `x`. The viewer still receives changes
from actor 1. This checks a local permission supplied by the fixture.
It does not authenticate senders or validate the provenance of relayed edits.

## Replacement, append and evaluation

Two Moxi text fields start at `sum`. Offline, one author replaces it with
`mean` while the other appends ` of square` in two inputs. Both
replicas exchange Ymo diffs. The replay checks that the first caret stays
after `mean`, the second selection follows `square`, and moving focus to Evaluate
in one view leaves the other focused on its editor.

The fake worker takes local snapshots of a versioned five-number dataset.
Changing the third value from 3 to 7 moves the mean of squares from 11 to 19.
The replay checks Moxi paint commands in both views after out-of-order
completions, including a late worker that missed cancellation. A change to
the formula or dataset version clears the displayed result on refresh.
Repeating synchronization with unchanged inputs keeps 19 visible in both
views and preserves focus and selection. The replay then checks each
author's single undo group and replays both redos after view teardown.

## Unicode editing

The headless replay replaces the final letter in `a😀b` with `𝑥`, then
replaces the emoji with an e and a combining acute accent. It checks
forward and backward selections across synchronization, undo, redo and
duplicate updates delivered out of order. Moxi counts code points. The
adapter converts both ends of each edit and selection to UTF-16 units for
Ymo and converts resolved positions back before updating the field.

Evaluation still uses four compiled Mojj phrases. The Unicode case exercises
editing without evaluating the draft.
Only formula updates cross replicas. The headless replay uses no parser,
native window, persistent history, network service or background thread.

## Hidden AppKit replay

On macOS, run this block from the Moxi root in the locked Mojo environment.
Use the [scratchpad revisions](README.md) for `YMO_ROOT` and `MOJJ_ROOT`.
The replay creates a new capture directory and refuses an existing path.
Use the offscreen test host shown here. It prohibits activation, orders
windows out and aborts if the backend tries to use the system clipboard.

```sh
(
  set -eu
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  clang -O2 -fobjc-arc -fmodules -c native/tests/macos_window_offscreen_replay.m -o "$tmp/window.o"
  clang -O2 -fobjc-arc -fmodules -c native/macos_text.m -o "$tmp/text.o"
  mojo build -O2 -I src -I experiments/scratchpad -I "$YMO_ROOT" -I "$MOJJ_ROOT/src" \
    -Xlinker "$tmp/window.o" -Xlinker "$tmp/text.o" \
    -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker CoreText \
    experiments/scratchpad/formula_view.mojo -o "$tmp/formula-view"
  "$tmp/formula-view" "${FORMULA_CAPTURE:-formula-captures}"
)
```

Each window has its own event queue, column runtime, Ymo replica and
request scope. The first pair replaces `b` in `a😀b` with `𝑥` in one window,
then replaces `𝑥` with `c` in the other. The second pair exercises the
duplicate out-of-order diff and grouped undo. In the third pair the left
AppKit field editor replaces
`sum` with `mean`. The right canvas receives two text callbacks and six
Shift+Left events. The selection follows `square` from (13, 7) to (14, 8)
as the remote edit arrives. Tab moves only the left view to Evaluate.

Compare `before-right.png` with `merged-right.png` for the selection and
the invalidation of 55. The replay checks the editor ink and label raster,
then compares PNG bytes within the run. Selection alone must change the
image. Late results must leave both images at 19. Reopening the left window
keeps the document but retires the old input queue and request scope.
The right image must survive without repainting. Command+Z and
Shift+Command+Z target document history with focus outside the field.
After redo, both views evaluate the restored formula again.

This exercises direct AppKit field and canvas callbacks in hidden windows.
It does not test foreground keyboard routing, the field editor's own undo
stack, IME composition, VoiceOver, live transport or asynchronous timing.
The headless replay retains the permission and state-vector checks.
