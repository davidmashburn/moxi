# Two Ink peers across a restart

Run `bash experiments/ink_collab/peers.sh` from the repository root in a
Mojo environment. The script expects ymo at `../ymo`. Set `YMO_ROOT` to
another checkout or `MOJO` to another compiler if needed. A temporary
directory holds the executable, two mailboxes and both local snapshots.
The script removes it on exit.

## What happens

1. Alice and Bob run in separate processes without reading each other's
   files. Alice paints the left wing teal. Bob paints the right wing iris.
   Both save a local snapshot and a framed update, then exit.
2. Alice restarts with a fresh replica ID. She recovers teal without undo
   history, repaints the left wing coral while offline, receives Bob's
   update and sends the merged snapshot.
3. Bob restarts with another fresh replica ID. He tests the admission
   rules against Alice's first frame and checks that rejected deliveries
   leave his local document unchanged. He receives teal, then the merged
   snapshot. Both peers must see coral and iris with identical winning
   item versions. Redelivering the merged and older frames must leave
   Bob's full encoded update byte-for-byte unchanged.

The shell waits for writers to exit before starting readers. The exercise
covers orderly restarts. It does not simulate a crash during a file write.

## Admission rules

`Pair` describes a host-selected document, session, membership epoch and
two active members. Logical members keep their identities across restarts.
Writers get fresh ymo client IDs. A member can relay a merged update that
contains edits from several client IDs.

Each file has one frame, at most 64 KiB including its header. The header
uses ymo unsigned varints in this order.

```
0x494E4B  version=1  document  session  epoch  sender  recipient  payload-length
```

The payload is one full Yjs update-v1 snapshot. The receiver checks the
mailbox owner supplied by the host against the current peer, checks the
header against that route, and requires the declared length to consume
all remaining bytes before calling `Replica.receive`. The tests cover a
different document or session, an old epoch, a removed member, a copied
frame in another member's mailbox, a wrong recipient, damaged magic,
truncation, trailing bytes and an oversized frame.

## Trust boundary

Only use updates produced by trusted local peers. The process harness
controls the membership list and the association between paths and senders.
Frame fields are claims. They provide no authentication or payload integrity
and do not make arbitrary input safe to decode. Removing a member stops
delivery from that mailbox. It cannot erase previously shared data or
identify edits relayed later by an active member. This trial does not
distribute membership changes, provide a network transport or change the
interactive demo.
