# Two local publication journals

[Mailbox](mailbox.mojo) exchanges complete [Ink frames](peers.md) between
two trusted processes sharing one local directory. Use a new room for
each drawing or membership change. Both processes must use the same
immutable source SVG. Nothing here opens a network connection.

## Host contract

Call `create_room(path, svg)` once with a new directory under a trusted
parent. It reserves the directory exclusively, creates two empty SQLite
journals and writes the drawing and then the room marker. Leave incomplete
rooms aside. The ordered journal identities distinguish rooms. Each open
checks the exact drawing and pins both full identities. It checks the
owner's journal immediately. The receiving side checks the peer's journal
on each poll, so a peer waiting for rollback cannot block offline work.
A mailbox opened with `read_only=True` can inspect and restore a
publication but cannot publish or perform journal recovery. The frame uses
their JS-safe integer projections as document and session IDs, epoch 1
and fixed logical members 1 and 2.

```mojo
var box = Mailbox(path, svg, member)
var replica = Replica(fresh_client_id)
box.restore_own(replica)
# Merge local private state in the host as appropriate.
if box.poll(replica):
    # Inspect current versions even if the visible fills stayed the same.
    print("Received", box.received)
# Only on an explicit publish action.
box.publish(replica)
print("Published", box.published)
```

Use a fresh ymo client ID per replica lifetime. Keep the same replica
throughout the mailbox lifetime. A fresh mailbox starts with its own
observed journal head in `published` and `received` at zero. Restore the
last publication once before editing. The receiver of an outbound frame
is the other member, so local replay checks the reverse route. A new
empty mailbox also permits immediate publication.

`poll` opens the peer journal read-only and checks the head. Idle polls
skip payload reads, history checksum passes and CRDT integration. The
underlying head query still checks row count and maximum sequence.
A new head delivers only the latest full frame and advances the cursor
after successful application. A fresh sequence returns true even for
identical output. A private edit, undo or poll never publishes by itself.

## Limits

Publish only a replica the host intends to share in full. A frame includes
merged edits and can retain old values. Never put private drafts, proposals,
undo buffers or local session files in this directory. The mailbox has no
access control or authentication. The 64 KiB limit includes the header.
It bounds admission through `Pair`. The journal can allocate a stored row
before validating its frame. Only use trusted local files.

One writer per member is intended. Publication checks the observed head and
history fingerprint. The journal checks the base again under the write
lock. Unique request bodies prevent racing writers from sharing a receipt.
If a write fails, reopen and reconcile the saved revision before retrying.
A failed reply can follow a successful commit. The owner opens its journal
writable to allow rollback recovery. A read-only peer can fail until the
owner completes recovery. Keep room files in place during use. Logs grow
with each publication and a large enough history can exceed the frame cap.

## Exercise

Run `bash experiments/ink_collab/mailbox.sh` with Mojo activated, a C11
compiler, SQLite and ymo at `../ymo` or `YMO_ROOT`. The harness starts
separate processes behind a local barrier, first as independent senders,
then as competing writers for one sender. It checks restart, deliberate
publication, duplicate and skipped sequences, stale writers, bad membership,
a different base drawing, cross-room delivery and oversized frames in a
temporary directory. It does not launch a window or inject process crashes.
