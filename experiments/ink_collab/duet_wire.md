# What crosses a Duet link

Each artist has a private outgoing copy for the life of the window.
Duet checks that copy and sends a difference against the other page’s
current state vector. Both artists prepare their updates before either
receives. The live document keeps Undo and Redo. The outgoing document has no
Undo manager and advances from the live document's state-vector difference.
Only the sender sees that intermediate difference. Equal insertion clocks
still require this step because Undo can change only the deletion set.

Both sends must pass before either receive. Duet compares insertion clocks and
the complete deletion sets. For each deleted range it walks every covering
block in the outgoing copy, requiring a deleted item with no payload or text.
A preparation failure pauses the link, discards both copies and keeps the
local edit. An explicit Link retries with fresh copies. There is no fallback
to raw bytes. The two receives are sequential. A failure during the second
receive cannot roll back the first.

## Reproduce

Run `experiments/ink_collab/duet_wire.sh` from the repository root with Mojo
on PATH and ymo in `../ymo` (or set `MOJO` and `YMO_ROOT`). The script stages
Duet in a temporary directory, captures both sends before delivery, and adds
comparison branches only in that copy.

| Mode | What crosses the link |
| --- | --- |
| 0 | Original unfiltered full update |
| 1 | Full update rebuilt through a fresh reader for every send |
| 2 | Checked full update from a persistent outgoing copy |
| 3 | Duet’s checked difference against the receiving artist’s state vector |

Add `--yjs` for the independent Yjs 13.6.33 reader. It uses `NODE_PATH` or
the offline npm cache. The script writes all 160 frames as
`author-mode-index.bin` in a disposable directory. For each mode 3
difference, start from the other artist’s mode 2 frame in the same
exchange. This gives the receiver’s state before delivery. Compare
applying the difference once and twice to merging both full updates.
Combine `--yjs --cost` to run all checks in one build.

Each author undoes a tap and a 1,024-point stroke during Pause while both
artists make separate public additions. The test decodes all 20 sends per
mode and author. It compares visible item IDs, order and geometry after each
exchange, including duplicate delivery, relinking, peer Undo and Redo, two
deliberate restores, stale preview rejection and linked Undo of each restored
stroke. It also discards both outgoing copies before the last relink.

Two separate faults affect the second sender. One outgoing copy contains an
extra writer. Another has matching clocks and deletions but a clean tombstone
followed by a retained binary stroke in the same deleted range. Checking only
the first block would miss it. The trial requires zero deliveries, a pause
and cleared copies. For the retained stroke it also checks explicit retry and
subsequent Undo and Redo.

## Observed frames

All four paths passed for both writer orders on macOS. Each row gives
the same counts for either choice of author, across 20 frames per run. The two
sizes are the author's first offer after Pause and the author's subsequent
merged offer, each in bytes. Payload counts include both directions.

| Send path | First offer | Merged offer | Before deliberate Redo | All deleted payloads |
| --- | ---: | ---: | ---: | ---: |
| Raw full update | 24,750 | 24,797 | 9 | 30 |
| Full update through a fresh reader | 112 | 159 | 0 | 0 |
| Checked full update from the mirror | 112 | 159 | 0 | 0 |
| Checked difference from the mirror | 57 | 6 | 0 | 0 |

Mojo checked 160 frames. The traces agreed on visible item IDs, order and
geometry. All filtered modes retained the deletion clocks and sent zero
deleted payloads. The stale preview, equal-vector Undo, duplicate delivery,
scratch restart and both fault tests passed. A clean relink restored exchange
after the retained-item fault. Local Undo and Redo still worked.

Yjs 13.6.33 independently checked the 120 full sends, including raw deleted
payloads before receiver cleanup, visible order, IDs, geometry, clocks and
deletions. All 40 differences contained exactly the missing live strokes.
Applying each twice yielded the same drawing, IDs, deletion set and
clocks as merging the two full updates. No dependencies were pending.

## Measuring the cost

Run `experiments/ink_collab/duet_wire.sh --cost`. After the correctness checks,
each mode and fixture starts a separate process. The small drawing has eight
16-point strokes, the line drawing has ten 1,024-point strokes, and the dot
drawing has 1,000 taps.
Each artist starts with half the items inserted as one offline ymo batch.
The first artist then draws and undoes one extra stroke of the same size
through Duet. The test times the first link separately and keeps that artist's
Redo available while the other adds seven taps through Duet.

