# Drawing together in Moxi Ink

**[Draw together in Duet](duet.md)** to try freehand collaboration.
Draw on either page, combine the strokes and ask a script to mirror
one of them. A preview stays private until you accept it. **Save SVG**
makes an [editable copy](duet_export.md) of either page without the
preview or Undo history. **Link pages** [checks outgoing updates](duet_wire.md)
to keep deleted stroke geometry off the link. Undo cannot recall a stroke
the other artist already received.

To check **recovery across five process launches**, run the
[headless relay](relay.md). It follows the butterfly through a private
review, interrupted delivery, Undo and Redo. Its crash tests explain
when another artist can safely stop retrying.

For the **paired color demo**, paint one moth in two offline copies. Connect them, inspect a scripted color
suggestion, and recover a color after simultaneous edits. The paired demo runs both artists
inside one macOS window. Each has a separate ymo document and undo history.
By default the window starts fresh. You can also keep a local session.
The color assistant is a script and needs no account or model.

For **two independent windows**, follow [the local room guide](live.md).
Each artist can receive edits while paused or turn on two-way sharing.
[Sharing may include colors the artist undid](disclosure.md).

## Run

Use Moxi's locked Mojo environment and a sibling checkout of
[ymo](https://github.com/davidmashburn/ymo/tree/6e3be01283dd2d08feaf45534a527adaaab72935)
or set `YMO_ROOT` to that checkout's absolute path. See the
[scratchpad installation notes](../scratchpad/README.md#installing-from-a-clean-cache)
for the Canvas build backend override. Run from the Moxi repository root.

```sh
pixi run --locked bash experiments/ink_collab/run.sh native
```

The window needs macOS, SQLite and the command line developer tools. The experiment
uses the checked-in [moth](../../examples/vector_editor/fixtures/moth.svg).
It leaves the fixture and the regular Ink application untouched.

To avoid recompiling on each launch, pass a new directory to `build`.
Run the resulting executable from this repository root with the same
Mojo environment active. The window takes an empty path for in-memory use.

```sh
pixi run --locked bash experiments/ink_collab/run.sh build "$HOME/Ink-preview"
pixi run --locked "$HOME/Ink-preview/ink" window ""
```

### Save and reopen

Pass a new directory under a trusted local parent. Close the window and
run the same command to resume both copies. Each durable change saves
synchronously. Keep the base SVG, marker and database together. The host
refuses to open a session against a changed source drawing.

```sh
pixi run --locked bash experiments/ink_collab/run.sh native "$HOME/Ink-moth"
pixi run --locked bash experiments/ink_collab/run.sh export "$HOME/Ink-moth" "$HOME/Ink-drawings"
```

The first command opens or resumes the [session](persistence.md). Undo
history starts fresh and any pending review expires. The second command
[exports](export.md) each committed drawing to a new directory as editable
`a.svg` and `b.svg`. Offline copies can differ. Exports omit history and
private suggestions. Use one writer per session. The experimental journal
keeps full snapshots, including old colors, with no automatic cleanup.

## Try it

1. Press **Q** to paint A's left wing teal. Press **K** to paint B's right
   wing violet. **C** connects them. Each sees the other's color.
2. Press **P** to ask for a color on A's left wing. Paint B's right wing
   again. The suggestion still applies. Paint B's left wing instead and
   the suggestion expires. **R** requests a fresh one. **X** dismisses it.
3. Press **P**, then **A**. The confirmed fill reaches B. **Z** undoes A's
   edit. **U** undoes B's last available local edit.
4. Disconnect with **C**. Paint the same wing differently in each copy.
   Reconnect with **C**. The footer offers the other color for each disputed
   wing. **L** restores the left one, **H** the right one, and **M** keeps
   the remaining merged colors. Restoring makes a new paint by the artist
   who lost that choice. Editing that wing again retires the offer.
5. With no suggestion pending and both artists connected, press **D**.
   The assistant chooses a left color based on both wings. Press **V** to
   preview it in A. B still sees the committed drawing. Paint B's right
   wing with **K**. A's preview closes and Accept is disabled. Press **R**
   to refresh, **V** to compare and **A** to accept or **X** to reject.

6. Compare two ideas without sharing either. With a fresh pair, press
   **C**, **D**, **S** to pin violet. Press **X**, **P**, **S** to pin
   coral. Use **1** and **2** to try each on A. Press **K** in B.
   The first pin now says **Retry** because it depended on both wings.
   **1** requests a fresh review of that exact color. **R** on an
   outdated suggestion asks the script to choose again. Accept with **A**
   or dismiss with **X**.

The two [pins](pins.mojo) last only until the window closes. **S** fills
the first empty slot, then replaces the older pin as indicated on the
button. Recalling a pin replaces the pending review, including any unpinned
idea. Neither storing nor trying a color changes an artist's drawing.

The buttons also support Tab and Return. A uses **Q** and **W**, B uses
**J** and **K**. Pressing the same color again returns the wing to gold.

## How it works

- [Editor](session.mojo) checks human paint, undo, scripted proposals and
  approvals through the [capability bus adapter](policy.mojo). The host
  supplies caller identity, constructs arguments and binds each review to
  a wing, RGB value and the versions of all wings read by the script.
  A script has no replication API.
  A local approval covers only changes already observed.
- [Replica](replica.mojo) stores opaque RGB values in two map keys.
  [Incremental exchange](sync-trial.md) sends both diffs even when vectors
  match. A private ymo map lookup distinguishes equal-color replacements
  and deletion. The experiment needs a supported version API before reuse.
- [Workspace](workspace.mojo) remembers the common version at disconnect.
  If both sides change a wing to different colors, it retains the losing
  choice until dismissed or superseded. This only works because the host
  can inspect both offline copies before merging. It cannot reconstruct
  arbitrary lost edits from a merged document.
- [Projection](moth.mojo) checks the two upper contours, applies the fills
  in Ink, then exports plain SVG. The [preview](moth_scene.mojo) reopens
  that SVG and draws all 19 paths through Canvas for the bitmap surface.
  Both panes [reuse up to four bitmaps](projection-perf.md) keyed by the
  two colors currently on display, including any private preview.
  The separate [path identity trial](binding.md) tests explicit IDs on
  other drawings. The moth still uses its original unnamed contours.

## Checks

Run these commands from a shell with the locked Mojo environment active.

```sh
bash experiments/ink_collab/run.sh test
bash experiments/ink_collab/run.sh build
bash experiments/ink_collab/run.sh replay /tmp/ink-frames-new
bash experiments/ink_collab/oracle.sh
bash experiments/ink_collab/recovery.sh
bash experiments/ink_collab/persistence.sh
bash experiments/ink_collab/peers.sh
```

The replay needs a fresh directory and an interactive macOS desktop. It
drives the real AppKit host through the keyboard and accessibility actions,
checks both displayed palettes and captures all 45 steps. A second process
reopens the session, exports both drawings and verifies that they match.
Both color replays retain the native Accept button across a replacement
suggestion. Pressing the old button must return false and queue no event
while the new button is enabled. This checks AppKit accessibility objects
directly. It does not exercise VoiceOver. Inspect the PNGs for layout.

The log measures dispatch through frame submission, including the nested
exchange interval. This excludes queueing and physical screen refresh. In
one macOS arm64 run with persistence enabled, submission took 4.0–33.8 ms
over 45 actions. The 26 exchanges took 31–97 µs each. The cache served
28 requests and rendered 19 images. In an earlier 28-step replay, every
PNG matched the uncached run. These samples cannot predict latency on another machine.
Without a destination, the build command checks the uninstrumented window
and discards the binary.

The optional oracle requires Node and a cached Yjs 13.6.33 package or a
`NODE_PATH` containing Yjs. It exchanges actual v1 updates in both directions.
The recovery trial needs a C compiler and SQLite. It exits deliberately on
either side of COMMIT and retries the same approval after reopening. It
uses private journal methods for one stream of trusted full snapshots.
The separate persistence trial exercises the window’s two-copy journal,
including stale writers and both sides of a simulated crash during sync.

The [separate-process trial](peers.md) restarts two local writers and
exchanges framed snapshots. Other standalone trials cover [reshaping a
wing](reshape.md), [concurrent layer moves](layers.md), [raster
compositing](raster.md), [pixel differences](coverage.md) and [expiring cursor previews](presence.md).
Each note includes reproduction instructions.

## Research notes

- [Applying a review in Studio](studio.md) follows a path through a
  restack and an editable save. [Journal completion](save_gate.md)
  checks which edits are safe to release. [Local Undo order](chronology.md)
  compares three ways to keep a peer’s paint through a geometry change.
  [Grouping paints between moves](chronology_cost.md) measures how many
  Undo managers each approach needs.
- [One entry per stroke](marks.md) compares sharing editable marks with
  replacing the whole freehand layer. Only the first kept both drawings.
  [A Yjs round trip](marks_oracle.md) verifies that both readers can add
  editable strokes. [An independent check of the outgoing bytes](stroke_privacy.md)
  found an undone stroke in an unfiltered update and an old position
  that moved after Redo. [Duet’s outgoing copies](duet_wire.md) keep
  deleted stroke data out of the exchange without losing local Redo.
  [Catching up](catchup.md) tests three long strokes against the local
  room’s frame limit and a recipient that forgot its drawing.
  [Reopening a drawing](writer_fork.md) needs a fresh writer identity.
  [Delayed approval](duet_scope.md) also needs an opening identity.
  [The page cache comparison](duet_latency.md) measures dense drag frames
  and verifies the bitmap after a same-count replacement.
- [Filtering outgoing history](filtered.md) checks whether an independent
  Yjs reader can recover colors an artist undid before sharing.
  [Checking the outgoing bytes](visible_update.md) reports the cost of
  verifying a full room and the cases that must stop publication.
  [Reading the SQLite rows](publish_clean.md) shows what happens
  when one artist starts filtering in an existing room.
- [Revoking permission](sharing.md) compares checking once on Share
  with checking the grant before every publication. [Undo while a send
  waits](late_publish.md) shows why the private revision matters too.
- [An interrupted Share](live-crash.md) tests both sides of a local
  outbox commit while the other artist stays open.
- [Palette permissions](worker.md) separate a local read, a suggestion and
  consent to apply it. [Paired edits](palette-transactions.md) show why one
  local Undo can restore only part of a palette.
- [Clicking a wing](picking.md) compares the hit target with the rendered
  picture. The [two-window replay](live.md#replay-and-inspect) exercises
  the mouse, keyboard and accessibility actions.
- [Polling and publication costs](mailbox-cost.md) measure 512 successive
  sends. A [full room](room-limit.md) pauses sharing. A [fresh edition](edition.md)
  starts a separate history with the saved colors.
- [Delayed script replies](delayed.md) need a version check from the moment
  the script reads the drawing. [Identity and erasure](identity.md) explains
  why a visually identical replacement still requires a new review.
- Compare [preserving concurrent colors](alternatives.md), [withdrawing
  a paint](withdrawal.md) and [repeated paints by many writers](register.md).
  These explore what a third artist could recover after the merge.
- [Session growth](journal-growth.md) measures the cost of long sessions.
  [Copy a verified revision](checkpoint-session.md) to start a fresh log
  under a new identity. The old one remains writable.
- [Raster checkpoints](checkpoints.md) show when late operations require
  a tile to be repainted.

These demos assume trusted peers. Never feed them arbitrary
updates. The bus authorizes local commands and cannot authorize the contents
of a raw document update. The trial has no peer authentication, remote
revocation, general shared layer tree, or production file format.
