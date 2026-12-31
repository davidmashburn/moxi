# Publication at the SQLite boundary

Run `bash experiments/ink_collab/publish_clean.sh` with Mojo active and
ymo beside Moxi. The script copies [Live](live.mojo) and the mailbox into
a temporary directory and replaces just the mailbox encoding call. The
test-only switch chooses either the existing encoder or a fresh replica
that receives the complete source update and immediately re-encodes it.
The script removes the copied sources, binary, rooms and private journals
on exit. This leaves the installed sender unchanged.

## Results

The headless trial passed with 15 SQLite rows per room. All 29 filtered
frames contained only winning RGBs. All 45 rows passed the metadata,
delivery and immutability checks. The mixed room kept the original first
row, with its previously undone teal still readable. Existing rooms
therefore retain their original disclosures.

| Sequence | Current sender | Filtered sender |
| --- | --- | --- |
| Offline teal, Undo, Share | Teal readable | No RGB |
| Pause, pin and preview coral, approve, Undo, Share | Coral readable | No RGB |
| Pause, teal, approve coral, Share | Current coral reaches the peer | Only coral |
| Undo while sharing | Peer sees teal again | Only teal, now a new winner |

The switch is compatible with these two-wing histories. For the demo I
would use the [checked encoder](visible_update.md) before making a promise
about new publications. The bare import assumes a complete, valid map
and working garbage collection. It has no independent publication guard.
A failed check must stop sharing, never fall back to sending the full
history. Near the frame limit, the checked encoder alone took about
134 ms in its separate benchmark. Keep that work off the drawing loop
for a larger editor and retain the local-save-before-publish guarantee.

## Verification

[The trial](publish_clean.mojo) uses two Live editors and their actual
private persistence and public outboxes. It exercises three rooms. One
uses the current encoder throughout, one filters every row and the last
switches after the first unfiltered publication. Before checking what a
new recipient sees, it reads each appended row through the journal and
decodes the raw Pair payload. A later import can collect hidden RGB
values and obscure what the sender actually disclosed.

- Every filtered RGB item must match the source by writer, clock and
  color. The route, deletion ranges, state vector, exact winner IDs
  including deleted IDs and both colors must survive delivery. A late
  reader should have no local Undo. Reopen, concurrent edits to one and
  both wings, local Undo and the next write must still converge.
- Re-reading the entire outbox must reproduce the original bytes of
  every earlier row, including the original unfiltered publication.

## Choosing a scratch writer

The staged sender reuses the source's own locally assigned writer ID.
The scratch object only imports and encodes. It never edits, escapes
the call or supplies a writer for a subsequent operation. ymo renews
automatically assigned IDs on collision in `Doc` but an explicit ID
stays fixed. The independent check compares the entire frame with one
created using a fresh random ID absent from the source store. All 29
comparisons were byte-identical. Neither
route requires reading an ID from a peer's raw frame. In any design
where the scratch object could write, allocate a separate ID and check
that it is unused.

Filtering still publishes client IDs, clocks, predecessors and deletion
metadata. It cannot recall old rows, erase local history, prevent later
Undo from republishing a color, or promise that other map types, future
ymo versions or mixed-version rooms filter every sender.

The trial uses trusted local SQLite journals and real Live dispatch.
It reopens both editors in one process with newly assigned writer IDs.
It does not test process crashes, native-window latency, adversarial
inputs, or every possible merge order. The two random writer IDs determine
the winner of each simultaneous same-wing edit.
