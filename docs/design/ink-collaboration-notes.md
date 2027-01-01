# Collaborative Ink research notes

[Read the current plan](ink-collaboration.md) for the two-window trial.
These notes follow the work from two color fields to freehand strokes.
Earlier proposals and timings describe the revision named in each trial.
The native windows, headless tests and suggested next steps have different
guarantees.

## Reproducing the work

The experimental branch is `feat/ink-collaboration`. Read
`experiments/ink_collab/README.md` there. Use Moxi’s locked Mojo
environment and the pinned ymo checkout. Start with `duet.md` for
drawing, `relay.md` for the crash and restart checks, and `live.md`
for independent color windows. The experiment commits below are local
to that branch. They do not belong to the planning branch. The native
trials used macOS 27.3 on Apple silicon and Mojo 1.1.0. Independent
update checks used Yjs 13.6.33. The relay also needs Python 3.11 or later.

- [Private previews, alternatives and object identity](#private-choices-and-durable-edits)
- [Independent windows and local recovery](#when-does-another-artist-see-my-work)
- [Approving exactly what the helper saw](#what-a-click-authorizes)
- [What survived a save](#who-can-publish-an-approved-edit)
- [Editable objects and Undo order](#the-first-editable-drawing)
- [Historical disclosure and delayed sends](#what-a-room-can-leave-out)
- [Freehand drawing, SVG and the wire format](#a-shared-freehand-layer)
- [Restarts, checkpoints and receipts](#which-drawing-survives-a-crash)
- [Native replays](#what-the-window-guarantees) and [performance](#drawing-latency)

Proposed December 31, 2026. Start with the [Ink drawing workspace](ink-drawing-parity.md), the [shared input model](multi-input-and-collaboration.md) and the [scratchpad trial](collaborative-scratchpad.md). The experiment starts from [Moxi main at e1421f73](https://github.com/davidmashburn/moxi/tree/e1421f73) and [ymo at 6e3be012](https://github.com/davidmashburn/ymo/tree/6e3be012). It needs no uncommitted editor work.

## Original drawing scenario

Open the same moth on two devices. While offline, one artist paints the upper left wing teal and the other paints the upper right wing violet. Each sees their own change immediately. After reconnecting, both see both edits. A scripted assistant can offer coral for one wing. Show the artist what the assistant saw and which fill would change. An edit to the other wing should leave this offer usable. A change to the proposed wing should require a fresh look, even if the color has returned to its original value.

The longer-term goal is to let an artist try alternatives while the rest of the drawing keeps changing. Give each alternative a base observation and a small set of edits. Preview on a private projection. Accepting a subset rechecks its dependencies. Discarding a suggestion must never undo work on the shared drawing. A palette inferred from both wings depends on both, unlike a fixed swatch offered for one.

## What the research changes

- [Ink & Switch on local-first software](https://www.inkandswitch.com/essay/local-first/) motivates an offline edit and an independently readable local file as separate tests. A converged session in memory proves neither recovery nor long-term ownership.
- [Figma's account of multiplayer reliability](https://www.figma.com/blog/making-multiplayer-more-reliable/) describes a server that orders and validates changes. Ink can defer connectivity for trusted editors. An untrusted agent gets a narrower command interface. Accepting arbitrary replication packets from it would bypass the bus. Decide how to admit and revoke peers before connecting devices.
- [Yjs updates](https://docs.yjs.dev/api/document-updates) tolerate reordering and redelivery. Test the actual ymo encoding against an independent reader. A state vector describes missing structs. A deletion can change visible artwork without advancing that vector. Compare the target's identity and observed history when approving an edit.
- [Yjs undo](https://docs.yjs.dev/api/undo-manager) supports scoped history and origins. Separate gestures explicitly. A local undo should preserve a peer's later work. Concurrent writes to the same field require an explicit product decision about which alternatives remain recoverable. Never promise that deterministic selection recovers a losing design.
- Keep [awareness](https://docs.yjs.dev/api/about-awareness) ephemeral. Publish expiring pointers, tentative strokes and selections independently of committed art. Zoom, active tool and keyboard focus belong to the local view.
- [Kleppmann and colleagues on concurrent tree moves](https://martin.kleppmann.com/2021/10/07/crdt-tree-move-operation.html) show why moving layers needs a separate trial. Two valid moves can together put each group inside the other. Require an acyclic projection with each child visible at most once before offering shared reparenting.

## Original trial order and evidence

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

## Second pass · what to ship in a trial

Use the window in `201e790d` to try the interaction. The smallest useful
feature is a **private palette review**. The artist can keep working, see
a possible change on their own copy, and decide whether to share it. Keep
authorship, review and replication separate.

1. Start `bash experiments/ink_collab/run.sh native` in the Mojo environment.
   Give it a new local directory to keep a session. Connect with **C**.
2. Press **D** for a color chosen from both wings. Press **V** to preview
   it on A. B still sees the original. Paint B's right wing with **K**.
   The preview closes, the review reports an outdated color and Accept
   becomes unavailable. **R** refreshes the suggestion. Press **V** to
   inspect the new result, then **A** to apply it or **X** to dismiss.
3. Close the window. Use `run.sh native SESSION` to resume both drawings or
   `run.sh export SESSION NEW_DIRECTORY` to save both as editable SVG.
   The session retains disconnected edits and unresolved swatches. A new
   opening has fresh undo stacks and no pending approval. The exports
   contain only committed drawing data.

The native replay exercised 28 actions with saves enabled. A second
process reopened the session and exported matching drawings. At every
step the cached and uncached PNGs were byte-identical. The four-image
cache used about 4.79 MiB beyond the panes. In the original 21-action
benchmark (`a1cc727d`), median paired projection time fell 53% over 35
runs. On the longer native replay 13 images needed rendering and 17 were
reused. Dispatch through submission took 4.9–30.2 ms on one busy M4.
These samples exclude physical display time and do not establish an
end-to-end speedup.

### Three design decisions before adding another device

**1. Capture observations before calling a worker.** In `0e5b984d`, the
script read two gold wings. While it worked, the right wing changed. An
adapter that first captured versions on reply made the old answer look
current. The delayed host retained its own original versions and sent the
script only the requested colors and a correlation handle. It checked
those versions before publishing and again before approval. This closed
the gap across eight combinations of dependency, timing and a return to
the same color. Keep the current synchronous script until the host owns
request cancellation, expiration and the identity of each opening.

**2. Represent choices explicitly.** [Automerge's conflict model](https://automerge.org/docs/reference/documents/conflicts/)
offers a useful comparison. Reading one display value and inspecting all
concurrent assignments serve different purposes. In `f4c1cc0e` a third
artist could recover both colors from 74 bytes, versus one visible value
from a 65-byte single-key update. After 100 sequential paints the reopened
copies encoded 2,904 versus 42 bytes. More importantly, undo of a
resolution restored both original colors even after a peer saw the
resolution and replaced it with coral.

[Stewen and Kleppmann's work on replicated undo](https://martin.kleppmann.com/2024/04/22/undo-replicated-register.html)
motivates specifying what the artist expects before choosing a data
structure. In `df612999` withdrawing a resolution removed its influence
only. Coral kept earlier colors hidden if its author had seen them or the
resolution. An independent coral paint left the original dispute visible.
All 360 duplicated delivery orders agreed with those outcomes, including
fresh readers. This four-paint experiment deliberately omits redo. With
this rule an undo can be invisible. Test whether artists expect an
explicit **Reapply** action instead.

**3. Bound retained history.** In `584e1f4b` the window's synchronous
journal reached 2,260,992 bytes after 512 connected edits, although the
latest state was only 7,318 bytes. The last 16 saves took a median 17.81
ms each in one run. History checks dominated the measured cost. Test a
verified copy into a new session before considering automatic rotation.
Keep the old revision readable until the new one has been independently
opened, and reject stale writers during any eventual handoff.

### Painting and recovery

In `8dedac2a` four discrepancies were round caps versus major-axis
endpoint sampling. The fifth was integer truncation versus rounding at
the crossing. The reference calculation matched 512 rendered tiles. A
diagonal stroke changed the set of painted pixels. Pick a versioned
reference renderer before exchanging raster checkpoints.

In `4fa52310` a late stroke made a previously valid checkpoint miss 52
pixels. Appending it on top still gave 11 wrong crossings. Invalidate
each affected tile from the earliest changed operation. The previous
strictly earlier checkpoint plus replay matched all 76 deliveries.
One column of padding fixed the seam for the tested axis-aligned strokes.
Reverse delivery required more draw calls than full replay. Keep the
stroke records and measure real workloads before selecting a checkpoint
interval.

## Private choices and durable edits

### What stays on the artist’s screen

In `880cd5f3` each opening has two private swatches. Pinning remembers a
color and its observations. Choosing a pin shows the same RGB on the
current drawing under a new request. **Retry** asks to see that exact
color again. **Refresh** asks the palette rule to recompute from current
inputs. Neither approves anything. A queued acceptance after another
edit leaves the review available and points to the input that changed
(`6514f02b`). Keep approval separate from both actions.

A 45-step AppKit replay covered editing both copies, swapping pins, stale
review, explicit acceptance, undo, reopen and export. All 45 PNG files
matched when the same experiment was built over committed Moxi
`d1b9fbbb`. This checks that revision and fixture. It says nothing about
uncommitted editor changes or an artist’s ability to find the controls.

### What has an identity

In `70376d9d` deleting a path and creating a replacement with the same SVG
ID and geometry yielded **byte-identical SVGs**. The other artist's
concurrent teal edit belonged to the erased object. The new object stayed
gold. Recovering a copy of the erased path gave it a third identity. A
delayed violet edit affected only the hidden original. Keep path lifetimes
in the collaboration document and check them at review time. A matching
SVG or matching paint version alone is insufficient.

In `9c5524ee` the alternative paint register tracked which earlier paints
each writer had observed. Undo withdrew one paint and preserved the
effect of other live paints. It passed 240 orders with duplicates and
agreed with a separate exact-history model in 32 runs of 54 actions
across three writers. An independent Yjs client could author a paint and
read Mojo withdrawals. Fifty paints took 1,582 bytes for
one writer and 7,237 for fifty. Keep this outside the window for now.
Measure long-lived sessions with frequent restarts and ask whether a
visibly unchanged undo is understandable.

### Recovery without changing the source

In `56d173cb` copying a verified 512-edit revision to a new journal
reduced the active database from 2,260,992 to 24,576 bytes. The next 16
saves had median times of 16.06 and 1.34 ms in one run, 18.11 and 2.02
ms in another. The source stays independently writable. Keeping both
uses more total space. A copy is a fork and cannot switch the live
writer safely without a separate handoff.

An interruption with dirty pages on disk also exposed a recovery
requirement. A read-only SQLite connection could not roll back the
unfinished write. In `a783d7b0`, read-only export failed without changing
the files. Reopening the existing identity in the interactive window
allowed SQLite to recover the prior committed revision. Repeat with a
failure between local save and publication in the two-process trial.

## When does another artist see my work?

Use the two-window trial in `experiments/ink_collab/live.md` on
`feat/ink-collaboration`. It runs two macOS processes on one computer.
Each has its own local SQLite log. A separate pair of sender journals
lets either artist leave and return. The artist slot is a local convention.
Anyone with access to the files can inspect both drawings.

| Artist action | What leaves the local drawing |
| --- | --- |
| Preview, pin, reject | Nothing from the review |
| Paint or accept while paused | Nothing yet |
| Receive | Nothing. Merge the other artist’s last publication once. |
| Share history | A full update, including previous edits. Keep exchanging changes. |
| Export SVG | The saved picture and editable paths in a new file |
| Start an edition | The base SVG and two saved fills in a new room with fresh history |

**Keep Receive separate from Share.** An artist can see what changed
before deciding whether to publish. In `d5cfc331` an offline paint and
undo left a gold wing on screen. The peer could still read the exact
undone RGB in a 38-byte update inside a 49-byte frame. An unaccepted
preview left the frame byte-identical. A paused editor needs a visible
warning about history before the first share and every resumption.

A fresh edition (`7ff73146`, `ab2eda74`) gives the other artist an
editable starting point. A decoded 68-byte seed contained two RGB
assignments by one new writer, no predecessors and no deletions. The
guest received it and two later changes while keeping an empty outbox.
Neither artist could undo the seed. Starting the edition left both
source mailboxes and the author’s private database byte-identical.
This copies a trusted fixture verbatim. It cannot sanitize arbitrary
SVG metadata or withdraw information from earlier recipients.

### Failure and replay evidence

- In `8437df20` two senders racing the same journal head produced one
  winner. In `705a68ed` a stale private writer could no longer publish
  an old drawing. A peer log awaiting recovery does not block opening
  the other artist’s own drawing.
- The 23-step AppKit replay in `16c8ff51` covered two isolated previews
  and drawings, a stale paired proposal, reapplying a replaced paint
  (`4a9ae825`), receiving while paused and matching reopened SVGs. A
  replacement may have been deliberate. Describe only the observed
  change. Never call it a concurrent edit on this evidence alone.
- In `fd6e5555` the writer exited just before or just after the sender
  commit. Its private teal paint survived both exits. The open peer saw
  gold in the first case and teal in the second. Reopening paused and
  explicitly sharing again worked in both. A duplicate publication
  advanced the sender sequence without changing the peer’s update bytes
  or private revision. A missing acknowledgement leaves delivery unknown.

### Next decisions

1. Check what a palette helper may read before sending it any colors.
   Bind the returning choice to the exact review the artist saw, even
   when another command replaces the pending suggestion.
2. Compare a two-wing transaction with a single palette value under
   concurrent single-wing edits. Inspect both the merged palette and
   local undo before promising an indivisible change.
3. Let artists paint the visible wing directly. Compare pointer targeting
   against rendered pixels at several sizes and preserve keyboard access.
4. Before a longer trial, measure idle mailbox reads and save latency as
   journals grow. Keep the 64 KiB frame limit explicit and make recovery
   from a full room possible without discarding the artist’s local work.

## What a click authorizes

The four questions above now have local trials on
`feat/ink-collaboration`. The next decision is which operation becomes
the authoritative Ink edit when approval, saving and publication can
succeed independently.

### Palette review

**Separate reading a drawing, proposing a color and painting it.**
In `5146e8a1` the trusted UI authorizes one local palette read before
either helper sees any RGB. Suggest reads the left wing. Pair reads
both. Refresh repeats the prior scope. Trying a pin needs only the saved
color. Each result needs its own approval. A disabled read, proposal or
acceptance can be retried without losing an existing review.

An earlier delayed callback could approve a replacement. The artist
had been looking at a right-wing suggestion, recalled a teal left-wing
pin and then the old Accept painted the left wing. In `4e87f79d` the
host keeps the job handle and the displayed editor request together.
It also notices a review that appeared and was dismissed while a job
was in flight. Tests cover expiry, cancellation, duplicate replies and
equal-color replacements. This is a trusted in-process script. A separate
worker would need its own isolation and a policy for data already released.

**Keep one key per independently editable fill.** In `fa114425` storing
both wings as one value lost a concurrent left paint when the other
artist changed only the right. Independent keys preserved both.
A grouped local action still cannot promise a coordinated palette after
merge. A applied coral and violet. B saw both and painted the right wing
teal. After both undid their own changes the drawing could still be
gold and violet. B's Undo had created a new violet item that A could
not undo. Pair in the current UI reads two colors and changes only one.
See `palette-transactions.md` for the sixteen traces.

### Input and publication

- In `efa15b62` the picker selected the opposite wing zero times in
  392,189 pixel-center checks. All 1,486 differences were between one
  wing and no hit near a boundary. Clicks in `09c8ef90` ignore occluded
  fills and require press and release on the same exposed wing.
- In `912fc1f8` a second click on Pause after a redraw could restart
  sharing. A headless reproduction advanced the outbox from 1 to 2 and
  the peer received the next paint at 3. In `c0f9b0fa` Share (C), Pause
  (U) and Receive (G) each have a stable position and command. In the
  native two-window replay the outbox stayed at 3 through repeated Pause,
  a paint and Receive. Explicit Share advanced it to 4.
- An oversized update now leaves the drawing editable and pauses sharing
  (`912fc1f8`). A 65,527-byte update occupied 65,554 bytes with its
  routing header. The private save survived, the original peer saw the
  previous colors, and a new edition delivered the current colors in a
  93-byte frame. The replay also checked another paint, Undo and retry.
  Offer an edition explicitly because it changes history and membership.

### Longer sessions

The idle poll is a low priority. In `9a22a027`, after 512 publications
the median poll following a 150 ms sleep took 0.64–0.74 ms. Catching up
from 256 took 3.08–3.35 ms in a reader with little private history. The
last twelve paint commands took 39–49 ms at the median before rendering.
The two sender databases held 4.21 MiB together. Each edit saves two
growing snapshots and verifies each journal repeatedly.

A disposable ymo variant compared the expected workspace and prefix
during the existing locked append scan. It saved a redundant history
scan per journal. In two runs at 512, medians were 21–23 ms compared
with 34–35 ms for equivalent optimized C builds. Load fell during the
comparison. Treat the direction as promising and the magnitude as
uncertain. The variant rejected a divergent prior history at the same
head, stale base, wrong workspace and damaged earlier row. It passed
C-level exits around commit. No ymo change was retained or shipped.

Keep the current checks until a supported conditional append can pass
the full two-process crash and racing-writer suites. Preserve private
save before public send, readback and verification after commit. Measure
a receiver that saves every edit and an interrupted restart. A faster
append alone leaves unbounded storage and frame growth unresolved.

## Who can publish an approved edit?

**The artist authorizes three separate actions.** Let a helper read
specific colors, apply one reviewed edit locally, and share work with
a peer. None grants the next. The drawing is the authority on what
survived a save. A helper cannot use a successful proposal as a receipt
for a durable edit.

### What the recovery log tells us

In `68aeb44a`, the iOS recovery log ran under Foundation on macOS.
While the worker had finished and the main thread still owed a completion,
all five cases reported Saving. After completion the same Ready state
covered three quite different histories.

| Event | Live status | Acknowledged / file bytes | Replayed after the base drawing |
| --- | --- | ---: | --- |
| Approved teal | Ready | 218 / 218 | Teal |
| Undo while saving teal | Ready | 243 / 243 | Teal, then Undo |
| Busy queue refused teal | Ready | 184 / 184 | Nothing |
| Disk filled during the record | No space | 184 / 205 | Nothing, read only |
| Final sync failed | Failed | 184 / 218 | Teal, Ready on reopen |

The final case used an injected sync error followed by a normal reopen.
The OS could still read the written bytes. This cannot predict what would
survive power loss. Retrying an ambiguous write blindly risks doing it
twice. Triggering publication from Ready alone can send a refused or
undone edit.

### What to keep private after a crash

For the interactive trial, reopen paused. Show the drawing as recovered
and let the artist make a new sharing decision. Keep the existing room's
history disclosure visible. Recovering an approved color does not restore
the earlier consent to send it.

A durable automatic sender would promise something different. The
[transactional outbox pattern](https://docs.aws.amazon.com/prescriptive-guidance/latest/cloud-design-patterns/transactional-outbox.html)
records the change and its delivery intent together. A retrying relay
needs a stable identifier and a receiver that ignores duplicates.
[SQLite's attached database rules](https://www.sqlite.org/lang_attach.html)
only give cross-file atomicity under specific conditions. Ink's native
drawing log is a separate format. Committing a SQLite outbox alongside it
would leave a crash between the two writes.

If artists need unattended delivery, test one authoritative record
containing the accepted edit and its exact publication intent. Derive
the outbound update from that record, bind it to one room and support
a visible pending state. Decide how Pause affects queued deliveries
before building retries. The current experiments give no such guarantee.

### Which completion can release a paint?

In `51877f42`, checking Ready and the current Share switch produced
**10 publication attempts across 11 cases**. Only two were warranted.
A guarded host made those two attempts, one after a clean save and one
on the first delivery of a duplicated completion. Neither host sent
anything. The log and fault injection were real. The host supplied
identity, revision and consent changes.

Keep the decision only after this edit successfully enters the queue.
Tie it to the open drawing, command, post-edit revision and current
Share generation. Clear it on error, Undo, Pause or reopening. A later
Redo or Share starts a different decision. Consume the decision once
before attempting delivery.

A second test exposed a hole even in that rule. After teal saved, a
new review requested gold. A duplicate Ready for teal released gold
early. The write for gold then failed. A refresh that queried the
current log saw Saving and subsequently the error, so it never released
gold. Serialize this check with the host and verify the source of the
notification. The result covers one outstanding review.

## The first editable drawing

The next integration should keep Ink's own paths, layers and pressure
strokes editable. Two tests on `feat/ink-collaboration` narrow the work.

1. **Bind consent to a path.** In `6e0c92e2`, two outlined paths had
   identical gold fills. The host followed one explicit restack from
   slot 0 to 1. Substituting the other gold path, an obsolete slot, a
   different opening or an altered color failed. The refreshed review
   wrote one teal fill with the original alpha. Undo, Redo, journal
   replay and reopening an editable copy preserved the other marks and
   the hidden locked layer. A second test fed Ink three prefixes from
   the native log above. It restored gold, teal, then gold with Redo
   available. Require a new review after an untracked revision. The test
   gives no stable identity across reopening or general reshape.
2. **Give the artist one local Undo order.** In `7cab0cfd`, importing a
   peer fill as an ordinary Studio command made Undo remove the peer's
   paint and could discard a pending move's Redo. Keeping two independent
   stacks also failed. After a paint, a move and another paint, a peer
   replaced the last paint with the same color. The CRDT skipped the
   replaced paint and undid the first paint, reaching past the move.

The candidate draws shared fills over a disposable copy of the local
geometry. A timeline orders local commands. In the same sequence, Undo
first reversed the move, then the earlier paint. Redo restored both in
order. The peer's exact winning version survived, including across
duplicate delivery. Choose this behavior for the next trial. Measure
the cost of retaining a separate undo manager per paint and of rebuilding
the display copy before choosing the implementation.

These tests exercise different boundaries. The first uses the real
Studio journal operations. The second holds local geometry and shared
fills separately in memory. Neither proves that a failed disk write
can roll back an already accepted change in both models.

### Keep a move between its neighboring paints

Use one manager for consecutive paints until the next local geometry
command. Keep one timeline entry and one Undo step per paint. The
[origin mechanism in Yjs](https://docs.yjs.dev/api/undo-manager)
explains how a manager selects transactions. It cannot order a paint
relative to an independent Studio move.

In `0c2cf0d2`, this grouping passed the ordering, partial Undo, peer
overwrite and branching cases. At 512 paints with a move every 16,
it left 32 named managers after a branch. One per paint left 513.
Median time for 17 Undos fell from 30.4 to 19.1 ms in three runs.
A move after every paint still needed 512 managers. A single run of
512 paints still took 39.7 ms to undo the last 17. Test a bounded
history with overlapping retained items before promising a session
length. These timings exclude display, I/O and compilation.

The Studio host and chronology checks from `7cab0cfd` also passed against
a clean archive of `main` at `825946d4`. This cross-check used committed
files and the same dependency lock as the trial.

## What a room can leave out

[Yjs documents why merging update buffers retains deleted content](https://docs.yjs.dev/api/document-updates).
[Document garbage collection](https://docs.yjs.dev/api/y.doc) trades
the ability to restore past content for less retained data. Keep the
artist's original document with its Undo data. Load a complete update
into a temporary replica with no local edits and publish from there.

In `e3790857`, an independent Yjs 13.6.33 reader decoded all four pairs
of original and filtered frames. A paint followed by Undo sent no RGB.
An approved color followed by Undo sent only the restored base color.
Both kept the original deletion ranges. Two author orders and two Undo
orders gave the same winning versions and later edits as full snapshots.
At 512 alternating paints, frames shrank from 7,102 to 4,552 bytes.
Median preparation time rose from 0.45 to 2.55 ms over nine calls.

Keep the distinction visible. A filtered update can still reveal which
wing changed, the writer ID, edit clocks and deletion ranges.
Earlier frames remain readable. Undo can deliberately restore a previous
color as a new visible edit. A fresh edition starts a different history.

### Check every send

Two separate tests put limits on this approach.

- `384dc822` inspected 45 real SQLite outbox entries from two Live
  editors per room. All 29 filtered entries disclosed only current
  RGBs, including after restart, forwarding and competing edits. Undo
  made a previously hidden teal the current value and sent it again.
  The mixed room still contained its original unfiltered first row.
- `42609c05` independently checked the map, integrated clocks, winners,
  deletion ranges and serialized payload. It refused incomplete, stale,
  unexpected and revealing inputs. For 512 alternating local paints,
  median encoding rose from 0.393 to 2.243 ms. At 7,286 paints on an
  already collected document it rose from 29.888 to 133.947 ms. Both
  encoders produced 65,506 bytes there. The remaining structural data
  still counts toward the transport limit.

Use a worker for a large document. Coalesce unpublished revisions.
Before appending the exact checked bytes, recheck the room, artist,
current revision and permission. On any failure, pause and retain the
private save. Falling back to the original history would disclose
the very information the filter refused. Neither trial changed Live’s
default sender. The next trial stages delayed completion on one thread.

### How long does Share last?

In `b0d124bb` both Live variants checked the first explicit Share.
After revocation, the control sent frame 2 and the peer received teal.
The guarded sender rechecked its grant before appending. Its mailbox
stayed at frame 1. Reopening the private log recovered teal. Receiving
another fill and accepting a private proposal still worked. A fresh
Share sent the result, and the next automatic paint needed no new
gesture. Restoring permission alone never restarted publication.

Bind the grant to this opening of these two mailboxes, the member,
session generation and permission revision. Bind outstanding consent to
the private head as well. Reject a stale confirmation after a local edit,
Pause, a permission change, reopening or changing rooms. This assumes
serialized host callbacks. Revocation during an in-flight write still
needs a defined ordering.

### Undo while a send is waiting

In `63b1d3e2`, the artist painted teal and undid it while a filtered
teal frame waited for publication. The insertion clocks and sharing
grant stayed the same. The private revision advanced from 1 to 2.

Checking only the grant let the peer briefly see teal. Both windows
ended on gold, yet entry 2 of 3 in SQLite still held teal. Checking
the original scope and saved revision rejected that frame. Entry 2
of 2 then held one deletion and no color. A competing local save
also showed why the sender must check the private journal on disk.

A separate retry in `43c4c733` lost the caller’s acknowledgment after
a successful write. The revision check still matched. Retrying added
a duplicate row and the next edit produced row 4. Including the public
head captured when preparing the send kept the retry at row 2 and
allowed row 3 for the next edit. The peer and a fresh reader agreed
on both winning versions. A changed public head requires reconciliation.
It does not establish which request succeeded.

This test ordered events on a single thread. Live still sends
synchronously. The private check and public append use separate
databases. A concurrent writer between the two remains an open risk.

## A shared freehand layer

**Replicate one entry per completed stroke, in drawing order.** In
`0a78427c` two artists drew across each other offline. Storing one
archive per layer under a single map key lost a stroke. Storing Ink's
individual mark frames in a ymo array kept both. The respective updates
were 174 and 214 bytes for these two three-point inputs.

The two drawings and a late reader agreed at eight checkpoints under
both author assignments. The 48 projections compared editable strokes,
a locked underlay and every pixel of a 64 × 64 rendering. Changing the
ordering of concurrent red and blue strokes changed 138 red-channel
samples at the crossing. A later green stroke from the lower-numbered
author always went on top. Sorting by author alone would break that
ordering. Undo and Redo could remove and restore the middle stroke.

Keep live pen motion private. On pen-up, append the finished mark
in page coordinates. Its archive frame preserves positions and widths.
The trial recovers pressure only for its fixed linear brush. It promises
no general reconstruction of raw stylus data. Test arbitrary reshaping
separately before replicating edits to existing points. The
[stroke privacy trial](#what-link-reveals) also tested which deleted
marks survive the trip.

### What a stroke means

[Y.Array](https://docs.yjs.dev/api/shared-types/y.array) can carry
binary values. Store a stroke as one immutable mark frame. A helper
that mirrors a stroke needs to know *which* mark the artist chose.
A peer can insert an earlier item and change the stroke’s index.
Use a [relative position](https://docs.yjs.dev/api/relative-positions)
to locate the item and keep its writer and clock with the proposal.
Recheck the original item on acceptance. A neighboring item at the
same position or an identical redraw cannot inherit the earlier approval.

Keep the rendered stroke separate from the input trace.
[InkML](https://www.w3.org/TR/InkML/) distinguishes pen position,
force and time. Moxi’s freehand archive stores position and width for
each vertex. Many combinations of pressure, speed and brush settings
can produce the same width. Preserve the original samples separately
if replaying a different brush becomes a requirement.
[Predicted events](https://www.w3.org/TR/pointerevents3/#predicted-events)
are guesses about future input. A browser port should draw those
temporarily and replace them with observed points before committing.

### A reader outside Moxi

In `4cf70ba3`, Yjs 13.6.33 decoded both arrival orders, Undo, Redo and
late duplicates. A JavaScript writer appended a dot with fractional width
and a signed zero coordinate. A fresh ymo replica received the delta twice
and an older Undo. Ink recovered three editable marks. The 88-, 64- and
40-byte native frames matched exactly. A local point edit worked in
Studio. Sharing point edits remains an open design question.

### A window two artists can use

`285208cc` runs two independent replicas in one AppKit window. During
the replay B added a dot while A considered a coral wing. Both saw the
dot. Only A saw the preview. Once A accepted it the pages matched.
Undo removed the reflection from both and kept the dot. Removing the
source and replacing it with an identical mark invalidated the proposal
in the model test.

Seventeen long gestures added 34,782 line segments across the two pages,
beyond the native 32,768-line budget. Above 8,192 committed vertices on
a page, render its committed marks to a double-resolution bitmap and
keep the moving pen and previews separate. The original 19 screenshots
were byte-identical with this fallback enabled. Sampling the final
segment on both dense pages confirmed the committed color on both, the
preview on A alone and clear paper after Undo.

A control run forced both pages to keep using vectors. The first
19 paper regions matched the fallback, then B lost the end of a
teal stroke that A could still see. The three dense frames exceeded
the line budget by 2,660, 3,683 and 614 lines respectively. Both
documents still agreed. Check what each artist sees as well as what
the replicas store.

`df92014a` uses Ink’s editable SVG writer on one artist’s committed
marks. A whole-file comparison matched a clean Studio. Another artist’s
unlinked work, a pending preview and an undone stroke changed none of
the bytes. The one- and three-mark files reopened with fresh history.
Editing and undoing one point per mark preserved the original geometry.
A saved drawing can start a new project. It cannot resume the room.

### What Link reveals

In `44a52f75` a Yjs reader inspected 36 snapshots in two writer orders.
The first offer was 152 bytes. It exposed the point at x = 99 that the
artist had drawn and undone while offline. Re-encoding through a fresh
replica reduced the offer to 112 bytes and removed the point. Both
packets disclosed the deletion and writer. Later snapshots could
include that point if the artist restored it before sending.

Expire a review when its source is deleted. On the original writer,
a position attached to a stroke followed its replacement after Redo.
A new ymo reader and Yjs resolved the same position one place later.
The local Redo link never crossed the wire. Both encodings behaved
the same way. Require a new observation and approval after Redo.

### What Duet sends now

`546b23ad` gave each artist a separate outgoing copy without Undo
history. Advance that copy from the live document, then verify the
insertion clocks, deletion ranges and every block in those ranges.
The private editor still supports Redo. A failed check on either
side pauses both before delivery. The original bytes never serve
as a fallback. The two receives are sequential, so an error during
the second receive could leave one page ahead.

In `5790900f`, each outgoing copy sends a difference against the live
recipient’s vector, even when insertion clocks match. One Undo sent
only deletions. On relink, the first offer fell from 24,750 bytes raw
to 112 bytes filtered and 57 as a difference. Yjs checked 120 full
frames and applied each of 40 differences twice. The item IDs, point
bytes, order, clocks and deletions matched full merges. Neither filtered
path sent a deleted stroke. The raw control exposed 30 deleted payloads
per writer order.

On ten 1,024-point strokes, the final two-way update for a tap took
59 bytes against 492,608 for checked full copies. The median linked
tap over seven samples fell from 9.884 to 0.137 ms. The initial link
still took 275 ms and the slowest tap took 139 ms. These headless
timings exclude drawing and presentation. The demo can read the exact
other document in one process. An independent peer may have restarted
and lost the state it previously advertised.

### When a peer has lost the drawing

In `8aed31aa`, Yjs needed 73,818 bytes for three 1,024-point strokes
after filtering. That exceeds Live’s 65,536-byte frame. The test sent
three parts of 32,780, 32,780 and 8,294 bytes including headers. It
interleaved two equal-sized drawings and rejected parts from the wrong
generation. Only a complete update produced a drawing change.

The catch-up difference was 49,209 bytes. A peer that still had the
first stroke got the other two. A peer that remembered only its state
vector got zero visible strokes with no exception. Both Yjs and ymo
kept pending data. An independent writer was easier to lose. In
`de7b5f6e`, ymo showed two strokes, no errors and no pending work,
yet the third stroke was missing.

Before acknowledging a generation, check a scratch merge against the
complete sender’s clocks and deletion ranges. Require coverage and
allow extra local changes. A full retry preserved the receiving artist’s
own stroke and Undo. In another case all clocks matched and a six-byte
deletion still had to cross. A state vector alone cannot prove receipt.

### One artist can have several writers

A copy of a drawing can become a second independently writable file.
In `81cca879` two copies continued writer 41. Each put a different
stroke at 41/1. Their clock and deletion checks passed. Both accepted
two-byte differences and full retries, but the drawings stayed different.
Undo of one stroke erased the other copy’s different stroke. Separate
writers 51 and 61 preserved both additions and selective Undo.

Follow the [Yjs guidance on client identity](https://docs.yjs.dev/api/faq).
Give each editing session its own writer. Keep artist attribution in the
host. The demo’s fixed IDs work only inside its paired session. A stroke
from an earlier writer still renders after restore but falls outside
the current writer’s Undo and Reflect. Derive the enabled state of
Reflect from the same ownership rule used to choose its source.

Restore the available history before enabling the pen. In `a16b533d`
we forced a second writer to use ymo’s randomly selected ID. On
restore, ymo rotated its ID before the first edit and both strokes
survived. With both writers already offline at the same occupied clock,
no rotation occurred. A later edit triggered rotation and left the
different first strokes in place.

The host also needs an opening ID for delayed gestures. Two sessions
each used writer 11, clock 0 and ticket 3. A synthetic delayed Accept
for x=377 approved x=309 in the second session. A different opening ID
blocked it. A permission revision blocked a gesture retained across a
policy change inside one opening. Today’s script runs synchronously.

### Which drawing survives a crash?

In `309d1c81` a trial that committed each chunk separately advertised
32,768 bytes of a 73,818-byte drawing after a crash. One transaction
for all three rows let readers keep using the previous complete drawing
through exits after inserts one, two and three. An exit after commit
and before acknowledgment left the new drawing readable. Retrying
both generations added no rows. This follows [SQLite’s isolation
rules](https://www.sqlite.org/isolation.html) for separate connections.
It tests process exit on one Mac. Power loss remains untested.

In `99461b48` five successive Duet processes reopened two drawings.
One artist drew a wing, reviewed a reflection, received a dot from
the other artist, accepted twice, undid and redid. Undo left the dot.
Both final editable SVGs matched byte for byte. Yjs checked ten pairs
of private and outgoing documents, including every vertex. An undone
1,024-point stroke remained in the first private copy and crossed in
none of the checked updates.

The same trial exposes two distinct ways a room could lose work.

- **Replacing the whole room with the last publication.** The last
  drawing had only the body. It decoded cleanly. Retaining both
  independent updates recovered all four strokes. A later complete
  publication covered both histories. Keep each independent update
  until its replacement covers its clocks and deletions. This assumes
  unique writers and trusted, complete snapshots.
- **Saving the receipt first.** After a crash the receipt suppressed a
  retry, leaving the wing without the dot. A single transaction for the
  merged private drawing and receipt recovered correctly after exits
  just before and after commit. Recheck the private revision in that
  transaction. Send acknowledgment only after commit.

The relay uses real drawings, fixed writer IDs, scripted approvals and
four exact SQLite deliveries. The receiver crash test takes verified
merge results as inputs. It proves transaction ordering separately
from the merge. Integrating that ordering with two open windows,
per-writer allocation and recovery remains the next step.

### A checkpoint and a receipt need different evidence

The private result of receiving a drawing can include extra local work.
Using that result to compact the public room would disclose it. In
`f6c67a00` a checked private candidate covered both published updates
and contained an unsent dot. Another candidate would apply a private
Undo with no change in clocks. Rebuilding solely from the published
inputs kept the dot and Undo private. After publishing the Undo, the
checkpoint recorded the deletion without the removed geometry.

A serialized SQLite schedule added a new wing while maintenance worked
from two earlier names. Replacing the whole list of names dropped the
wing. Replacing just the two immutable names used as inputs preserved it.
This trial does not reclaim records or measure lock contention.

A receipt also needs the identity of its intended publication. Yjs
returned the same two bytes, `00 00`, for a fully synchronized body
and a fully synchronized body with a new dot. A restored reader without
the baseline applied those bytes without errors or pending data. A
1,836-byte full update restored both marks. Do not use the packet bytes
alone as a receipt key. The single-delivery persistence fixture does
this only to isolate transaction ordering.

### Where the host checks approval

Two Accept attempts in the relay issued exactly one approval. The second
had no live ticket. At the pinned Moxi revision, `CapabilityBus.approval_matches`
compares the request ID, capability, token and approval source. It does
not compare the drawing arguments. Keep the exact request and proposal
in the host. Never trust a helper to construct an approved invocation.

Duet registers nine descriptors and the relay adds a tenth for Receive.
That reaches `MAX_CAPABILITIES` in `src/moxi/capability_types.mojo`.
The two-entry sharing experiment uses a separate bus. Preserve that
separation or budget the descriptors explicitly before integrating.

### When Pause takes effect

The relay in `91a661df` put a competing Pause or Undo between the last
private check and the public commit. Both could succeed before the older
wing reached the room. [SQLite’s immediate transaction](https://www.sqlite.org/lang_transaction.html)
let the sender reserve the private file first. The competing action
returned busy and succeeded on retry. A process exit after the public
commit left the wing visible. The public head check refused a duplicate.

The companion native trial used ymo’s test lock, an in-memory grant and
a real color journal. A second connection failed to save the right wing
between validation and public append. The original sender verified the
left paint in the public journal and released the reservation. The same
private save then succeeded. The peer saw only the left paint.

The Python test puts permission changes in the reserved database.
The native trial only protects private writes. Neither proves that
multiple independent permission owners coordinate or that two files
commit together.

In `a2d45de3`, an Undo saved locally before a busy Pause retried. The
resulting send had a current grant, private revision and public head.
Stopping the queue only when Pause succeeded allowed two frames out.
Stopping on click held the room at one. A simulated second queue that
ignored the first owner’s flag published both. All three preserved the
private Undo after Pause. Give each opening one sending authority.
When the public result is uncertain, suspend sends until the owner has
reconciled the journal. A missing acknowledgment cannot promise privacy.

### What the window guarantees

The paired Duet and separate Live windows also ran over a clean archive
of main at `645b05c7`, using the experiment at `43c4c733` for Duet and
`de7b5f6e` for Live. All 56 captured frames and six SVGs matched the
corresponding earlier runs byte for byte. This checked compatibility
without changing the editor worktree.

In `56f9f085`, Save asks the bus for permission on the chosen page.
A replay through the AppKit event loop saved two marks with a preview
open, four after acceptance and three after Undo. While paused, B saved
a different three-mark picture. The test checked the path colors and
editable metadata. It substituted a file URL for the system dialog.

A retained accessibility button from a previous review could no longer
approve the next one. The U shortcut, accessibility Pause and Space
with Pause focused interrupted active gestures. In the last of 25
captures, A had 20 marks and B had 19. The page regions in the first
22 matched the previous replay pixel for pixel. The two artists share
a screen. Privacy here means exclusion from the other document.

In `172a1bc7`, Ink read the four files saved by the native window.
The complete SVGs matched the scripted gestures. Moving one point on
each of the 12 marks, saving and reopening kept the edited geometry.
One more edit and Undo per mark preserved that result.

The color windows had a separate approval bug. Holding an accessibility
reference to Accept across two proposals let the old button queue an
approval for the new one. In `36f5125b` the old action failed, the
queue stayed empty and the current button remained usable. All 76
screenshots and both SVGs matched the previous color replays. The probe
called the native accessibility action directly. It did not run VoiceOver.

### Drawing latency

Keep the previous image until a local or received mutation invalidates
it. In `bd119f9c`, median preparation time during a drag over two dense
pages fell from 340 to 0.49 ms. Comparing all the marks every time took
16.5 ms. All three matched across 15 pairs of page images. The window
uses the revision check. It still rebuilds on edits and duplicate
receives. Save always projects fresh marks.

In `9e656bd5`, two shared snapshots reduced a linked append from
279 to 18 ms and matched all 20 reference images. A cache miss cost
136–148 ms. Keep this as an experiment until the renderer can explicitly
resume from a previous image. Dropping collinear points changed 9,558
pixels. Removing join discs changed 8,181 on wavy strokes. Keep the
original geometry. These measurements exclude native presentation and
come from one shared Mac.
