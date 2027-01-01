# Drawing together in Moxi Ink

**Two artists can keep drawing while one privately tries a suggestion.**
One draws a wing and the other draws the body. A asks a script to reflect
the wing. B adds a dot during the review. A accepts the reflection, then
presses Undo. Both pages lose the reflected wing. Both keep the dot.

The [experiments](ink-collaboration-notes.md) demonstrate this interaction
on one Mac. **The next milestone is two independent freehand windows that
can close, reopen and exchange work safely.** Keep the prototype separate
from the shipping editor. Defer networking, arbitrary peers and live models.

## Try it

Check out `feat/ink-collaboration` and start in `experiments/ink_collab`.
The guides below are in that directory. Use the [locked setup and revisions](ink-collaboration-notes.md#reproducing-the-work).

| Guide | What runs today | What to watch for |
| --- | --- | --- |
| `duet.md` | Two pages in one native window | Link, Reflect, add B’s dot, Accept, Undo. Save editable SVG before closing. Unsaved drawings disappear. |
| `relay.md` | Five successive processes, four SQLite deliveries and an independent Yjs reader | Preview, interrupted delivery and restart. Both final SVGs match. This is a scripted test. |
| `live.md` | Separate native windows with persistent local colors | Receive once while paused. Share can expose undone and replaced colors. |
| `README.md` | A paired color trial and the experiment index | Compare private alternatives and recover a replaced paint. |

## What each part owns

- **Ink** handles input, projects committed strokes into Studio and saves
  editable SVG. Replicate [one immutable mark per completed stroke](ink-collaboration-notes.md#a-shared-freehand-layer)
  in a ymo array. A single shared layer value lost one artist’s work.
  Keep pointer motion, selection, private alternatives and previews local.
- **The host and capability bus** decide what a helper may read, propose
  and apply. The host passes only the source stroke, holds the proposed
  mark outside the document and binds the approval to that review.
  The bus checks the requested capability. It cannot validate arbitrary
  document updates. A helper receives no replication handle.
- **The CRDT** merges authorized edits from trusted copies. It preserves
  the identities of concurrent strokes. It cannot infer which of two
  replacement colors the artists prefer. Live offers one previous local
  paint per wing for this opening. Reapply creates a new edit. Closing
  or another replacement can end the offer.

## Build the two-window trial

### 1. Reopen safely

Keep a stable room and artist identity. Allocate a [fresh writer](ink-collaboration-notes.md#one-artist-can-have-several-writers)
for each writable opening, including a copy of a file. Restore the
private journal before enabling input. Start paused. Drop the old review,
sharing grant and Undo stack. Show older work but enable Reflect only
when the current writer has a suitable visible stroke. Use that same
test in the button, shortcut and handler.

Bind each review to the opening, artist, source writer and clock, request,
exact proposed edit and relevant permission revision. Check these when
showing a result and on Accept. Reject stale or repeated gestures before
issuing approval. An unrelated dot leaves the wing review valid.
[Acceptance](ink-collaboration-notes.md#what-a-click-authorizes) changes
the local drawing once. It grants no permission to publish.

### 2. Give each artist control over sharing

Use three explicit actions in the new windows.

| Action | Effect |
| --- | --- |
| Pause | Stop admitting sends immediately. Show “Pausing” while an in-flight send finishes. Keep local edits and saves available. |
| Receive once | While paused, merge published work locally without sending or resuming. |
| Share | Publish the current checked drawing and its deletion records, then exchange subsequent commits until paused. |

Share covers the drawing as a whole. Explain that an artist who received
an earlier stroke can retain it. Strip [deleted geometry](ink-collaboration-notes.md#what-link-reveals)
before a send. Refuse a failed check and keep the private drawing intact.
The existing color rooms still send history. A fresh edition copies the
saved colors into a new room and leaves the previous room intact.

Keep the [grant check](ink-collaboration-notes.md#how-long-does-share-last)
separate from review approval. Give one owner authority to send for an
opening. Route permission changes through that owner. Reserve the private
journal before checking the room, opening, grant and saved revision.
Require the expected public head at append. Hold the reservation through
public readback. Keep expensive encoding outside this interval.

[Confirm Pause](ink-collaboration-notes.md#when-pause-takes-effect) only
after revoking queued work and successfully recording the change. Retry
a busy Pause before admitting any more sends. If readback fails, stop
sending and tell the artist the frame may already be visible. Reconcile
its exact public entry and bytes before retrying. The files can commit
independently.

### 3. Recover without losing or publishing work

Use a separate room for strokes. [Three long strokes](ink-collaboration-notes.md#when-a-peer-has-lost-the-drawing)
already exceed the color demo’s 64 KiB frame. Stage bounded chunks and
publish one complete generation per transaction. Keep the previous
drawing visible until the next one is ready.

- **Receive.** Merge into a scratch copy and check the sender’s target
  clocks and deletion ranges. Allow additional private work. Retry a full
  update if the base is missing. A clean decode and an empty pending queue
  can still hide an omitted writer.
- **Acknowledge.** Recheck the private revision and save the merged
  drawing and receipt atomically. Only then acknowledge. Bind receipts to
  the room, receiver, publication and target state. Verify that state still
  exists after restore before skipping a retry.
- **Compact.** Rebuild from the approved public updates alone. A private
  copy that covers the room can include an unsent stroke or Undo. Replace
  only the exact predecessors used to build the checkpoint. Keep any
  independent publication that arrived in the meantime.

## Acceptance test

1. A draws three long strokes and undoes a fourth. B independently draws
   the body. Both close and reopen. Both start paused. A can see the old
   strokes and cannot reflect them.
2. A receives the body, draws a new wing and previews a reflection. B adds
   a dot and shares. A receives the dot. Require identical proposed
   geometry and no preview in the document, outgoing update or SVG.
3. A accepts twice, undoes and redoes. Check for one authorization, one
   added wing and an Undo that leaves B’s dot. Test an old gesture from
   the previous opening and a revoked send. Try a new send while Pause
   is pending and a competing private save after the final check.
4. Interrupt publication and receipt on either side of commit. Restore a
   stale baseline. Lose a readback after commit. Deliver duplicates.
   Compact while a third publication arrives. Verify surviving marks,
   deletion ranges, exact editable geometry and outgoing bytes in a fresh
   reader. Reopen both SVGs in Ink.
5. Measure initial link, drag, save and recovery on dense drawings in the
   actual windows. Report input-to-frame latency separately from encoding.
   [Earlier measurements](ink-collaboration-notes.md#drawing-latency)
   excluded native presentation.

The [research notes](ink-collaboration-notes.md) distinguish completed
controls from untested integration. Shared reshaping, layer moves, raster
editing and mobile recovery remain separate decisions.
