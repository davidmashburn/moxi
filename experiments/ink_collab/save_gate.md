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

## Comparing publication decisions

The normal run counts attempted publications without sending anything. The test installs a refresh observer on the paused log, waits for the real worker, then drains the main queue. Each case gets one native completion notification. Both rules require Ready and sharing currently on. The guarded rule also requires that this command's append succeeded, its drawing opening and command identity still match, and neither the post-edit revision nor the Share generation has changed. The first terminal result consumes the decision before any attempt. A failure clears it.

| Trial | Ready while sharing | Guarded |
| --- | ---: | ---: |
| Clean save | 1 | 1 |
| Color followed by Undo | 1 | 0 |
| Earlier mark pending, color refused | 1 | 0 |
| Partial write | 0 | 0 |
| Failed sync, then retry decision on reopened Ready | 1 | 0 |
| Color, Undo, Redo | 1 | 0 |
| Pause during save | 0 | 0 |
| Pause and Share again during save | 1 | 0 |
| Replacement review, same bytes | 1 | 0 |
| Decision deferred until the drawing reopened | 1 | 0 |
| Same completion delivered twice | 2 | 1 |
| **Total** | **10** | **2** |

The log really enqueues Undo and Redo in order and replays all three commands from a 268-byte file. The guard models the host's increasing revision on both history operations, even when Redo restores the reviewed color. Opening and command IDs, revision, sharing changes and generation are test inputs. The log supplies none of them. Duplicate delivery, deferral and the retry after EIO are simulated at the decision boundary. Only the two reopening cases feed a reopened status into the comparison.

### When a duplicate arrives after a new review

A separate two-command probe consumes the first successful teal review, then queues a second review for gold on the same log. It pauses that write and duplicates the first notification. Both copies of the guard match the **second** review. Passing the old Ready value directly to one copy caused **one premature attempt**. Invoking the retained refresh block instead read Saving from the live log and left the decision armed. The second write then failed at sync with EIO. The fresh check cleared the decision with **zero attempts** for gold. The table above excludes this separate probe.

Treat a refresh as a prompt to query the current log on the serialized host. A cached successful result needs explicit correlation with the operation that produced it. If the drawing changes, discard the old observer or verify its source against the current opening before using the result.

This models a single outstanding review in a serialized host. It assumes identities never repeat and every relevant edit and sharing change advances its counter. The guard is ephemeral and cannot reconcile an unknown delivery outcome across restart.

## Implication for publication

The host compares every returned payload and the final status. It does not run Studio, the review UI or a publisher. By Ink's chronological history rules, Color followed by Undo should leave the triangle gold. To check that separately, `save_gate.sh --emit` writes the four replayed payloads to a pipe or redirected stdout, each prefixed by its little-endian 32-bit length. Diagnostics go to stderr.

A publisher should retain evidence that the specific command was enqueued, then recheck the drawing opening, reviewed revision and sharing consent after completion. Invalidate the pending decision on Undo, pause, error or reopen. A new Ready state after restart cannot restore that decision. This experiment does not exercise device suspension, process termination, Android, peer delivery or exactly-once publication.
