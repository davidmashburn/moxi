# Undoing a resolution while another artist paints

The [live-key trial](alternatives.md) exposed a problem with undo.
Restoring two deleted keys can revive two colors that someone else
already painted over. Checking that the resolution is still visible on
the local replica would miss another artist working offline.

[This comparison](withdrawal.mojo) uses an immutable record for each
paint, including a choice between colors. Each record carries the IDs
of all paints it supersedes, including their predecessors. Withdrawing
a paint records only that writer's decision to retract that ID. A paint
is visible if it has not been withdrawn and no remaining paint covers it.

For example, an artist chooses teal over the original teal and violet.
A second artist paints coral. The resolver withdraws the choice **before
learning of coral**. Both originals become visible locally. What happens
when the peers reconnect depends on what the painter saw.

| Coral painter's view when painting | Before withdrawal reaches painter | After both messages arrive |
| --- | --- | --- |
| Both original colors | Resolved teal and coral | Coral |
| The resolution alone | Coral | Coral |
| Neither original nor the resolution | Resolved teal and coral | Original teal, original violet and coral |

In the second history the painter received the resolution before either
original. Carrying its predecessor set kept both originals suppressed.
Withdrawing coral too restored exactly the original dispute. An independent
paint that had seen neither original left both visible after withdrawal.

All three histories converged on the expected paint IDs and RGBs for every
permutation of five messages, delivered twice each. That is 360 orders,
with a fresh reader rebuilt from the merged update in every case. The
four-paint history with one withdrawal took 140 bytes in each run.

## What this establishes

This is a candidate rule for Ink. It favors keeping later work visible
and can make undo have no visible effect. Offer a separate action to
reapply an old color as new work. [Stewen and Kleppmann](https://martin.kleppmann.com/2024/04/22/undo-replicated-register.html)
examine undo and redo for replicated registers. This trial tests a smaller
withdrawal rule and does not implement their algorithm.

The four fixed writer slots let the test encode the entire causal past in
four bits. Each author paints once and can withdraw once. A real history
would need unique operation IDs across restarts, a compact representation
of ancestry, a policy for retaining undo history, and decisions about redo.
The experiment trusts the fixture writers. It does not authorize incoming
updates or replace the native window's two-replica model.

From the Moxi root with Mojo active and ymo beside Moxi, run

```sh
mojo run -j 1 -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/withdrawal.mojo
```
