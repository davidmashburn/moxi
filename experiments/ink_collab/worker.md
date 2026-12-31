# A palette worker that can only suggest

[The delayed script](delayed.md) already protects a proposal against edits
while the answer is in flight. This trial asks two more questions. May
the host disclose this palette? Does the review still belong to this job
when a second UI path can replace a suggestion?

Run `bash experiments/ink_collab/worker.sh` with Mojo activated and ymo
at `../ymo` or `YMO_ROOT`. It builds a disposable headless test with the
real Moxi capability bus and ymo document. No account or service is used.

## Shared with the interactive demos

Both windows use the synchronous helper in [Workspace.dispatch](workspace.mojo).
**Suggest** grants one local read of the left wing. **Pair colors** grants
one read of both, left first. **Refresh** uses the scope of the stale
review. Each of these actions calls [Policy.allow_release](policy.mojo)
before looking up helper RGBs. The bus receives the wing indices. The
pure helper receives the selected RGBs and returns a single color.

If release or proposal is disabled, a stale review stays available for
another Refresh. A disabled Accept leaves the review open and applying it
later requires a fresh click. A pin recall uses its saved swatch to create
a new proposal without invoking the helper or requesting a palette read.
The previous request cannot approve the recalled color.

## The delayed host's call path

1. An artist requests a suggestion for one wing or a pair. The trusted UI
   supplies the target, dependencies and consent for this read. In
   [PaletteHost.request](worker.mojo), the same Policy authorizes
   `ink.palette.release` as `CALLER_AGENT` with an ordered list of wing
   indices. Denial returns no colors and no job. Only after authorization
   does `delayed.Host.start` read the versions and RGBs.
2. The scheduler keeps the handle. Only `script(job.colors)` crosses the
   simulated worker boundary. Its input is one or two integers, target
   color first. Its entire output is one packed RGB. The worker receives
   no wing IDs, document, history, editor, bus, token or callback handle.
3. The scheduler calls `deliver(job.handle, answer, now=...)`. In one
   serialized turn, `Host.reply` checks correlation, deadline and versions,
   then `Editor.propose` asks Policy to authorize `ink.propose`. Policy
   validates RGB and supplies the caller identity. A successful call
   creates a review without writing to the drawing.
4. The UI calls `show` for the original and proposed color, target, paired
   flag and review identity. Cancel discards the job. Only a separate
   artist Accept event calls `accept(shown, now=...)`. The host matches
   the displayed fields, job handle and editor request. `Editor.accept`
   checks `ink.accept` with fresh approval and checks versions again
   before painting. Each authorized stage goes through
   [Policy._authorize](policy.mojo) and `CapabilityBus.authorize`.

## Why track two identities?

At revision `ab2eda74` we observed an old job handle approving a new
review. After the host displayed a right-wing suggestion, recalling a
saved teal left-wing pin replaced it. The old Accept event painted the
left wing teal. The bare host had looked up the current pending ID when
accepting the old handle.

[Host](delayed.mojo) now remembers the editor request ID at publication.
If another UI path replaces a review, the old job detaches before expiry,
cancellation or approval can act on the replacement. While waiting for a
reply, the host also checks the editor's next request ID so a review
opened and dismissed between callbacks still supersedes the job. The
worker adapter separately verifies the fields displayed to the artist.

## Local test results

[The regression](worker_test.mojo) requires the bare host to deny the old
Accept and preserve the pin for its own approval. The adapter tests
recall a pin both while the worker is waiting and after its suggestion
appears. Cancellation, expiry and late results leave the new review
intact. A mismatched displayed swatch never reaches the acceptance gate.

A disabled release returned no colors. Disabling proposals while the worker
ran blocked the reply. Disabling acceptance kept the drawing unchanged
until a new user action after re-enabling it. The accepted paint created
exactly one undo step. Late and duplicate replies and an older review of
the same RGB failed. A peer changed the second input and changed it back
to gold. Its new version blocked publication before delivery or returned
stale at acceptance. Neither an old Accept nor expiry dismissed the pin.

## Scope

Release authorizes a single local read. Disabling proposals later blocks
publication without recalling colors already disclosed. To stop an
outstanding job, cancel its handle. Approval to read never authorizes a
paint. The bus authorizes the trusted adapter, which owns the arguments
and performs the operation. The script has no capability dispatcher.

The delayed trial is an in-process simulation with one job or review per host.
It relies on a trusted scheduler, serialized turns, unique opening epochs
and monotonic ticks. It reuses the shared Policy and internal Host methods. It
provides no process isolation, transport, durable job recovery or real
timer. The test drives explicit UI decisions programmatically. The interactive
demos use the synchronous rule and do not schedule delayed workers.
