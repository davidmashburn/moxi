# What does “Apply both” promise?

**Keep independent wing keys.** Offer one approval for a coordinated
palette and describe it as one local edit. Either wing can change when
edits merge. A paired preview could say “Apply both wings together here.
Another artist’s changes may replace either color.” Show which colors
survived after receiving changes. A single Undo may affect only one wing.

For independent suggestions, let the artist choose one wing. For a
coordinated palette, show the resulting partial preview and get fresh
approval before applying a subset. Check both observed versions again
before acting and validate both RGBs before writing. These checks catch
changes already received. They cannot exclude a peer's unseen edit.
Today's [Editor](session.mojo) uses “paired” for a two-wing **read** with a
single-wing write. This trial tests a proposed two-wing write separately.

A single map value makes sense only when a whole palette is the intended
unit of replacement. Even a one-wing edit then republishes the other color
from the artist's local view. Concurrent changes to different wings can
silently displace one another. If preserving a match is essential, show
whole competing palettes for explicit resolution. That workflow remains
untested here.

## Measured outcomes

[The trial](palette_tx.mojo) creates a gold/gold seed with writer 5.
A (11) applies coral/iris, B (22) paints the right wing teal. The disjoint
case gives A only the left coral paint. In the later case B receives A's
palette first. Reversed IDs swap the writers in the concurrent palette
case. The two representations use either two map keys in one ymo
`transact` or one map key containing an immutable two-number Any array.

Each cell reads **left then right**. G is gold `#E69D23`, C coral
`#EF645D`, I iris `#8657CD` and T teal `#168A88`. The arrows show the
merged drawing, then the drawing after each artist's local Undo, delivered
to all readers before the next Undo. Byte counts measure the two returned
V1 transaction updates, excluding the seed, framing and undo traffic.

| Scenario | Storage | A undoes first | B undoes first | Bytes A / B |
| --- | --- | --- | --- | ---: |
| Concurrent | Wing keys | CT → GT → GG | CT → CG → GG | 27 / 18 |
| Concurrent | Pair | GT → GT → GG | GT → GG → GG | 25 / 25 |
| Disjoint | Wing keys | CT → GT → GG | CT → CG → GG | 18 / 18 |
| Disjoint | Pair | GT → GT → GG | GT → GG → GG | 25 / 25 |
| Later | Wing keys | CT → GT → GI | CT → CI → GI | 27 / 18 |
| Later | Pair | CT → CT → CI | CT → CI → CI | 25 / 25 |
| Reversed IDs | Wing keys | CI → GG → GG | CI → CI → GG | 27 / 18 |
| Reversed IDs | Pair | CI → GG → GG | CI → CI → GG | 25 / 25 |

Two counterexamples matter for the interface. First, CT in the concurrent
wing-key case was never approved as a palette by either artist. In the
same race with reversed IDs both of A's colors survive. Neither outcome
identifies who clicked last. Second, **both artists pressing Undo can
leave earlier paint visible**. In the later case B restores iris as a new
item by writer 22 at clock 1. A's history cannot remove that item. With
a pair, the restored item includes coral too.

## Reproduce

Run `bash experiments/ink_collab/palette_tx.sh` from Moxi with Mojo active
and ymo adjacent, or set `MOJO` and `YMO_ROOT`. Tested with ymo
`6e3be01`, assertions enabled, one compiler job and `-O1`.

Both representations gave a single local undo step before conflicting
edits. A third reader received B's update twice before A's and the seed,
then A's again. It converged without importing their undo histories.
It received duplicate full updates after each undo and replayed old
deltas at the end. The test checks visible colors throughout and inspects
the restored item's writer and clock in the later case. Separately, a
transaction callback that raised after painting only the left wing left
coral/gold visible. Grouping does not guarantee rollback on failure.

These are deterministic local fixtures with fixed writers, trusted
values and no restart, UI, transport service or simultaneous undos.
Sizes depend on the IDs, keys, values and prior history. The test does
not establish an ordering law for every ymo history.
