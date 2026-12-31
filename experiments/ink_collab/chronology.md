# Which local change should Undo reverse?

Run `bash experiments/ink_collab/chronology.sh` with the same dependencies
as [the Studio trial](studio.md). The script stages the two modules named
`replica` separately. No drawing files or network connections are needed.

## Two controls

1. Move the pressure stroke. Import another artist’s violet fill using
   `Studio.recolor`. Undo removes violet and leaves the stroke moved.
   Undo the move too. Importing violet again now discards the move’s Redo.
   Studio treats every successful recolor as a chronological command.
2. Paint the right path teal, move the stroke, paint the left path violet.
   A peer sees this and repaints the left path the same violet. Their new
   version shadows the local one. The ordinary `Replica.undo` skips the
   shadowed paint and removes teal. It cannot see the intervening move.

## Candidate

Keep the editable geometry in Studio. To show the current picture, reopen
its manifest and vector blocks in a disposable Studio and project the
two ymo fills there. A local timeline records a stroke move or the name
of a ymo undo manager. Each paint has its own manager tracking a unique
transaction origin. Peer updates enter neither local history.

One Undo skips commands for which ymo produced no inverse and stops at
the first effective local command, including a move. Redo follows the same
rule in reverse. Only the timeline decides whether Redo is available.
A new local paint can invalidate a move’s Redo while Studio alone would
still allow it. Incoming paint never clears the timeline’s Redo branch.

The comparison uses a fresh replica and checks both winning item versions
and colors. It compares every projected editable vector block and layer
manifest against an independently constructed fixture. That includes fill
alpha, outlines, stroke placements and pressure, and the hidden locked layer.

## Observed results

Both controls reproduced the failures above. The timeline passed all
three histories with assertions enabled.

| History | Observed Undo and Redo |
| --- | --- |
| Right teal, move, left violet, duplicate delivery of the peer’s same-color overwrite | Undo moved the stroke back, then cleared teal. Redo restored teal, then the move. Both peers retained the peer’s exact violet version. |
| Move, receive violet, Undo, receive teal | Undo reversed only the move. Redo moved the stroke while preserving teal. After another Undo, a local right fill blocked the old move’s Redo. Undoing that fill and receiving a newer right fill blocked the old fill’s Redo. |
| Left violet, move, left teal | Three Undos restored violet, reversed the move, then restored gold. Three Redos returned to teal with the stroke moved. |

## Limits

Two known paths and one movable stroke retain fixed slots throughout this
opening. Geometry edits are local. No reshape, reordering, identity recovery,
approval, publication or crash handling is exercised. The display copy has
its own incidental recolor history and must never receive the artist’s
Undo command. Rebuilding it per change and retaining one manager per paint,
even after abandoning a branch, are deliberate costs of the small test.
The [alternative register](register.md) instead lets a hidden withdrawal
consume a click. Its permanent withdrawals currently have no Redo.
