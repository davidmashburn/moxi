# Two artists in separate Ink windows

Try two native macOS processes on the same computer. Each artist has a
drawing, an undo stack and a private palette review. They can work
independently, receive the latest edits once or share continuously. The
room exchanges [ymo snapshots](mailbox.md) through trusted local files.
The palette assistant is a script.

**Share can reveal colors you undid or replaced.** A peer can
read earlier paints even when they never appeared on that peer's screen.
[The publication test](disclosure.md) shows the actual values. Unaccepted
suggestions, previews and pins stay out of the replicated document. For
a finished picture without the edit history, export SVG. To keep editing
together with a fresh history, [start a new edition](#start-a-new-edition).

## Start a fresh drawing

Use the [same environment and ymo revision as the paired demo](README.md#run).
Run from the Moxi root in the activated Mojo environment. Pick a new
directory under a trusted local parent. Keep this directory on one Mac.
Anyone who can read the parent can inspect both artists' local files.

```sh
trial=$(mktemp -d "$HOME/Ink-pair.XXXXXXXX")
bash experiments/ink_collab/live.sh build "$trial/bin"
artist="$trial/bin/artist"
room="$trial/room"
"$artist" init "$room"
"$artist" window "$room" 1 &
"$artist" window "$room" 2
```

The windows open side by side when the screen is wide enough. On smaller
displays they overlap. The artist numbers are fixed local slots. Anyone
with access to the room files can use either slot. Run either window
command again to reopen that drawing. Each opening starts paused. The second window for an
occupied slot should refuse to start. Run `init` only once.

## Try it

1. Artist 1 paints the **Left wing** with **Q**. Artist 2 paints the
   **Right wing** with **W**. Each sees one change. You can also click
   the [exposed fill of either upper wing](picking.md). Eyes, highlights,
   the body and lower wings ignore clicks. Picture clicks are disabled
   during a private preview. Repeating a paint restores gold. **Z** undoes
   a local edit from this opening.
2. Artist 1 chooses **Share** with **C**. Artist 2 chooses
   **Receive** with **G**. Artist 2 now sees teal and violet, stays
   paused and has sent nothing. Artist 1 still sees teal and gold.
   Artist 2 presses **C** to share. Both should see both colors.
3. Artist 1 presses **D** to pair colors, **S** to pin coral, then
   **V** to preview it. Check that artist 2 still sees teal. Artist 2
   presses **W** to change violet back to gold.
4. The preview closes. The changed right wing invalidated the proposal.
   **R** recomputes the pairing. **1** retries the exact pinned coral
   against the latest drawing. Either way, **A** separately accepts the
   new review. **X** dismisses it. The fixed suggestion on **P** depends
   only on the left wing.
5. After accepting coral, let artist 2 paint the left wing violet. Artist
   1 can press **L** to [reapply coral](last-paint.md) as a new paint.
   **H** handles the right wing. **M** dismisses the displayed offers.
   An offer says a paint was replaced. It cannot tell whether the
   replacement was concurrent or deliberate.
6. **U** pauses automatic sharing. Edit either wing and check the other
   window. **G** merges a peer's latest publication into the local
   drawing without sending anything. **C** resumes by publishing local
   history first and then checking the other artist's mailbox. **Pause**
   and **Share** have separate keys and positions. Clicking **Pause**
   again keeps new edits private until you explicitly share.

Closing a window drops its pending review, pins, recovery offers and
undo stack. The committed local drawing survives. Close the window and
export its last saved drawing to a new directory, including any edits
made while paused.

```sh
"$artist" export "$room" 1 "$trial/first-export"
```

Open `first-export/drawing.svg` in Ink. Export reopens and verifies the
file, never accepts a review and never pulls in unseen peer changes.

## Start a new edition

Close the source artist's window. Give the new room a single unused
directory name. The command places it beside the original room. In the
example below artist 1 publishes their **saved** colors, including any
paint they made while paused. No pending preview is applied.

```sh
"$artist" edition "$room" 1 spring
"$artist" window "$trial/spring" 1 &
"$artist" window "$trial/spring" 2
```

Artist 2 should press **G** before painting. This loads both colors from
artist 1 without publishing anything. Each artist can then edit, undo
their new work and choose when to start sharing. The [edition test](edition.md)
shows what stays behind. The old room still exists. An edition does not
revoke access to the original, and future sharing includes new history.
If publication fails, check the source and retry with a new name. Room
creation and the first publication commit separately.

## What is durable

The room contains the base SVG, room identities, a sender journal per
artist and host lock files. Local journals are sibling directories named
`ink-local-<sender identity>`. Keep everything in place during use.
Copying a room also copies its identities. Never run a duplicate room
beside the original or share this parent as a network directory.

[The host](live_native.mojo) serializes each artist with a process lock.
[The editor](live.mojo) writes a local snapshot before a changed drawing
is published. A receive does not cause automatic republication. The
numbers in the header are publication sequences. They can advance even
when no pixel changes. The host checks for new publications about every
150 ms while sharing and sleeps until input while paused.

The two journals commit separately. After a failure, an edit may have
been saved locally, published or both. Reopen the affected artist first
to allow SQLite rollback, inspect the result and decide whether to resume.
[The crash trial](live-crash.md) shows what each artist can see after
a process exits on either side of the publication commit.
A read-only export cannot perform recovery. Each full publication must
fit the [64 KiB frame limit](room-limit.md). An oversized publication
pauses sharing. Keep editing locally or start a new edition when ready.
The [journals grow](mailbox-cost.md), and saves run on the UI
thread. Use small experiments. There is no network service, device
enrollment, file access control or automated history cleanup.

## Replay and inspect

Run these from the same activated environment. Replay requires Python 3,
an interactive desktop and a new capture directory. It briefly opens and
closes two AppKit windows. The room and both local logs are disposable.

```sh
bash experiments/ink_collab/mailbox.sh
bash experiments/ink_collab/live_test.sh
bash experiments/ink_collab/live_crash.sh
bash experiments/ink_collab/edition.sh
bash experiments/ink_collab/picking.sh
bash experiments/ink_collab/room_limit.sh
bash experiments/ink_collab/live.sh replay "$trial/frames"
```

Compare `one/step-6.png` with `two/before-7.png` for a private preview,
`one/before-8.png` for the stale review, `one/before-11.png` for the
repaint offer and `two/step-17.png` for receiving while paused. The
[probe](live_probe.py) checks slot exclusion, matching reopened SVGs and
creation of a separate edition without changing either source log.
At steps 14 and 15 artist 2 clicks **Pause** twice across a redraw, sends
the **U** shortcut and repaints. Sent stays at 3 through Receive. Only
**Share** at step 18 moves it to 4. With the previous toggle, a second
click at the same location could restart publication.
The last paired frame shows an unaccepted coral preview. Neither export
should contain that preview on the left wing. A separate five-step replay
checks the full-room warning in `full/step-1.png` and `full/step-4.png`.
