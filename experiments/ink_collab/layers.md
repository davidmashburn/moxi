# Concurrent layer moves

**A converged parent map can still contain a cycle.** One artist put group
A inside B while offline. Another put B inside A. Each move worked on its
own. After exchanging real ymo updates, both parent requests survived. A
renderer that simply starts at the root would lose both groups.

For this four-group trial, display A inside B and put B at the root. Keep
B's request to move inside A in the shared map. If the first artist moves
A back to the root, B appears inside A without a new edit from the second
artist. This can move a group unexpectedly. A shared editor would need to
show which request is waiting and let the artist cancel it.

## Projection rules

Each stable group ID has one parent key, initially absent, which means
root. A separate deletion marker hides a group even if someone concurrently
moves it. Its live children fall back to the root. Their requests survive.

Start with every live group at the root. Consider parent requests in
ascending child ID order, A through D. Follow the proposed parent's
accepted ancestors. If that walk reaches the child, or the parent is
missing or hidden, leave the child at root. Otherwise install the edge.
Enumerate siblings by ascending ID, including groups placed at the root
as a fallback. This ordering gives A priority over B regardless of
delivery order or author. It is a fixture choice with no artistic meaning.

Every accepted edge preserves acyclicity. A child has one parent slot,
so it cannot appear under two parents. Projection never writes repairs
back to ymo.

## Checks

Run from the Moxi root in the Mojo environment with ymo in a sibling
checkout.

```sh
mojo run -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/layers.mojo
```

The run passed on macOS arm64 with Mojo 1.1.0 and ymo `6e3be01`.

- Three peers merged in different orders. C's independent move inside D
  survived. The root children were B then D. Replayed updates and reading
  the projection left the result intact. Moving A to root exposed B's
  retained request even after stale packets arrived again.
- Deleting B raced a move of B inside D. Both replicas hid B, showed A
  at root, and retained the underlying requests.
- A separate exhaustive check walked the projected tree from the root for
  all 1,296 combinations of four slots, each hidden, at root, or pointing
  to one of four groups. Every live group was reached exactly once. This
  enumerates projection inputs, not all replication histories.

This is a bounded view over ymo map winners. It does not implement a
general tree CRDT. Competing moves of the same child still share one
key and can lose an alternative. Dynamic IDs, artist-controlled stacking
order, restoration, undo, transforms and UI integration remain untested.
