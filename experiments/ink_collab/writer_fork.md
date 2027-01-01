# One artist can have several writers

Run `experiments/ink_collab/writer_fork.sh` with Mojo on PATH or set
`MOJO` and `YMO_ROOT` as in [the catch-up trial](catchup_ymo.md).
Two offline openings restore the same saved teal stroke from writer 41.
Each appends different 1,024-point geometry. The trial compares every
visible mark byte for byte after duplicate deltas and full retries.

* Reusing 41 assigns both new strokes ID 41/1. Both sides accepted
  two-byte differences and passed the coverage check with no pending
  work. Even full retries left different geometry. Undo of stroke 20
  removed stroke 30 on the other side.
* Separate writers 51 and 61 retained both strokes. Each Undo removed
  only that opening's work, leaving the saved stroke.

Use a fresh writer namespace for each independently editable opening,
including restores and copied files. A state vector identifies occupied
clock ranges. It cannot compare the content occupying those ranges.
The first pair uses fixed IDs. A separate control let ymo choose an
automatic ID, then gave only the peer that same ID to force a collision.
Restoring before the first edit rotated the automatic ID and preserved
both strokes. Writing offline first occupied the same clock on both sides.
Repeated full updates left stroke 20 on one side and 10 on the other.
A later stroke 30 advanced the peer clock and caused rotation. The two
drawings still began differently.

Restore the available history before enabling edits. Use a fresh writer
for every independent opening. Automatic rotation can avoid a collision
visible at restore time. It cannot recover a fork after two writers used
the same item ID. This test measures no natural collision rate.

Duet's current two local pages use fixed writers 11 and 22. The trial
loads prior teal work into the first page through `Strokes.receive`.
The old stroke remained visible but outside this opening's local
Undo and Reflect. `Duet._suggest` requires the current writer and color.
For reflection across openings, keep an independently trusted mapping
from writer to artist and bind each proposal to the full source item ID.
Otherwise describe Reflect as limited to work drawn in this opening.
This trial adds no reopen UI or persistence.
