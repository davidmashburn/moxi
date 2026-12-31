# Checking a same-room two-wing update before publication

`visible_update(source)` in [visible_update.mojo](visible_update.mojo)
returns a full ymo V1 payload or raises. The caller must frame exactly those
bytes, enforce its existing size limit, and stop on errors. Never retry with
the source's raw update. This standalone trial leaves the sender unchanged.

The source must be a complete, trusted `ink.fills` map. Inspect integrated
items even when deleted, because an unexpected key name can survive GC.
Check retained integer RGBs, continuous clocks from zero and the absence
of pending inserts and deletes. Import into a fresh GC-enabled replica
whose writer is unused. Compare the state vector and each wing's value
and winning version, including tombstones. Finally decode the outgoing
bytes. Accept only deleted markers and single live values at exactly the
winning clocks. Verify the client ranges and source deletion ranges.

This protects one outgoing payload. Room metadata, names, writer IDs,
activity counts, predecessor links and deleted clock ranges remain visible.
Any earlier publications and recipients' retained data remain intact.
Undo can make an older RGB current again. This is a guard around trusted
ymo encoding, not an input validator for arbitrary remote bytes. It uses
ymo internals for retained blocks, pending dependencies and typed values.

## Results

`experiments/ink_collab/visible_update.sh` passed with Moxi `0a78427c`
and ymo `6e3be01`. Use Mojo on PATH or set `MOJO`, with ymo at `../ymo`
or set `YMO_ROOT`. The test covered empty state, black, white, repeated
Undo, equal-RGB replacement, peer Undo and concurrent edits in both ID
orders. It refused an extra live or deleted key, invalid retained values,
pending insert and delete diffs, and accepted the completed histories when
their missing predecessors arrived. The outgoing-byte check rejected a raw
retained RGB, older prefix, truncated update, missing predecessor and omitted
delete set.

Median of five warm calls per path, alternating which ran first on a shared
Mac, one Mojo build job at `-O1`. These are full V1 payloads before Pair
framing, disk, transport, UI processing or rendering.

| Alternating paints | Raw → checked bytes | Raw → checked ms | Live / deleted clocks |
| ---: | ---: | ---: | ---: |
| 2 | 62 → 62 | 0.003 → 0.028 | 2 / 0 |
| 64 | 690 → 566 | 0.030 → 0.193 | 2 / 62 |
| 512 | 6,002 → 4,536 | 0.393 → 2.243 | 2 / 510 |
| 7,286 | 65,506 → 65,506 | 29.888 → 133.947 | 2 / 7,284 |

The first three cases use local edits with retained Undo history. The last
imports the exact alternating batch generator from `room_limit.mojo`. Its
deleted values were already collected, so the many predecessor links and
tombstones dominate. This result says little about 7,286 local Undo steps.

At that size, synchronous filtering on every paint can stall interaction.
For a native trial, coalesce pending sends outside the input loop, recheck
the current sharing grant and revision before appending, and keep the
existing 64 KiB frame check. Filtering alone does not extend room life
reliably. These measurements establish neither a latency bound nor the cost
of an asynchronous implementation.
