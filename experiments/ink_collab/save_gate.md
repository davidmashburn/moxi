# What does Ink's Ready state prove?

Run `experiments/ink_collab/save_gate.sh` on macOS with Clang and Foundation. The script builds and runs in a private temporary directory and removes it on exit. It needs neither an iOS device nor a Mojo compiler.

A newly observed Ready state in the same open log confirms that previously enqueued records drained successfully. It cannot identify a particular review. An earlier mark can finish saving after a proposed recolor was refused. A later Undo can also finish alongside the accepted recolor.

## Observations at the log boundary

The trial imports the existing test category in `tests/vector_ink_quota.m`. Its private opener replaces the document library. The iOS `MoxiRecoveryLog` implementation handles admission, copying and queueing, completion on the main thread, quota, status and replay. The native journal handles framing and disk I/O. Drawing payloads follow `src/moxi_vector/archive.mojo` and the mobile editor's `color_wire.mojo` and `recovery.mojo`.

Each case starts with a page and a gold triangle on layer zero. The proposed edit colors slot zero teal. In the busy case the mark is still pending and fills a deliberately reduced one-record queue. In every case, after the worker finished but before the main thread processed its completion, the log returned Saving and blocked leaving.

| Case | After main completion | Acknowledged / file bytes | After reopening | Exact records after page and mark |
| --- | --- | ---: | --- | --- |
| Recolor | Ready | 218 / 218 | Ready | Color |
| Undo queued during Saving | Ready | 243 / 243 | Ready | Color, Undo |
| Recolor admission busy | Ready | 184 / 184 | Ready | None |
| ENOSPC after 21 frame bytes | No space | 184 / 205 | Read only | None |
| EIO at sync | Failed | 184 / 218 | Ready | Color |

The last row is an injected sync failure followed by close and reopen on a running filesystem. The entire record was readable despite the error. A power loss could yield a different result. A failed acknowledgement does not prove the command is absent, so retrying blindly risks duplication.

## Implication for publication

The host compares every returned payload and the final status. It does not run Studio, the review UI or a publisher. By Ink's chronological history rules, Color followed by Undo should leave the triangle gold. To check that separately, `save_gate.sh --emit` writes the four replayed payloads to a pipe or redirected stdout, each prefixed by its little-endian 32-bit length. Diagnostics go to stderr.

A publisher should retain evidence that the specific command was enqueued, then recheck the drawing opening, reviewed revision and sharing consent after completion. Invalidate the pending decision on Undo, pause, error or reopen. A new Ready state after restart cannot restore that decision. This experiment does not exercise device suspension, process termination, Android, peer delivery or exactly-once publication.
