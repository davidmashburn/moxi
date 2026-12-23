# Collaborative scratchpad

Open the macOS app with `pixi run --locked scratchpad` from the Moxi root.
It starts two in-process ymo replicas and a scripted proposer. One SQLite
file holds the edits. No server, account, network access or model is needed.

### Installing from a clean cache

If Pixi reports no matching `canvas_mojo` output for your platform, run
these commands from the Moxi root. Keep the override in the same shell
for subsequent Moxi tasks. CI sets it automatically on macOS and Linux.

```sh
export PIXI_BUILD_BACKEND_OVERRIDE="pixi-build-mojo=$PWD/scripts/canvas-build-backend"
pixi install --locked
```

The [launcher](../../scripts/canvas-build-backend) uses pixi-build-mojo
0.2.9 to produce the platform-specific Canvas package in the lockfile.
Version 0.3 produces a platform-independent package with a different build ID.
This setting affects every Mojo package built from this shell. Run
`unset PIXI_BUILD_BACKEND_OVERRIDE` when you finish with Moxi.

## Try a stale proposal

Begin with a fresh database or select **Reset**. Use the buttons, Tab and
Enter, or the single-key shortcuts printed beside each action.

1. **Propose** (P) and **Reject** (X). The array, revision and four metrics
   stay unchanged. Propose again. The card shows what the script saw.
2. **Set third to 7** (7) edits the peer while the proposal is pending.
   The sum, mean, mean of squares and maximum change from 15, 3, 11 and 5
   to 19, 3.8, 19 and 7. The card still shows the earlier inputs.
3. **Accept** (A). The host refuses the stale request. Propose and accept
   again. Both replicas now contain the phrase `sum of square` once. Its
   result is **95**.
4. **Reopen** (O) rebuilds both replicas from disk and invalidates old
   requests. Closing the window and starting the app with the same file
   also restores the accepted expression. **Reset** (R) creates a new
   revision. It preserves the previous history.

The default file is `dist/scratchpad.db`. Pass an absolute path to choose
another file. Use a new file for this experiment. The two peers share one
host and a serialized commit loop. An independently opened window reloads
external changes on Reopen or when it detects a stale write.

### Inspect a saved revision

After `pixi run --locked scratchpad-build`, use the same path as the app.
The following example assumes the default file and at least three revisions.

```sh
./dist/scratchpad "$PWD/dist/scratchpad.db" --inspect
./dist/scratchpad "$PWD/dist/scratchpad.db" --inspect 3
```

The first command prints the latest committed document and its Mojj results
as JSON. The second recomputes revision 3 even after a later reset. With a
fresh file and the steps above, that revision still contains the approved
phrase and 95. Inspection opens SQLite read-only, verifies the chosen prefix
and exits without opening a window. Missing files and unknown revisions fail.

### Try two windows

After `pixi run --locked scratchpad-build`, launch the following command
from two terminals in this checkout, using the same file in both.

```sh
./dist/scratchpad "$PWD/dist/together.db" --follow
```

Propose in the first window and set the third value to 7 in the second.
The first window invalidates the pending review. Propose again and accept
there. The second window shows 95 without a manual reload. Try Reset in
that window. Both return to five inputs. Close both windows to stop.

Each process has its own session and two in-memory replicas. The processes
share one local SQLite file and serialize commits there. In follow mode,
each checks the head and displayed history roughly four times a second.
A new revision triggers a restore and redraw and cancels any pointer press
that began on the previous revision. An input racing the refresh still faces the
write-time revision check. Only saved edits cross windows. If a refresh fails,
**Offline** leaves the last verified values on screen and disables all actions
except **Reopen**. The host also refuses direct commands and discards late
proposals and calculations while offline. Restoring the file alone does
not resume editing. Wait for the lock to clear or restore the original
file, then choose **Reopen** to start a fresh review session.
A different workspace or a conflicting history cannot replace the open one.

Interactive connections use a 25 ms SQLite busy timeout. This limits lock
waiting per operation. It does not bound the total time to rebuild a view.
In one headless trial, a second connection reserved the writer during
Accept. The app returned in 34 ms after reloading revision 1. With an
exclusive lock, a follow check marked the app offline in 42 ms. Both paths
retired the pending approval. Neither retried the edit automatically.

## Disconnect two independent workspaces

