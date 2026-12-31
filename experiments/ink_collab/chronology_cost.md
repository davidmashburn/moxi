# One undo manager per run of paints

**Use a move as a boundary between paint histories in the next trial.**
A run of paints can share a ymo manager while keeping one Undo per
effective paint. A single manager spanning a move could undo an older
paint first. One manager per paint preserved order but cost more in the
512-paint test with a move every 16 paints.

Run `bash experiments/ink_collab/chronology_cost.sh` with the same setup
as [chronology.sh](chronology.md) and Python 3. The trial reuses the
Studio fixture and the paint origins, geometry history, fresh-reader and
editable block comparisons from [Timeline](chronology.mojo).

## What makes the ordering work

Paint right teal, move the stroke, paint left violet, then paint right
violet. Undo that last paint. A peer sees the drawing and repaints left
the same violet. Deliver the peer update twice. The peer now owns the
left version. Undo again.

- The shared manager skipped the shadowed paint and removed right teal.
  The stroke was still moved.
- The other two policies reversed the move first, then right teal on the
  next click. Redo restored teal, the move, then right violet. The peer’s
  exact left version survived.

Capture timeout is zero. Each paint still records its own action. A run
reuses the manager at the top of the local timeline until a move separates
it from the next paint. Peers never enter that timeline. Reusing a manager
requires two changes to the [original trial](chronology.mojo).

1. Check whether the opposite stack **grew**. It can already contain a
   Redo when Undo skips every remaining paint in the run. A skipped
   transaction may leave a redundant timeline entry. The next step drains
   empty entries before reporting success.
2. On a new local branch, clear abandoned Redos on the corresponding
   managers, even if only Studio changed. A peer update leaves them intact.
   The second test branches after a partial Undo with a move, then with a
   replacement paint. A later peer overwrite blocks one Redo while the
   other path’s replacement still replays in one click.

## Measurements

Median milliseconds for each complete phase over three fresh trials on
a shared Apple M4. One-minute load was 10.85 at start and 11.26 at end.
The three policies rotated order within each size. The write phase includes
alternating fills on two paths and a pressure-stroke move between runs of
16 paints. Undo and Redo each cover 16 paints and one move. The branch
phase checks both colors, undoes four actions, paints left and tries Redo.
Counts are measured **after** that extra paint and omit the common unused
default manager. The test checks the actual ymo slot count.

| Paints | Policy | Named managers | Writes | 17 Undos | 17 Redos | Branch |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 32 | Shared | 1 | 1.34 | 1.32 | 1.97 | 0.85 |
| 32 | Per paint | 33 | 1.53 | 1.35 | 1.59 | 0.80 |
| 32 | Per run | 2 | 1.38 | 1.31 | 1.41 | 0.53 |
| 128 | Shared | 1 | 14.74 | 5.24 | 6.63 | 2.59 |
| 128 | Per paint | 129 | 13.61 | 3.02 | 4.18 | 2.20 |
| 128 | Per run | 8 | 10.79 | 3.27 | 3.10 | 1.24 |
| 512 | Shared | 1 | 362.53 | 42.53 | 43.38 | 13.24 |
| 512 | Per paint | 513 | 321.35 | 30.42 | 28.50 | 13.42 |
| 512 | Per run | 32 | 255.78 | 19.09 | 22.98 | 6.32 |

## Growth and limits

At 512 paints **with a move between every pair**, the run policy retained
512 managers and took 329.63 ms to write. **Without any moves**, its one
manager took 335.40 ms to write and 39.71 ms for 17 paint Undos. The two
extremes involve different amounts of geometry work. Neither puts a bound
on history cost. In ymo’s `ymo/doc.mojo`, `_finish_managers` visits the
managers on each transaction and `_refresh_undo_retention` walks the active
history and combines claims from other managers. Fewer managers alone
cannot eliminate that work. This test does not profile its exact share.

Keep a bounded local undo horizon in mind before shipping. Dropping a
timeline entry alone cannot release a manager’s retained data. Test
reclaiming old histories with overlapping claims and define what users
can still redo at the boundary. These measurements cover in-memory edits
with assertions at Mojo `-O1 -j 1` and nice 15. They exclude compilation,
initial fixture construction, display projection, storage and rendering.
Counts measure manager slots, not heap bytes. The limited histories and
three runs support a design trial, not a latency guarantee.
