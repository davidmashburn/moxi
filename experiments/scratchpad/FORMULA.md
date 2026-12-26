# Shared formula

## Try two authors on macOS

Use the [pinned Ymo and Mojj revisions](README.md#build-and-check) and the
[Canvas build backend](README.md#installing-from-a-clean-cache). From the
Moxi root, run

```sh
pixi run --locked scratchpad-formula-live
```

1. Click **Disconnect replicas** in either window. In Left, select all of
   `sum` and type `mean`. In Right, put the caret after `sum` and type
   ` of square`, including the leading space. Each window shows its own
   pending edits and result.
2. Click **Reconnect replicas**. Both formulas should read `mean of square`.
   Wait for **11**. Replace the third input, `3`, with `7`. Both results
   should change to **19**.
3. Click **Undo Left author's edit** in Left. Right's suffix survives.
   Both windows now show `sum of square` and **95**. Redo in Left to get
   **19** again. Use **Close peer view**, then **Reopen peer view**.
   Closing both windows ends the session.

Tab and Shift-Tab move focus. Return and Space activate a focused button.
Command-Z and Shift-Command-Z operate on the current author's formula.
Try an incomplete phrase. The old answer disappears while the draft is
invalid. The only supported phrases are `sum`, `mean`, `sum of square` and
`mean of square`.

Both documents live in one process. Disconnect pauses formula updates
between replicas. The five inputs stay shared. The third input accepts
signed decimals with an optional one- or two-digit exponent. Drafts longer
than 96 code points or with magnitude at least `1e100` hide the result.
Evaluation runs after a short delay on the same event loop. Reopening a
window keeps its document and history in memory. This example uses no
journal or network service.

The app processes queued edits against each author's own copy before it
exchanges formulas. If both windows edit the **number** in the same pass,
Right wins because its queue drains last. While an input method is composing
a number, a peer's numeric change waits and both answers show **Pending**.
Cancel the composition to accept the waiting change, or commit a new number
to supersede it. Undo and redo affect the formula only. The shared number
has no edit history.

To build without opening windows or to run the same transitions with
injected AppKit events, use

```sh
pixi run --locked scratchpad-formula-live-build
pixi run --locked scratchpad-formula-live-test "$PWD/formula-frames"
```

The build produces `dist/scratchpad-formula-live`. Choose a new directory
for the paired PNG captures, or omit the path to discard them after the run.

## Headless replay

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

A second replay replaces `b🌱c` after a remote insertion and checks that
each author can undo and redo independently. When an edit joins a skin-tone
modifier or a combining accent to its base, Moxi moves the caret to the
nearest text boundary. Ties go to the earlier boundary.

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


## Native edit identity

The formula field retains AppKit's authoritative replacement range alongside
its ordinary full-value queue entry. Immediately before polling, the app
validates that entry against its current committed formula. Matching evidence
permits a precise edit. A mismatched base keeps the existing full-value
reduction. Numeric and other native fields keep full-value inputs. Evidence
is cleared when consumed, discarded, reset, or reused.

Ordinary backward/forward deletion, word deletion in either direction, and
beginning/end-of-line or paragraph deletion retain the replacement range
observed during that command. The scope does not infer a range from the
resulting string or opt other commands into precise editing. Deleting the
entire field retains the existing whole-value fallback.

Typing into a whole-field selection can retain precise coordinates when
AppKit resolves the captured selection to the same replacement range.
A marked-text commit can retain the original edit range when the editor
observes the entire draft, restores the original text, and confirms the
final replacement at that range. Other compositions, explicit whole-field
replacements, native history, and changes with missing or rejected evidence
use the full-value reducer. Replacing a range with identical text leaves the
document and its history unchanged.

Hidden AppKit replay covers concurrent repeated ASCII and non-BMP insertions,
deletions (including native prefix commands) and selected-text replacements,
mixed queued edits, base mismatch,
opt-out controls, and author-local undo and redo. The native selection bridge
preserves a selected span but does not restore backward selection direction.
Foreground keyboard delivery, arbitrary grapheme clusters, and live transport
are outside these checks.

The repeated marked-commit regression creates an AppKit draft at the start of
`aa` or `🚀🚀`, with a peer inserting X between the original characters. It
requires `insertText` and `unmarkText` commits to retain the original range, then
checks merge and author-local undo/redo through the formula consumer. It also
checks selected replacement, both authors, unchanged provisional snapshots,
and cancellation before exchange. The replay calls AppKit directly in hidden
windows. It does not cover physical input, installed IMEs, partial mark
replacement, stale composition, or arbitrary grapheme clusters.
