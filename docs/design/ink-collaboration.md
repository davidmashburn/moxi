# Two artists and a suggested palette in Moxi Ink

Proposed December 31, 2026. Start with the [Ink drawing workspace](ink-drawing-parity.md), the [shared input model](multi-input-and-collaboration.md) and the [scratchpad trial](collaborative-scratchpad.md). The experiment starts from [Moxi main at e1421f73](https://github.com/davidmashburn/moxi/tree/e1421f73) and [ymo at 6e3be012](https://github.com/davidmashburn/ymo/tree/6e3be012). It needs no uncommitted editor work.

## The drawing session

Open the same moth on two devices. While offline, one artist paints the upper left wing teal and the other paints the upper right wing violet. Each sees their own change immediately. After reconnecting, both see both edits. A scripted assistant can offer coral for one wing. Show the artist what the assistant saw and which fill would change. An edit to the other wing should leave this offer usable. A change to the proposed wing should require a fresh look, even if the color has returned to its original value.

The longer-term goal is to let an artist try alternatives while the rest of the drawing keeps changing. Give each alternative a base observation and a small set of edits. Preview on a private projection. Accepting a subset rechecks its dependencies. Discarding a suggestion must never undo work on the shared drawing. A palette inferred from both wings depends on both, unlike a fixed swatch offered for one.

## What the research changes

- [Ink & Switch on local-first software](https://www.inkandswitch.com/essay/local-first/) motivates an offline edit and an independently readable local file as separate tests. A converged session in memory proves neither recovery nor long-term ownership.
- [Figma's account of multiplayer reliability](https://www.figma.com/blog/making-multiplayer-more-reliable/) describes a server that orders and validates changes. Ink can defer connectivity for trusted editors. An untrusted agent gets a narrower command interface. Accepting arbitrary replication packets from it would bypass the bus. Decide how to admit and revoke peers before connecting devices.
- [Yjs updates](https://docs.yjs.dev/api/document-updates) tolerate reordering and redelivery. Test the actual ymo encoding against an independent reader. A state vector describes missing structs. A deletion can change visible artwork without advancing that vector. Compare the target's identity and observed history when approving an edit.
- [Yjs undo](https://docs.yjs.dev/api/undo-manager) supports scoped history and origins. Separate gestures explicitly. A local undo should preserve a peer's later work. Concurrent writes to the same field require an explicit product decision about which alternatives remain recoverable. Never promise that deterministic selection recovers a losing design.
- Keep [awareness](https://docs.yjs.dev/api/about-awareness) ephemeral. Publish expiring pointers, tentative strokes and selections independently of committed art. Zoom, active tool and keyboard focus belong to the local view.
- [Kleppmann and colleagues on concurrent tree moves](https://martin.kleppmann.com/2021/10/07/crdt-tree-move-operation.html) show why moving layers needs a separate trial. Two valid moves can together put each group inside the other. Require an acyclic projection with each child visible at most once before offering shared reparenting.

## Delivery order and evidence

1. **One moth, two fills.** Use the checked-in 19-path Plain SVG as immutable base geometry. Bind two named fields to verified upper wings. A human paint, a scripted proposal, an approval and an undo pass through the in-process bus. Exchange ymo updates between two independent documents. Reopen the exported SVG in Ink and compare geometry, paint and unaffected paths. Fail on unknown targets. Keep existing file formats and the shipping app untouched.
2. **Conflicts and retries.** Disconnect, paint independently, deliver in both orders and replay old packets. Undo one author's change. Race two writes to one wing, then try undo on both sides. Test denial, rejection, stale acceptance, wrong request, duplicate approval and an unrelated edit. Check both visible output and document history. Treat local approval as a decision against known changes only. A disconnected peer may still have a concurrent write.
3. **Visible trial.** Put both views side by side with explicit connection state, local undo and a pending swatch. Rehearse the same actions using the working interface. Check that a preview changes no shared state, a rejected proposal disappears, and the refusal is legible. Capture a before and after. Measure edit-to-frame delay separately from exchange time.
4. **Recovery and transport.** Persist accepted command identity and update together per document. Kill between commit and reply, reopen with a fresh replica ID and retry. Compare against the uninterrupted result. Admit trusted peers independently of UI approval. Test wrong documents, truncated inputs, stale membership and recovery after long offline work before networking. Use the scratchpad journal as a control.
5. **Arbitrary drawings.** Allocate durable IDs at import and preserve them through save and reopen. Verify duplicate, reorder, erase, restore and delete-versus-edit. Group geometry with its topology first. Measure whole-path replacement against stable node edits on simultaneous reshapes. Keep finalized strokes immutable until an explicit reshape. Compare alternatives with the same retained geometry and track bytes per edit, peak memory and merge latency.
6. **Raster and extensions.** Try overlapping translucent strokes in opposite orders. A tile winner can erase unrelated pixels, and brush order affects color. Compare deterministic replay with bounded tile checkpoints against separate layers and manual resolution. Require pixel comparisons across backends. Only then consider reusable collaboration APIs for other Moxi applications.

The first decision is whether the two-wing trial preserves artistic intent under concurrent editing. If it cannot explain a lost fill or a surprising undo, keep alternatives visible and resolve that behavior before expanding the document schema. No live model, shared service, mobile integration or change to existing undo semantics is required for this first trial.

## First results · December 31

The prototype is on `feat/ink-collaboration` under `experiments/ink_collab`.
The interactive trial through `a91bc142` uses two real ymo documents, one
trusted macOS process and a script that can offer a swatch. It has no live
model, remote service or dependency on an in-progress Ink editor change.
The command to open it from that worktree is
`pixi run --locked bash experiments/ink_collab/run.sh native`.

### What to keep

- **Treat a preview as a private view.** [Patchwork](https://www.inkandswitch.com/project/patchwork/)
  explores how creative people compare versions. For two fills, retain
  just the proposed edit and what it read. A fixed left swatch remained
  valid after a right edit. A left edit followed by a return to the same
  RGB required a new review. The host checks the published request ID,
  current winning item and approval before painting. A discarded suggestion
  creates no shared undo entry.
- **Exchange deletions even when clocks agree.** A real undo changed the
  visible fill without changing either insertion clock. The differential
  exchange in `0eeef7be` still delivered it. One paint behind after 500,
  the vector and reply were 28 bytes against 3,755 for a complete update.
  With the first paint, a full update was one byte smaller. This excludes
  transport overhead and extra round trips.
- **Keep disputed colors visible.** Both copies picked the same winner,
  but reversing writer IDs could change that answer. The window retains
  the other color and lets the original artist reapply it as a new paint.
  Restoring one wing preserves the other choice. This depends on seeing
  both heads before exchange. A third device joining after the merge
  cannot recover that alternative from the winning map value alone.

### What still fails outside the fixture

| Question | Evidence | Decision |
| --- | --- | --- |
| Which path is the same after import? | Identical paths traded places and produced identical bare SVG. Explicit IDs survived a layer move and reopen in `ef3d4c45`. | Carry stable IDs with marks. Reject missing and duplicate IDs. Define copy and restore semantics before allowing ID reuse. |
| Can two people bend one curve? | Whole-path writes lost one edit on different knots. Named knots kept both in `cb28f2e7`. Changing the same knot still lost one gesture. | Keep an anchor and both handles together. Recheck topology before replaying a reshape. |
| Can the merged layer map drive rendering? | Two legal moves formed a cycle. The four-group projection in `8e9659f3` reached each live group once for all 1,296 parent assignments. Releasing one edge revived an earlier request. | Explain and allow cancellation of a suppressed move before exposing it in the editor. |
| Does convergence imply pixel equality? | A tile winner lost 48 exclusive pixels and changed the crossing. Ordered replay kept both strokes in `5c114fda`, but Canvas and RasterImage disagreed on five pixels. | Specify brush coverage, compositing order and rounding before sharing checkpoints across renderers. |
| Can a late preview come back? | In `d062af74`, even an unseen higher sequence failed after its receiver-granted window expired. The late committed fill still applied. | Keep the preview out of the document. Require a fresh grant after expiry and schedule a redraw when idle. |
| Can an update cross a process boundary? | Two restarted local writers in `57a3b34f` converged and rejected stale routes and incomplete frames. The sender identity came from the harness. | Keep arbitrary updates out of the agent API. Establish trusted transport and membership separately before connecting devices. |

### Verification boundary

The macOS host replay exercised offline editing, reconnect, stale refresh,
rejection, approval, local undo and independent recovery of lost fills.
A separate pointer replay checked a double-click on Refresh and a press
held across disconnect. In one 21-action in-memory run, dispatch through
frame submission took 5–89 ms. The 12 connected exchanges took 32–167 µs.
This excludes physical display refresh. Profile projection and raster work
before optimizing replication further.

The [Yjs update API](https://docs.yjs.dev/api/document-updates) provided an
independent interoperability check via Yjs 13.6.33. The atomic receipt
trial in `fedfb177` reopened both sides of an injected SQLite commit fault.
It uses private ymo journal methods. Neither this nor a passing in-memory
merge certifies a general recovery format. A supported map version accessor
and durable map journal remain upstream requirements for a shared library.
