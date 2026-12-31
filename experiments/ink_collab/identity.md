# Recovering an erased path without painting its replacement

**Give each new path a private identity.** A copy and a recovered path
each get a fresh identity, even if the artist reuses a name or the geometry
is identical. Keep a reference to the source for inspection. Scope paint,
removal and proposal review to the private identity. Use the SVG ID only
to find the corresponding mark within one [bound drawing](binding.md).

## What the artist can recover

The [trial](identity.mojo) uses one cubic path called `wing` and a duplicate.
A erases the original offline, then creates a gold replacement with the
same SVG ID and geometry. B paints the original teal before seeing the
deletion. The SVG before erasure and the SVG after replacement are
**byte-identical**. An SVG by itself cannot establish which object survived.

After merging, the replacement and duplicate are gold. The old record is
hidden but still contains B's teal fill. To recover it, reopen the private
session, inspect the erased record and explicitly copy its current shape
and paint to a new path. The trial rejects the occupied name `wing`, then
uses `recovered-wing`. It reopens the exported SVG in Ink and checks the
three individual fills and every knot. These deliberately identical paths
overlap, so the recovered path can cover the replacement on screen.
The artist can move the recovered path independently. The trial tests
editable marks, not a recovery interface or a move gesture.

B's pending coral proposal still matched the erased path's last paint
version. Neither that path, the replacement nor the recovered path accepted
the proposal. The private update was byte-identical before and after these
attempts. A fresh proposal applied coral to the recovered path only, and
replaying it failed the version check. An additional peer that had seen
teal delivered violet paint for the original after recovery. Its update
changed the hidden record and left the entire recovered SVG unchanged.
The user would have to recover that later version separately.

## Representation and costs

Each private birth ID owns a public name, a path contour, a fill register,
an optional source ID and a permanent erasure flag in a ymo map. Erasure
hides the path without deleting its other fields. Concurrent paint can
therefore merge without resurrecting the object. A copy snapshots the
source geometry and color. There is no live link between fills. The
proposal stays local and records a target and the winning fill item's
client and clock. Projection reads only live records in a fixed order,
edits fills through Ink's Studio and exports public path IDs.

The test exchanged real ymo updates in both directions, delivered each
twice, and rebuilt the session in a fresh document. Measured full update
sizes were 346 bytes after copying, 539 after merging the deletion,
replacement and concurrent edit, and 745 after recovery. These counts
include the small synthetic geometry. Neither the private IDs nor the ymo
history are required to open the public SVG.

## Limits

- The trial assumes trusted, complete updates, four preallocated identities,
  a fixed display order and a single creator per identity. It does not
  allocate distributed IDs or transact creation across map fields. A
  conflicting live SVG name must be resolved before exporting. The renderer
  has no fallback that guesses identity from geometry, order or color.
- External replacement is an explicit erase and create operation here.
  If a collaborator silently substitutes an identical SVG outside the
  session, the private record cannot detect it. Import an unbound SVG
  as new objects or require an explicit reconciliation step.
- Retention preserves the latest winning fill and geometry of an erased
  object, not every historical edit. No compaction or permanent purge
  is tested. Erasure is unsuitable as a privacy guarantee. A retention
  policy would have to bound recovery and late-edit handling.
- Only simple filled paths in the binding subset were tested. Proposal
  validation uses ymo's internal map-item lookup for the paint version.
  A proposal reading more than paint would need additional dependencies.

From the repository root with the Mojo environment and sibling ymo checkout,
run

```sh
nice -n 15 mojo run -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/identity.mojo
```
