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
The explicit IDs here are deterministic fixtures. This trial doesn't test
allocation, automatic ID rotation or recovery of an already forked history.

Duet's current two local pages use fixed writers 11 and 22. The trial
loads prior teal work into the first page through `Strokes.receive`.
The old stroke remained visible but outside this opening's local
Undo and Reflect. `Duet._suggest` requires the current writer and color.
For reflection across openings, keep an independently trusted mapping
from writer to artist and bind each proposal to the full source item ID.
Otherwise describe Reflect as limited to work drawn in this opening.
This trial adds no reopen UI or persistence.
