# Two artists on one freehand layer

Run `experiments/ink_collab/marks.sh` from the checkout with Mojo on PATH and
ymo at `../ymo`, or set `MOJO` and `YMO_ROOT`. This is a headless experiment
with trusted, in-memory V1 updates. The two trials use separate documents.

* The control stores one default-layer `encode_archive` under a single map key.
  Both writers start with an empty drawing layer and change it while offline.
* `Strokes(client)` uses a ymo array. `append(mark)` adds one native
  `encode_mark` frame as a binary item on pen-up. Give each opening a unique
  client ID. Exchange full `update()` bytes with `receive(bytes)`. Route
  `undo()` and `redo()` to that artist's ymo manager, one step per mark.
* `project(freshBase^)` creates a new editable top layer and returns a Studio.
  Rebuild from the same local base each time and replace the displayed
  projection only on success. Draw in array order. Never use the projection's
  Studio history for shared Undo, as it includes the reconstruction itself.

The test swaps the red and blue artists between clients 41 and 72. After
both see the concurrent marks, 41 draws green over both. Ordering by author
would place green under 72. The test retries older snapshots, joins a third
reader, removes and restores each writer's marks, and compares native frames,
layer ownership and every 64 × 64 RGBA pixel at each checkpoint. A separate
point edit on each projected stroke must succeed and the locked line must
reject edits. Rendering uses Moxi Canvas, opaque `ink_quad` strips and round
discs. The center pixel must match the top stroke.

## Observed with ymo 6e3be01

Both client assignments passed all eight checkpoints on three replicas
(48 projections). Swapping client IDs changed the red channel of 138 pixels
where the strokes overlap. The later green stroke covered both in either
assignment. Undo and Redo restored the expected order, including when the
middle stroke was removed and restored with green still present.

| Full ymo update after concurrent merge | Visible strokes | Bytes |
| --- | ---: | ---: |
| One layer blob | 1 of 2, client 72 wins | 174 |
| Array of mark frames | 2 of 2, client 72 on top | 214 |

Each three-point frame is 88 bytes. The blob lost a stroke, so the sizes
compare different outcomes. They do not predict costs for longer sessions.

## Scope for a native trial

Keep the live preview local. Submit a finished, untransformed opaque stroke
in page coordinates. The portable archive frame stores RGBA and Float64 x, y
and width (`src/moxi_vector/archive.mojo`, lines 108–117 and 223–232).
Ink's group encoder uses that frame too. The separate single-stroke recovery
codec in `examples/mobile/vector-editor/ink_wire.mojo` includes a layer and
can narrow exact columns to Float32 or store a constant width once. This
trial exercises only the portable archive codec.
The fixed linear brush maps pressures ¼, ½ and ¾ to widths 6, 10 and 14.
The test recovers those pressures exactly. General brush settings, raw stylus
samples, timestamps and predictions are absent. A local point edit proves
Studio editability only. Replicating changes to an existing mark needs a
stable identity and a conflict policy.

This trial rebuilds the whole drawing and trusts its producers. It has no
room or base identity check, input budget, durable history, or authorization.
Full updates can contain undone strokes. The native renderer, OS input,
recovery and large drawings are untested.
