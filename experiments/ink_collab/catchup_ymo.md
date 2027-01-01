# Recovering a missing ymo baseline

Run `experiments/ink_collab/catchup_ymo.sh` with Mojo on PATH or set
`MOJO` to the compiler and `YMO_ROOT` to the checkout containing `ymo/`.
This in-memory companion to [the Yjs trial](catchup.md) uses Duet's
`_advance`, real `Strokes` history and 1,024-point binary marks. The
artist undoes the final private stroke, so its clock differs from the
Yjs fixture. Only the live Undo history should retain its geometry.

## What counts as caught up

Keep the complete sender vector and integrated deletion ranges for one
immutable generation. Deriving them from the candidate delta would miss
an omitted writer. Apply the receiver's current state and the candidate
to a scratch document. Require empty pending queues, insertion clocks at
least as high as each sender clock, and deletion ranges covering every
sender deletion. Extra local operations and deletions are valid.

The trial tests a real prefix, a forgotten prefix, an independent writer
whose absence leaves no pending work, and an older full update with the
right clocks but a missing Undo. Each rejection must preserve the live
revision and encoded state. After validation the original update merges
into the live document so the artist can still undo their own mark.
A full retry uses the checked mirror and can exceed 65,536 bytes.

## Observed on macOS

The raw, checked and incremental updates measured 98,412, 73,818
and 49,209 bytes. As in Yjs, applying the last update without its
prefix returned normally and displayed no marks. Three pending blocks
and one pending deletion client remained.

Omitting an independent writer was harder to see. The incomplete
49,220-byte update displayed two marks with **no pending work**.
The sender’s target clocks caught it. A 73,832-byte retry restored the
third mark alongside the peer’s own drawing. Undo then removed only
that peer’s mark. When the clocks matched but a deletion was missing,
the old complete update failed validation and six bytes fixed it.

This assumes trusted, unique writer identities within one room, an
authoritative generation and a stable receiver during the check. It
doesn't authenticate metadata, detect conflicting reuse of an ID, bound
scratch memory, roll back a failed live merge or transport oversized
updates. It adds no work to Duet's synchronous in-process exchange.