Run `pixi run --locked scratchpad-peers` from Moxi. This headless test
uses the same Scratchpad host, approval checks and Mojj calculations as
the app. The two processes each open their own SQLite file in a private
temporary directory. They exchange bounded frames through ymo’s local Unix
socket trial. No shared database, network service or model is needed.

1. Start with the same seed, verify it over the socket and disconnect.
   The server replaces the third value with 7 offline. The client replaces
   the first with 9. Both now have revision 2 with **different content**.
2. Reconnect with a pending proposal at each host. Deliver the other edit
   and force one process to exit just before or just after SQLite commit.
   The survivor detects the missing acknowledgement. The test repeats
   both failure points with each host as the interrupted writer.
3. Restart and resend the original packets. Both histories reach revision 3
   in opposite edit orders. The hosts compare clocks, delete sets, encoded
   state and visible values. The merged array is `[9,2,7,4,5]`. A stale
   approval and a delayed calculation cannot change it.
4. Approve a fresh proposal on the server and replicate the saved expression.
   Repeat delivery and restart. Both hosts recover **175** at revision 4.

For an independent check, make Yjs 13.6.33 resolvable by Node and run
`SCRATCHPAD_YJS=1 pixi run --locked scratchpad-peers`. The oracle checks
both SQLite histories, applies every packet twice and compares the results.

The roles, common seed, distinct cell assignments and one expression author
are fixed for this experiment. Each receiver reconstructs the packet it
expects before admitting it. This checks the operation bytes. It cannot
authenticate a peer or prove that a remote human approved a change. Use
only cooperating processes. The interactive `--follow` mode continues
to use one shared file.

## Build and check

Use sibling checkouts named `moxi`, `ymo` and `mojj` with the scratchpad
changes, or set `YMO_ROOT` and `MOJJ_ROOT` to their absolute paths. The
runner needs a C11 compiler, SQLite headers, library and CLI. AppKit builds
also use Clang, Cocoa and CoreText. Run these tasks from Moxi.

For a reproducible pairing, point `YMO_ROOT` at ymo revision
`bd700c1d7f46f2d5aacbe0bd5b04c3dc3ea479ca` and `MOJJ_ROOT` at Mojj revision
`03d924ce9773d3d02f4fa7504845734e3b8ee557`. These revisions include the
experimental modules used by the tests. The historical base revisions below
predate them. For example, a checkout without `ymo/simulated.mojo` cannot
compile the shared formula trial.

```sh
pixi run --locked scratchpad-test
pixi run --locked scratchpad-formula
pixi run --locked scratchpad-replay-test
pixi run --locked scratchpad-bench
pixi run --locked scratchpad-build
./dist/scratchpad "$PWD/dist/scratchpad.db"
```

The first task tests two independently reconstructed histories, headless
frames, control routing, delayed calculations, canceled proposals, malformed
output, stale writers, SQLite failures and process death after commit.
A seeded queue also exercises delayed, duplicate and dropped updates,
concurrent replacements and deletion to empty. Each visible transition is
checked against a fresh Mojj batch evaluation.

For native verification, choose a **new** trace directory. The probe injects
AppKit key events and accessibility presses into a real window, then closes
it and replays the session headlessly. To capture the native views too,
set `MOXI_LIFECYCLE_CAPTURE_DIR` to a separate output directory.

```sh
pixi run --locked scratchpad-probe "$PWD/trace"
pixi run --locked scratchpad-replay "$PWD/trace"
```

Without an argument, replay uses the checked-in [synthetic session](fixture/).
The session manifest fixes the seed, viewport and evaluation mode. A Moxi
EventReplay stores ten inputs. Each JSONL row records the action, ordered
update-v1 deliveries, observer deltas, decisions, completions, document,
compiled expression descriptions, accessible controls and a software frame
checksum. The first row includes initial synchronization. The input trace
excludes OS noise and unrelated keystrokes. The headless comparison uses a
fixed bitmap font at 840 × 600. It does not compare AppKit's font rasterizer.
The runner supplies a private temporary directory. Replay reserves a new
journal path before opening SQLite. The test also tries an existing journal,
an empty file, a dangling symlink, an altered delivery and paired truncation.
Interactive sessions never save this trace.

For an independent check, make Yjs 13.6.33 available to Node and run
`node experiments/scratchpad/verify_yjs.cjs` from Moxi. Append the probe
directory to check a fresh recording. The script recreates the edits in
Yjs, including the restart, and compares the update bytes, observer deltas,
both replicas and displayed calculations at each input. The app and its
regular tests have no Node dependency.

