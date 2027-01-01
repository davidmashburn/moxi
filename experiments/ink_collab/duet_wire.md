# What crosses a Duet link

Run `experiments/ink_collab/duet_wire.sh` from the repository root with Mojo on
PATH and ymo in `../ymo` (or set `MOJO` and `YMO_ROOT`). This headless trial
stages the current Duet module in a temporary directory. It copies both outgoing
updates before either receive. Each path sends full updates and leaves both
live Undo and Redo stacks intact.

- Mode 0 sends the original bytes.
- Mode 1 rebuilds a fresh ymo array document without an Undo manager for each
  full update, then encodes that document.
- Mode 2 keeps one private outgoing document per artist and opening, without an
  Undo manager. Each send advances it from the live document using the outgoing
  document's state vector and then encodes a full snapshot. Only the sender
  handles this intermediate difference. Even equal vectors need that step
  because Undo can change only the deletion set.

For each author, the test decodes all 20 sent frames in each mode. A tap and a
1,024-point stroke are undone during Pause while each artist adds a different
public mark. It checks the first offer's deletion spans, duplicate delivery,
relinking, peer Undo and Redo, two deliberate restores, stale preview rejection
and a final linked Undo of each restored mark. Every binary payload must match
a fixture byte for byte. Both peers must agree on live order, geometry and item
IDs, and all three paths must produce the same trace. The pre-Redo column
counts payload occurrences across frames, including repeated sends.

The control must expose both undone marks on the first offer. Both filtered
variants must send zero deleted binary payloads, including from the other peer.
Deletion clocks remain visible. After deliberate restoration the peer already
has the geometry. On linked Undo its simultaneous outgoing update still carries
that mark as live once, because both updates precede either receive. No send
filter can withdraw a copy already shared.

This trial covers trusted, complete updates from the two fixed writers. A fresh
reader cannot in general reconstruct a differential update without its base.
The mirror test discards both outgoing copies before the last relink. It also
injects an extra writer into the second outgoing copy in a separate run.
A clock mismatch must pause the link before either frame leaves. The clock
check cannot detect unrelated openings that reused identical writer IDs and
clocks. Never reuse an outgoing copy across openings. No path retries a failed
filtered send with raw bytes.

## Observed frames

Both writer orders passed all three paths on macOS. Each row gives
the same counts for either choice of author, across 20 frames per run. The two
sizes are the author's first offer after Pause and the author's subsequent
merged offer, each in bytes. Payload counts include both directions.

| Send path | First offer | Merged offer | Before deliberate Redo | All deleted payloads |
| --- | ---: | ---: | ---: | ---: |
| Current full update | 24,750 | 24,797 | 9 | 30 |
| Full update through a fresh reader | 112 | 159 | 0 | 0 |
| Full update from an incremental mirror | 112 | 159 | 0 | 0 |

The traces agreed on visible item IDs, order and geometry. Undo and Redo still
worked on both sides. Both filters retained the original deletion clocks.
The linked Undo with matching state vectors, scratch restart and stale preview
checks passed. The mismatched second mirror paused the link with no deliveries.

## Measuring the cost

Run `experiments/ink_collab/duet_wire.sh --cost`. After the correctness checks,
each mode and fixture starts a separate process. The small drawing has eight
16-point strokes, the line
drawing has ten 1,024-point strokes, and the dot drawing has 1,000 taps.
Each artist starts with half the items inserted as one offline ymo batch.
The first artist then draws and undoes one extra stroke of the same size
through Duet. The test times the first link separately and keeps that artist's
Redo available while the other adds seven taps through Duet.

The exchange timer covers authorization, both full encodes, optional filtering
and both receives. The outer timer also includes the draw action and local
append. Both report median, minimum and maximum in microseconds. The last
byte count is the sum of both outgoing frames. No packet copies are retained
for inspection in this mode. On macOS, `/usr/bin/time -l` reports peak resident
bytes for each whole process, including setup and final checks. That peak
cannot isolate transient filter memory. These are bounded headless measurements
on a shared machine, with no rendering, network or stress to a memory limit.
Offline batches also have fewer Undo entries than a page drawn
one gesture at a time.

### Observed cost on macOS

One run of each case used Mojo `-O1 -j 1` with assertions. Times are in
milliseconds. Parentheses give the observed range of the seven linked taps.
The link column is one initial two-way exchange. RSS is the peak for the
whole process in MiB.

| Drawing | Send | First link | Exchange median (range) | Linked draw median (range) | Peak RSS |
| --- | --- | ---: | ---: | ---: | ---: |
| Small | Raw | 1.505 | 0.215 (0.207–0.225) | 0.241 (0.232–0.249) | 10.3 |
| Small | Rebuild | 2.966 | 3.244 (3.154–3.351) | 3.269 (3.183–3.377) | 10.6 |
| Small | Mirror | 2.763 | 0.252 (0.241–1.574) | 0.275 (0.264–1.604) | 10.4 |
| Lines | Raw | 126.637 | 10.786 (10.336–10.838) | 10.815 (10.365–10.865) | 22.1 |
| Lines | Rebuild | 249.875 | 264.885 (258.008–279.110) | 264.916 (258.047–279.145) | 26.5 |
| Lines | Mirror | 269.945 | 10.435 (10.324–149.015) | 10.469 (10.354–149.063) | 25.9 |
| Dots | Raw | 18.269 | 4.194 (4.190–4.272) | 4.367 (4.351–4.470) | 12.7 |
| Dots | Rebuild | 35.679 | 41.700 (39.873–42.386) | 41.879 (40.074–42.561) | 13.8 |
| Dots | Mirror | 35.089 | 4.728 (4.721–22.000) | 4.910 (4.892–22.211) | 14.2 |

All nine processes completed. For the lines, both filters reduced the final
two-way transfer from 517,202 to 492,608 bytes. The mirror kept the median
linked draw near the raw result while avoiding roughly 254 ms per draw
compared with rebuilding. Its 270 ms first link and 149 ms slowest linked
draw could still interrupt drawing. The initial exchange prepares both
snapshots before receiving either one, so the outgoing copies still need
the other artist's initial work on the next send. The timer records a range
and does not identify which sample was slowest.

## Decision for the local demo

Prefer the mirror for these two trusted pages if occasional stalls on large
drawings are acceptable. Keep each mirror private to its artist and opening.
On a send failure, pause and preserve the local edit. Require a new link
action to retry with fresh scratch. The test exercises rejection before
delivery, without simulating a failure between the two receives.

The evidence depends on this ymo version collecting deleted binary items in
an untracked array. State vectors only check clocks. Before offering a stronger
privacy guarantee, verify that every deleted live-document range maps to
content-free blocks in the mirror. The ymo helpers
`create_delete_set_from_store` and `get_item` expose those ranges and blocks.
That extra runtime check was not benchmarked here. These measurements do not
cover native input latency, retained memory over long sessions, concurrent
writers outside the fixed pair, missing dependencies or erasure of data that
has already been shared.
