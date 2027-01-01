# Undo and retries while a color send is waiting

Run `experiments/ink_collab/late_publish.sh` with Mojo and the sibling ymo
checkout. The script builds in a temporary directory and removes the rooms
and private journals on exit. It exercises a possible delayed sender. Live
currently publishes synchronously.

The staged Mailbox counts send requests instead of immediately encoding
and appending. After each requested send, the harness checks the grant and
the private save, runs `visible_update`, and holds the complete Pair frame.
The peer never publishes. Completing a send passes those exact bytes to
Mailbox's original SQLite append and readback code. The delay is a choice
of event order on one thread.

## What the SQLite journals showed

The artist shares a blank page, paints teal, then undoes it before the
teal frame leaves. Both completions check current sharing permission.
Undo advances the private journal by one revision while leaving the ymo
state vector and grant unchanged. Reopening the private save must show gold.

| Check before append | Peer after the old completion | Journal after sending the fresh Undo frame |
| --- | --- | --- |
| Active grant only | Teal | Three entries. Entry 2 still contains teal |
| Active grant, original scope and private revision | Gold | Two entries. Entry 2 contains one tombstone and no RGB |

Both peers finish on gold in their respective runs. The harness decodes
the SQLite entries directly because the final canvas cannot reveal the
earlier disclosure. A second schedule requires Pause, revocation, renewed
consent and a newer completed edit to invalidate held work. A competing
opening also saves while the first window's cached intent still matches.
Only checking the private journal on disk catches that change.

## Losing the acknowledgment

The retry schedules drop the caller’s acknowledgment **after** Mailbox
has verified its own append. Deliver the same completed teal frame twice.
The opening, grant, policy, generation and private save all still match.
Mailbox creates a fresh request at its current head plus one on each call.
Its locked append guards the base supplied by the caller. It has no way to
recognize two completions of the same earlier job.

The regression starts with a blank row and requires these public heads.

| Completion check | Left paint | Retry | New right paint |
| --- | ---: | ---: | ---: |
| Scope and private revision | 2 | 3 | 4 |
| Also require the public head captured at preparation | 2 | 2 | 3 |

The test compares the original and latest frame bytes at retry, then
checks both wing colors and winning item versions in a fresh public
restore and on the continuing peer. The extra row is observable even
when applying the same ymo update twice leaves the drawing unchanged.

What if the mailbox itself missed the commit? Substitute its pre-append
state after the real SQLite write. Both completion policies then reach
Mailbox’s on-disk head check, which must refuse the stale writer. This
models a stale in-memory view without injecting a crash or racing the
locked append.

The earlier grant-only control also leaves a pending Undo prepared at
head 1 while the old paint advances the mailbox to 2. Reject that pending
frame under the two-head rule. Recheck permission and prepare the current
Undo snapshot at head 2 so the peer still receives the correction. A
duplicate completion of an already delivered job needs no replacement.

## Boundary for a delayed sender

Carry the opening, room identities, member, sharing generation, policy
revision, saved private head and expected outgoing mailbox head with
the prepared frame. On the owning event loop, authorize again, compare
the entire intent and outgoing head, then call `Persistence.check_current()`
just before append. Keep Mailbox’s prefix check and locked append. A
changed head alone cannot establish which job succeeded. Reconcile the
current state before deciding whether a replacement is needed.

The private check and public append use separate databases. Another
process can still write between them. This trial assumes serialized use
by one artist and covers a competing save **before** that check. It
doesn't establish exactly-once delivery across restarts or cover simultaneous
commits or revocation after append. Neither filtering nor Undo erases a prior
publication. Writer IDs, clocks and deletion ranges remain visible.
