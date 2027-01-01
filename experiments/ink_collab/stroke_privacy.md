# Sharing committed strokes in an existing drawing

This compares two ways to share strokes. [Duet now checks outgoing
copies](duet_wire.md) before sharing.

Run `experiments/ink_collab/stroke_privacy.sh` with Mojo and the sibling
ymo checkout. The test uses Yjs 13.6.33 via `NODE_PATH` or npm’s offline
cache with scripts disabled. It keeps the trial files in a temporary
directory. Full updates, including the private tap, are control fixtures.

Both artists start with the same base tap. Each appends offline. The first
artist also undoes a never-shared tap before reconnecting. One schedule
sends ordinary full updates. The other imports each full update into a
fresh, unused ymo client and re-encodes it after garbage collection. Both
keep the editors and their local undo managers intact. The trial repeats
with the writer IDs reversed.

The trial checks each exact native stroke frame, the order including
concurrent appends, state vectors, positions attached to a visible and
deleted item, late and duplicate delivery and a fresh reader. It locally
redoes and undoes the private tap without sharing in between, then shares
both artists’ public Undo and Redo operations. Yjs inspects raw V1 structs
before application and also loads each snapshot with receiver GC disabled.

## Result

On this fixture, the fresh GC import removed all deleted stroke payloads
from the outgoing snapshots while preserving the original protocol’s
behavior. Yjs 13.6.33 decoded 36 V1 snapshots. In both writer orders the
original offer contained coordinates 10, 20 and **99**, even though clock 2
was deleted. The filtered offer contained only 10 and 20. Both revealed
the same writer and deletion at clock 2.

| Full snapshot | Original bytes | GC bytes |
| --- | ---: | ---: |
| First offer | 152 | 112 |
| After merge | 199 | 159 |
| After both artists’ Undo and Redo | 301 | 181 |

The public strokes ended in order 10, 20, 30 for writer 41 first and
10, 30, 20 with IDs reversed. Filtering matched the original state vectors,
delete sets and position behavior across the tested schedules.

**An old position can still miss the restored stroke.** The anchor at the
start of stroke 20 resolved after its Undo and Redo to index 1 on its
author and 2 on a fresh ymo reader and in Yjs. With IDs reversed the indices
were 2 and 3. Both formats behaved this way. ymo’s local
`absolute_index` follows the Redo replacement by default. That link does
not travel in V1. Resolving without following replacements agreed across
the tested ymo replicas. For a review tied to a specific stroke, expire
the old target on deletion and bind a new one after Redo. A resolved
index alone cannot identify the intended stroke.

This trial covers trusted complete updates to one array. It leaves writer
IDs, clocks, origins and deletion ranges visible. It cannot retract prior
sends or hide a tap published while Redo makes it current. The test does
not audit a live sender, partially received updates or arbitrary payloads.
