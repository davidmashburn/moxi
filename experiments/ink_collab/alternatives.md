# Can a late artist recover both colors?

**Yes, if the document carries both live versions.** With Ink's current
Replica, A painted teal and B painted violet while offline. A third artist
joining from the merged 65-byte update saw violet. The window can offer
teal because it sees both copies before they merge. A late reader of the
replica alone lacks that comparison. The [trial](alternatives.mojo) gave
the same reader both colors in a 74-byte update, even after another reload.

Keep the current map for the two-copy window. If late arrivals must review
concurrent alternatives, the observed-version model below preserves them
for one wing. Two issues block adopting it as written. Undo can revive
paints that another artist superseded, and old keys accumulate.

## What survives a merge

The control uses the real Replica and its single map key. In this concurrent
first-write case, client 2 won. This is deterministic Yjs map arbitration,
not a comparison of wall-clock timestamps.

The experimental map stores each paint under a fresh key made from the wing,
writer ID and next ymo clock. A paint deletes the live keys it observed and
adds its own RGB value in one ymo transaction. A resolution supplies the
exact keys that were shown for review. It writes a new version even when
keeping a displayed color. No peer needs the losing artist's private undo
history. Distinct, fresh writer IDs are required.

- A late reader loaded the merged update and reopened with a new client ID.
  A chose teal while the reopened artist painted coral. Both saw the old
  teal and violet. Neither saw the other new edit. The survivors were the
  new teal and coral. A subsequent paint that saw both replaced them both.
- Fresh peers replayed all 24 orders of the four transaction updates, each
  delivered twice. This includes a resolution arriving before the paints
  it removed. All had the same two live keys and colors.
- Two concurrent teal paints displayed one swatch backed by two versions.
  An action reviewing only the first teal left the other teal alive, even
  when it arrived before the action committed. Colors are sorted by RGB for
  comparison. The model makes no artistic choice of a preferred fill.

A review here is a human choice among observed versions. It is not approval
to apply a stale automated suggestion. The trial does not change Ink's
approval rules or connect this map to the window.

## Undo can reopen a settled choice

A fresh resolver imported teal and violet, then chose teal. This was its
only local transaction. A second artist painted coral. After both peers
merged, the resolver invoked ymo undo once.

| What the coral painter saw before painting | Before undo | After undo |
| --- | --- | --- |
| Both originals, concurrent with the resolution | Resolved teal and coral | Original teal, original violet and coral |
| Resolved teal, causally later paint | Coral alone | Original teal, original violet and coral |

The remote coral key survived both times. Undo restored both original
keys and removed the resolution key if still live. The resolver and
painter agreed with a late reader that applied the undo diff and replayed
the stale paint and resolution. A fresh reader loading only the post-undo
snapshot saw the same three choices.

The issue is visible even when the resolved teal had already disappeared.
ymo undoes the deletions of the original keys. Because coral used a fresh
key, there is no later write **on either original key** to block restoration.
The map no longer tells us that the concurrent painter also deleted those
keys. If undo should withdraw only the resolver's contribution, both cases
should leave just coral. A conservative first policy would refuse automatic
resolution undo when the live versions differ from the reviewed result.
That check alone cannot account for an edit still in flight. More precise
undo would need to track which paints each writer superseded, including
independent removals of the same version. The tests pin the observed
resurrection so a change in that behavior prompts review.

## How history grows

One writer alternated teal and violet on a single wing. Both documents used
ymo's per-paint undo manager. Each checkpoint had only one visible paint.
Full columns measure encoded Yjs v1 updates on the writer. Reload columns
measure a fresh peer's re-encoding after importing that update without the
writer's undo history. Diff columns measure a sender's update for a reader
one paint behind, excluding the state-vector request. All sizes are bytes.

| Paints | Map full | Choices full | Map reload | Choices reload | Map diff | Choices diff |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 34 | 38 | 34 | 38 | 34 | 38 |
| 10 | 87 | 339 | 42 | 294 | 18 | 42 |
| 50 | 287 | 1,699 | 42 | 1,454 | 18 | 43 |
| 100 | 537 | 3,399 | 42 | 2,904 | 18 | 43 |

Fresh keys leave distinct deleted entries. A reload still carried 2,904
bytes after 100 paints, about 69 times the single-key control. Shorter key
names could reduce bytes per entry. They would not bound the number of
entries. This run measures serialized size only. It does not establish
memory use, latency, safe compaction, general undo behavior, durable recovery or
behavior under untrusted input.

## Reproduce

From the Moxi root with Mojo active and ymo beside Moxi, run

```sh
mojo run -j 1 -O1 -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/alternatives.mojo
```

The checks passed on macOS arm64 with Mojo 1.1.0 (8189361e), Moxi
`201e790d` and ymo `6e3be01`. Reload here means encoding and importing
into a fresh document in memory.
