# Publish a fresh edition

An artist who wants to share a finished moth can start a **new room** with
the two saved upper-wing colors. The recipient can edit both wings. Earlier
paints, including undone colors that [ordinary sharing can expose](disclosure.md),
stay out of the initial update. This experiment adds no window control.

## What gets published

[The helper](edition.mojo) offers two entry points.

- `fresh_edition(source)` reads two committed RGBs from a replica. It writes
  both explicitly, even default gold, under one new ymo writer absent from
  the source history. It imports that update into an independent replica
  so the seed has no local undo step. This function creates no room.
- `publish_edition(room, svg, member, destination)` is the explicit publish
  action. It reopens that member's existing private session read-only,
  checks the trusted fixture and saved revision, creates an unused room
  and appends one seed to the new member outbox. It uses the last local
  save, which can include unshared work. It neither polls the old peer
  nor substitutes the author's earlier public snapshot. Pending reviews,
  previews, pins and undo stacks have no place in the seed.

Both windows start paused. The author recovers the seed on opening. The
guest initially sees the base moth and can choose **Receive** immediately,
even while the author is closed. Receive merges once and sends nothing.
Receive before painting to start from the published colors. **Share**
publishes the current document first and enables ongoing exchange. Future
sharing can expose edit history accumulated in this new room. The original
room and any updates already shared there remain available separately.

## Local check

With Mojo active, ymo beside Moxi, a C compiler and SQLite, run from the
Moxi root. Set `MOJO` or `YMO_ROOT` to override their locations.

```sh
bash experiments/ink_collab/edition.sh
```

[The test](edition_test.mojo) uses the moth fixture, two Live roles and real
SQLite mailboxes under a disposable parent. The original author paused
sharing, changed both wings, approved and undid coral, then pinned and
previewed a different suggestion. Coral was readable in the original live
update. Decoding the actual new outbox frame yielded a 68-byte ymo update
in this run. Writer IDs can vary in encoded length.

| Seed property | Observed |
| --- | --- |
| Visible fills | Gold left, iris right |
| Map content | Exactly two one-value RGB assignments in `ink.fills` |
| Versions | One fresh writer at clocks 0 and 1, no predecessors or deletions |
| New outboxes | One author frame, zero guest frames before guest Share |
| Original files | Private database and both sender databases byte-identical |

The test rejects the old room or any existing room as the destination,
a mismatched fixture and a missing private session. Delivering frames across
rooms fails in both directions before mutation. It also checks that neither
artist can undo the seed, each can undo their own subsequent paint, and
later edits to either room leave the other drawing independent.

## Boundaries

Use trusted local storage and a separate unused destination outside the
source and its private files. Keep the destination closed until publication
succeeds. Room creation and the first append are separate steps. An error
can leave a partial room. Use a fresh path for a retry. A concurrent source
save after the revision check belongs to a later snapshot.

The original fixture is copied verbatim. The new frame and journals still
identify the new route, member and writer. Routing checks prevent accidental
mix-ups between these rooms and provide no authentication, anonymity or
revocation. This test exercises the local host in one process. It does
not cover native UI, concurrent startup, crash recovery or untrusted files.
