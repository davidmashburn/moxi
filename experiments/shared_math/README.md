# Shared math editor

Two windows edit one typeset expression. Each window runs Moxi’s native
`MathEditor` and owns a Ymo document. They run in one macOS process.
There is no server, account, evaluator or saved session. Closing both windows
discards the document.

## Run

Use the [Moxi build environment](../../README.md), Xcode command line tools
and Homebrew HarfBuzz on Apple Silicon. The default sibling checkout is
`../ymo`. Set `YMO_ROOT` to use a different checkout containing `ymo/doc.mojo`.
Tested against Ymo `6e3be01283dd2d08feaf45534a527adaaab72935`. Set
`MOXI_HARFBUZZ_PREFIX` if HarfBuzz is outside `/opt/homebrew/opt/harfbuzz`.

From the Moxi root, run `pixi run shared-math`. To build once and relaunch,
use `pixi run shared-math-build` and then `./dist/shared-math` from the root.

## Try it

1. Alice starts at *x* and Bob at *y*. Type in one window and watch the
   other update. Blue is local. Orange marks the other person's caret or selection.
2. Click **Pause sync**. In Alice's window press ⌘. three times to expand
   the selection from *x* to the numerator, then click **Root**.
3. In Bob's window press ⌘. three times to select the denominator, click
   **Superscript**, and type **3**. Click **Reconnect** in either window.
4. In Alice's window press ⌘Z. The numerator loses its radical, and the cube
   stays. **Redo mine** restores the radical.

Click or drag on the formula to change the selection. Tab visits blanks.
Inside a matrix, ⌘Return adds a row and ⌘, adds a column.

## How sharing works

A seed update gives the two replicas identical stable node IDs. Each author
allocates new IDs in a separate range. A canvas command writes changed node
fields and child links in one Ymo transaction. Ymo's undo manager tracks each
writer’s local edits. The two documents exchange binary state-vector diffs.
Caret and selection positions are transient and use node IDs and offsets.
Sync waits for pointer gestures and marked text composition to finish.

Edits to different slots can coexist. Concurrent writes to the same token
or child link resolve to a single value. Offsets within tokens are clamped,
so they do not follow character insertions. Removing a subtree can hide
changes inside it. For concurrent edits the host validates a preview of the
combined tree before exchanging updates. If the result would be invalid
(such as a ragged matrix), both versions stay separate. Undo on one side
and reconnect. This experiment keeps document history in memory.

## Replay

Run `pixi run shared-math-test` in a graphical macOS session. Set
`MOXI_MATH_NATIVE_EVIDENCE_DIR` to a fresh directory to collect native
window captures. The replay sends keys and pointer events, checks each
editor and its underlying replica, and closes both windows. Only the
replay executable links the native input probes.
