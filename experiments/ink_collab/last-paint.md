# Last paint in one peer window

Offer **Repaint my last color** when a peer update replaces a remembered
local paint with a visibly different color. The same change can result
from two offline edits or a peer painting over a color they already saw.
The receiving window cannot distinguish those histories from this
observation. Repainting makes a new local edit through `Editor.paint`.
It leaves the peer free to edit again.

[LastPaint](last_paint.mojo) belongs to one editor for one opening. It
retains one local RGB and version per wing outside the shared document.

- After a successful human paint or confirmed suggestion, call
  `observe_local(editor, wing)`. This replaces earlier memory and clears
  any offer for that wing. Previews and declined suggestions do not count.
- After each accepted peer snapshot call `observe_remote(editor)`. An
  unchanged winning version, including a duplicate packet, leaves the
  offer alone. A new version with the same RGB consumes the memory
  silently. A visible return to default gold can trigger an offer.
- Display `color(wing)` only when `available(wing)` is true. Capture the
  current `revision` with the displayed offers. A change to either offer
  requires refreshing that revision. Unrelated edits that leave both
  offers unchanged do not invalidate it.
- Pass the displayed revision to `reapply` on explicit confirmation. It
  checks the exact replacement version again, even if its RGB changed
  away and back. A successful repaint becomes the new remembered paint.
  Any subsequent winner change expires an outstanding offer permanently.
- Call `forget(wing)` on dismissal or for each wing whose version changed
  during local undo. Compare versions around undo because it can skip
  shadowed history. Undo never seeds a new offer. Reopening starts empty.

The [headless checks](last_paint_test.mojo) passed with real Editor writes
and Pair frames, including both overwrite histories, a confirmed suggestion,
duplicate and delayed packets, a stale click before the observer ran, and
undo after repainting a deleted winner. The trial assumes serialized trusted
local callbacks. It does not persist offers or detect edits still in flight.

```sh
mojo run -j 1 -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/last_paint_test.mojo
```