The same probe then runs the interaction again on another temporary file,
closes the native window immediately after approval and starts a fresh
process. The new window must expose the accepted value 95 at revision 3.
Finally, two concurrent AppKit processes exercise the same refresh logic
as `--follow`, using a separate file. They check stale review cancellation,
fresh approval, the displayed 95 in both windows and the return to 11
after reset.

Run `pixi run --locked scratchpad-formula-live` on macOS to
[edit a shared formula in two windows](FORMULA.md). The example uses the
same sibling dependencies and keeps both replicas in memory. Run
`pixi run --locked scratchpad-formula-live-test` for the hidden AppKit
replay or `pixi run --locked scratchpad-formula` for the headless checks.

## Boundaries

- A single array holds five integers and optionally the approved phrase in
  slot six. This makes reset atomic. A serialized replacement is one delete
  and insert. Two disconnected writers replacing the same position may
  retain **both** insertions. This UI does not implement spreadsheet cells.
- The host computes the proposal ID, actor and session. The proposer gets
  visible semantics and a single allowed response shape. Only a human action
  can issue a CapabilityBus approval. The host rechecks the suggestion and
  revision, then commits its request identity with the edit. Repeated
  authenticated requests recover their saved receipt. Conflicting reuse
  fails. The host verifies the operation stored with the receipt and refreshes
  a window that missed a commit. The script cannot supply an approval, SQL or raw peer updates.
- Saved refers to the last committed view. A failed write discards the
  candidate and reloads the durable state. Reopening audits the journal.
  Open windows check the workspace identity and a checksum of the previously
  seen history before writing. A diverged copy with the same revision fails
  closed. Every 32 revisions the host attempts a full-update checkpoint. Pending
  proposals and computed numbers stay out of history.
- The app copies the five values. Mojj checks its exact incremental mean of
  squares against the compiled batch phrase on every published revision.
  A completion must match the current session and revision. The proposal
  and calculation run inline. No inference or background scheduling is
  required for this interaction.

## What an input cost

One optimized run of `scratchpad-bench` exercised 32 seven-action cycles,
224 semantic inputs and 97 committed revisions, including the initial seed.
Timing begins at dispatch and ends when the new frame packet is built.
It includes proposal handling or persistence, peer synchronization,
evaluation and accessible frame construction. It excludes waiting for work,
native drawing and display refresh.

| Revisions through | Ordinary edit, median / p95 (ms) | Reopen, median / p95 (ms) |
|---|---:|---:|
| 25 | 1.12 / 1.54 | 0.66 / 0.90 |
| 49 | 1.25 / 1.76 | 0.74 / 1.16 |
| 73 | 1.75 / 4.07 | 0.97 / 1.77 |
| 97 | 1.76 / 2.20 | 1.33 / 1.52 |

There were 23 or 24 ordinary edits and eight reopens per window. The three
edits that also checkpointed took 3.08 ms at the median and 4.07 ms at the
maximum. A separate run under compiler load had a much longer outlier.
The samples support keeping five-value evaluation inline for now. Full
history checks grow with the log and SQLite can wait for a lock. Measure
larger documents and contended writers before using this as a frame budget.

## Reproduction baseline

The macOS arm64 trial used Apple M4, macOS 27.2.1, Moxi's locked Mojo
1.1.0 (8189361e) for all three imports and Mojo 1.2.0 (2016d0cd) for
standalone ymo tests. The following bases precede the experimental changes.

| Checkout | Git base | SHA-256 of pixi.lock |
|---|---|---|
| Moxi | `722bc0a773611da36dc3d82ed30462b66f685de7` | `b17ce5daafc18cb10ca54e75c338fa4bf6ac9e2f3839dd9e4e65e818e32977f0` |
| Mojj | `ea4474ac2006a2dc93add730e2ef8ba7768bada8` | `ce36c9bfa6d1b1963630ff166e53e430990b6252e77ba68ce2c7aff6bd3c7c45` |
| ymo | `210d0c730dfcbfa6ddd0e91e48c9610f6c1caa24` | `0fa1535b6303ffc360a717750192dd4398cdabf547664502af68f98cd59e4dd7` |

The ymo base commit alone lacks the local implementation. Before the trial,
`find ymo tests -type f -exec shasum -a 256 {} + | sort | shasum -a 256`
in the ymo checkout gave
`0c516fffd27932fa67e8c168ef49821fe5c2ad4bb4714586785874e1f7142d07`
for the eleven pre-existing source and test files.
