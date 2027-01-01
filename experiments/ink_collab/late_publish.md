# Undo while a color send is waiting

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

## Boundary for a delayed sender

Carry the opening, room identities, member, sharing generation, policy
revision and saved private head with the prepared frame. On the owning
event loop, authorize again, compare the entire intent and call
`Persistence.check_current()` just before append. Discard stale bytes.
Prepare a fresh frame only if sharing still permits it.

The private check and public append use separate databases. Another
process can still write between them. This trial assumes serialized use
by one artist and covers a competing save **before** that check. It
doesn't test simultaneous commits, duplicate completion of an unchanged
job or revocation after append. Neither filtering nor Undo erases a
prior publication. Writer IDs, clocks and deletion ranges remain visible.
