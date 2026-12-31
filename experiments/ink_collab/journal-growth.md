# Ink session growth

At 512 connected edits the current two-copy snapshot was 7,318 bytes.
SQLite held 2,260,992 bytes. The median of the last 16 synchronous saves
took about 18 ms, already longer than a 60 Hz frame. Repeated validation of
the growing history was the largest measured cost. This warrants bounding
retained history before sustained editing. For short demos the existing
adapter keeps recovery and stale-writer checks simple.

## Measurements

Run `bash experiments/ink_collab/journal_growth.sh` with Mojo activated,
a C11 compiler, SQLite and Python 3. Set `YMO_ROOT` if needed. Each count
uses a fresh temporary directory, the actual moth SVG and `Persistence`.
First connect and save, then cycle through A left, B right, A right and
B left. Each press toggles a fill and commits one row. The initial link adds
one row beyond the stated edit count. The original writer stays open.

| Edits | Live SQLite bytes | All snapshot bytes | Latest bytes | Total save ms | Last 16 median ms | Reopen ms |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 16 | 28,672 | 3,938 | 350 | 13 | 0.81 | 3.75 |
| 64 | 69,632 | 36,113 | 976 | 62 | 1.08 | 3.75 |
| 128 | 184,320 | 125,617 | 1,808 | 189 | 2.13 | 6.47 |
| 256 | 684,032 | 464,486 | 3,478 | 636 | 4.89 | 9.04 |
| 512 | 2,260,992 | 1,848,294 | 7,318 | 3,788 | 17.81 | 20.57 |

The table uses the second of two runs on an Apple M4, macOS, Mojo 1.1.0
`-O1`, ymo `6e3be01`, and the same C flags as the native window. Byte
counts agreed across runs. At 512 edits the first run measured 17.66 ms
per recent save and 23.40 ms per reopen. Both runs used a shared machine.
Save times include snapshot encoding, database access and readback. They
exclude the initial link, dispatch, rendering and measurements. Reopen
times are medians of five fresh adapters in the same warm process.

Read-only SQL checked payload lengths and row counts. Allocated page bytes
matched the file length with zero free pages. The separate 6,835-byte SVG,
identity file and temporary rollback writes are excluded. These numbers
measure retained data and elapsed time, with no physical disk I/O counter.
All 50 reopens matched both artists' wing colors, item versions, state
vectors, common versions, connection and request counters, with the expected
generation increment. This connected workload omits conflict resolution,
offline branches, undo and a cold process launch.

## Why the cost grows

From 256 to 512 edits the latest snapshot grew 2.10× and total payload
grew 3.98×. Both replicas retain CRDT history even when colors repeat.
Each changed save appends another full snapshot. In `persistence.mojo`,
`save` checks the old prefix and then reads the new prefix after commit.
In ymo's `native/journal.c`, `ymo_append` also checks the old log under
the write lock. Each prefix pass reads and verifies every preceding row.
At 512 edits a standalone warm prefix check took 6.07 ms versus 0.49 ms to
encode the snapshot, both medians of five. These independent timings
explain the trend without precisely attributing individual save calls.
Restore also runs a full audit and a prefix check before returning.

A useful first experiment is an explicit copy of a verified revision into
a **new** session with one full snapshot. Preserve both sets of CRDT IDs,
offline alternatives, request counters and the base SVG. Reopen and compare
before adopting the copy. The source can still advance independently.
Never prune the existing log or bypass its history checks. Automatic
rotation would need writer coordination, a crash-safe handoff and stale
writer rejection. A copy retains the latest snapshot's own growth and
potentially deleted data. It provides no secure erasure.
