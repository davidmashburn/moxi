# Repeated paints and permanent withdrawal on one wing

[This register](register.mojo) extends the [four-slot trial](withdrawal.md).
Each artist can paint repeatedly and withdraw their own paints in reverse
order. Undoing a resolution preserves another artist's concurrent or later
overwrite. The price is permanent history and a growing list of writers in
each paint. This experiment leaves the editor and window unchanged.

## How a paint covers earlier versions

A ymo map stores one immutable key per paint, such as `7/12` for writer 7's
twelfth paint. Its value contains the decimal RGB followed by the highest
paint index observed for each known writer, in the same ID format. Missing
writers have maximum zero. Undo inserts a separate `withdraw/7/12` marker.
It never consumes a paint index. The wire format here favors inspection.

A writer has one ordered stream and always sees its own past. Seeing its
twelfth paint therefore implies knowledge of the previous eleven. For each
new paint, the writer takes the maximum of the paint IDs already present
and all maxima they carry, including those on withdrawn paints. This passes
knowledge along when a reader gets a descendant before its ancestors.

To display the wing, ignore withdrawn paints. For each writer, take the
largest remaining paint index and compare it with the maximum for that
writer carried by **any remaining paint**. Show it only if it exceeds that
maximum. Every lower index from the writer is already covered by its own
successor. Withdrawn records convey knowledge to future writes but exert
no direct suppression on the current display. Equal RGBs can have distinct
identities. `visible()` sorts their IDs lexicographically for comparison.

This projection is a function of the records present. With unique writers
and immutable keys, receiving the same records gives the same result
regardless of delivery order. This argument assumes eventual delivery of
all required ymo updates. A partial view can temporarily differ from a peer's.

## Cases exercised

- A resolver saw two originals, one the second of two identical teal paints.
  The coral painter saw either those originals or just the resolution. The
  resolver withdrew before learning of coral. Both histories settled on
  coral alone. All 120 orders of five packets per history passed with each
  packet delivered twice and a fresh reader loaded from every merged update.
  The two full updates took 193 and 197 bytes respectively.
- Withdrawing an already hidden local paint returned true and changed no
  visible color. Withdrawing coral too then exposed the first teal and the
  other artist's original. Without the hidden withdrawal the second teal
  would have returned. Undo reports a recorded withdrawal, even when hidden.
- Repeated equal paints, multiple withdrawals, an empty history and a new
  paint after undo preserved increasing IDs. Reader imports did not grant
  undo over the author's work.
- One chain started with twelve paints by A. B saw A, C saw only B's new
  packet, and D received C's withdrawal before C's paint. Once both arrived
  D saw an empty wing. D painted before receiving A or B, and neither
  ancestor appeared when delivered. A fifth independent writer survived
  alongside D. Withdrawing D revealed B alongside the independent writer,
  despite both having the same RGB. Withdrawing B exposed A's twelfth paint.

## Cost in encoded ymo V1 bytes

One writer repeatedly painted the same teal. The diff is the final paint
against the state vector just before it. The final column repeats each
history and withdraws all its paints, leaving no visible color.

| Paints | Full update | Last diff | Full after all withdrawals |
| ---: | ---: | ---: | ---: |
| 1 | 31 | 31 | 59 |
| 10 | 302 | 36 | 583 |
| 50 | 1,582 | 37 | 3,023 |
| 100 | 3,183 | 38 | 6,076 |

With one fresh writer per paint, each importing the previous full update,
10 paints took 473 bytes with a 68-byte final diff. At 50 paints the
figures were 7,237 and 269 bytes. Sparse maxima save space when writers
repeat. In this second workload every new paint knows all preceding writers,
so the total number of dependency entries grows quadratically.

## Boundaries and reproduction

Each opening needs a fresh actor ID, with one trusted writer per ID. Local
undo belongs to that opening. There is no redo, stable author recovery,
authorization of incoming records, safe history pruning or integration with
the current document schema. Paint and projection scan retained history.
The measurements exclude timing, memory, transport and state-vector costs.
Tests cover specific histories and reorderings, without establishing
correctness for arbitrary partial histories or hostile updates.

From the Moxi root with Mojo active and ymo beside Moxi, run

```sh
mojo run -j 1 -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/register.mojo
```

The trial passed on macOS arm64 with Mojo 1.1.0 (8189361e) and ymo
`6e3be01`.

## Independent Yjs reader

Run `experiments/ink_collab/register_oracle.sh` from the same environment
with Node and Yjs 13.6.33 available through `NODE_PATH` or the npm cache.
The script uses offline installation in a temporary directory and removes
the fixtures, binary and temporary dependencies on exit.

The [JavaScript reader](register_oracle.cjs) expanded each sparse prefix
into individual IDs. Both merge orders and repeated packets agreed on the
visible IDs and colors. Each key's writer matched the underlying Yjs client.
Withdrawing the second teal exposed the first teal beside the other artist's
violet. A new JS coral paint covered both writers. [Mojo](register_oracle.mojo)
received that paint alone, inherited all three writer maxima in its next
paint, then withdrew only its own paint. Live and fresh Yjs readers both
saw coral after replay. The offline round trip passed with trusted fixtures.
Matching writer IDs checks the encoding and does not authenticate senders.

## Checking against explicit histories

[The schedule test](register_stress.mojo) assigns a bit to each paint in a
separate event history. Each new paint records the exact set of paints the
writer has observed. The reference display subtracts the union of all live
paints’ observed sets from the live paints. It never reads the sparse
maxima. Over 32 seeded runs of 54 steps, three artists painted, withdrew or
merged earlier snapshots twice. The models agreed on IDs, colors and local
undo outcomes after each action, reverse delivery to a late reader, merge
back into the writers and another fresh load. The largest full update was
1,145 bytes. This exercise uses complete snapshots. The partial chains
above cover a different question about missing ancestors.

```sh
mojo run -j 1 -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/register_stress.mojo
```
