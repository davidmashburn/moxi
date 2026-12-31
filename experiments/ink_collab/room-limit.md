# When the room cannot carry another full history

An oversized publication pauses sharing and leaves the drawing open.
[Live](live.mojo) saves an online paint privately before publishing.
The artist can keep painting, undo or export. The peer keeps seeing the
last successful publication. The window says

> Saved locally. History too large to share. Start a new edition.

The peer may be offline or have separate edits. Never publish a fresh
edition automatically. It includes unshared committed colors, leaves
the old room behind and starts independent history. Close
the source artist's window, follow the [edition instructions](live.md)
and have the guest choose **Receive** before editing in the new room.

## Where the limit applies

[Pair.send](peers.mojo) measures the full V1 update plus eight unsigned
varints for the protocol, version, document, session, epoch, roles and
payload length. Exactly 65,536 bytes fits. Route and clock widths vary.
An edit count or raw update length alone cannot decide the boundary.

The sender builds the header once and checks the combined length before
copying the payload. `Pair.frame_size` uses the same header writer for
measurements. Only an oversized frame gives [Mailbox](mailbox.mojo) an
empty result. This leaves its outbox unchanged. Strict senders still
raise an error. Both the first **Share history** and later automatic
sends can pause the live window. The sharing generation changes to
invalidate queued actions. Storage, routing and other publication
errors still stop the session.

Reopening starts paused and merges the last publication into the
private drawing. Reloading can change encoded size as ymo discards
obsolete payloads. Always measure the actual frame.

## Measured recovery

The [fixture](room_limit_test.mojo) generated 7,286 valid RGB assignments
under one five-byte writer ID using a single ymo transaction, then imported
the resulting history into artist 1. Alternating keys prevented adjacent
deleted assignments to one key from coalescing. Two smaller batches measured
the nine-byte stride at this scale. The test selected the last fitting
count for the generated room and checked it against the actual sender
journal. It did not need thousands of SQLite commits.

| Stage | Full update bytes | Framed bytes | Result |
| --- | ---: | ---: | --- |
| Imported coral / iris | 65,506 | 65,533 | Publication 1 succeeded |
| Online left paint to teal | 65,527 | 65,554 | 18 over, outbox still at 1 |
| Reopen and try Share again | 65,522 | 65,549 | 13 over, still paused |
| Fresh edition, teal / iris | 68 | 93 | Guest received without sending |

The private save advanced from sequence 1 to 2 with a 65,541-byte
workspace snapshot. Read-only restore and a new Live instance recovered
the same left-wing version. The original guest received coral / iris.
After two more local paints while paused, the original author had a
65,561-byte update in a 65,588-byte frame. The edition guest received
teal / iris. At the first refusal even the raw update fit 64 KiB.

Run `bash experiments/ink_collab/room_limit.sh` from Moxi with Mojo active,
ymo adjacent, a C compiler and SQLite. Override `MOJO` and `YMO_ROOT` as
needed. Tested with ymo `6e3be01` using one low-priority compiler job at
`-O1` with assertions. The temporary tree measured 2,792 KiB before cleanup.

The [native replay](live.md#replay-and-inspect) also loads a near-full
room. It shares once, paints by clicking the wing, checks the warning,
paints again while paused, undoes, then retries sharing. The original
publication remains the only one. Neither trial simulates disk exhaustion
or a competing writer at the limit. History, garbage collection and ID
widths vary. These measurements cannot predict other rooms’ edit limits.