The exchange timer covers authorization, both outgoing encodes, optional filtering
and both receives. The outer timer also includes the draw action and local
append. Both report median, minimum and maximum in microseconds. The last
byte count is the sum of both outgoing frames. No packet copies are retained
for inspection in this mode. On macOS, `/usr/bin/time -l` reports peak resident
bytes for each whole process, including setup and final checks. That peak
cannot isolate transient filter memory. These are bounded headless measurements
on a shared machine, with no rendering, network or stress to a memory limit.
Offline batches also have fewer Undo entries than a page drawn
one gesture at a time.

### Observed cost with deletion validation on macOS

The comparison before switching Duet to mode 3 used Mojo `-O1 -j 1` with assertions. Times are in
milliseconds. Parentheses give the observed range of the seven linked taps.
The link column is one initial two-way exchange. RSS is the peak for the
whole process in MiB.

| Drawing | Send | First link | Exchange median (range) | Linked draw median (range) | Peak RSS |
| --- | --- | ---: | ---: | ---: | ---: |
| Small | Raw | 1.498 | 0.215 (0.205–0.225) | 0.242 (0.230–0.249) | 10.4 |
| Small | Rebuild | 2.738 | 3.023 (2.928–3.118) | 3.046 (2.957–3.141) | 10.6 |
| Small | Mirror | 2.599 | 0.244 (0.231–1.493) | 0.266 (0.254–1.520) | 10.5 |
| Small | Diff | 2.576 | 0.078 (0.075–1.329) | 0.099 (0.098–1.356) | 10.5 |
| Lines | Raw | 125.261 | 10.283 (10.275–10.304) | 10.311 (10.302–10.352) | 21.8 |
| Lines | Rebuild | 252.980 | 290.113 (285.762–308.873) | 290.152 (285.794–308.928) | 26.2 |
| Lines | Mirror | 370.916 | 11.116 (11.095–167.522) | 11.158 (11.125–167.580) | 25.9 |
| Lines | Diff | 262.199 | 0.089 (0.087–126.685) | 0.114 (0.112–126.743) | 24.7 |
| Dots | Raw | 15.747 | 4.014 (3.992–4.110) | 4.176 (4.158–4.282) | 12.9 |
| Dots | Rebuild | 33.912 | 37.839 (37.645–42.012) | 38.031 (37.812–42.170) | 13.9 |
| Dots | Mirror | 38.307 | 5.797 (4.851–24.000) | 6.118 (5.042–24.211) | 14.3 |
| Dots | Diff | 49.796 | 0.626 (0.598–27.434) | 0.854 (0.822–27.706) | 13.9 |

All twelve processes completed. On ten long strokes the final two-way
transfer was 517,202 bytes raw, 492,608 bytes with either full filter and
59 bytes with the checked difference. The latter cut median linked draw
time from 11.158 ms for the checked full mirror to 0.114 ms. It still took
262 ms to link and 127 ms for the slowest linked tap. Both outgoing copies
must still import the other artist's initial work on the next send. The
reported range does not identify which sample was slowest.

After switching Duet to mode 3, the same comparison again sent 59 bytes
for the last exchange on ten long strokes. The median linked tap took
0.137 ms against 9.884 ms with the checked full copy. The slowest took
139 ms and the initial link took 275 ms. This is a reason to send
differences for ongoing edits and to measure the first interaction
separately.

## Limits

The two artists are fixed, trusted writers. Mode 3 uses each actual peer's
current state vector, sampled before either receive. It still sends deletions
when clocks match. A different recipient or a restarted page needs its own
current vector. Never reuse an outgoing copy across openings. Clocks and
deletion sets cannot identify unrelated drawings with the same writers and
histories.

The full modes echo a previously shared stroke once on linked Undo because
each artist encodes before receiving the other's deletion. The difference
omitted that echo in this schedule. No update can erase what a peer already
saw. Clock and deletion metadata still cross the link.

This headless trial does not measure native input latency, retained memory over
long sessions, pages with many fragmented deletion ranges, missing dependencies
or writers beyond the fixed pair.
