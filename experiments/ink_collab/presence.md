# Expiring a remote cursor

**A delayed packet cannot bring back an expired cursor in this trial.**
The receiver grants one remote artist a generation number and a fixed
one-second window on the receiver's monotonic clock. Packets can replace
the preview inside that window. They can neither extend it nor open the
next one.

A sequence number alone would reject a replay of packet 2 but could still
accept an unseen packet 3 after expiry. Here both fail. A host grant with
a higher generation clears the preview and lets a restarted writer begin
again at sequence 1. Delayed packets from the old generation still fail.
The one-second interval is a test parameter. Even a continuously active
artist needs a fresh grant and a fresh preview at each boundary.

The ymo checkout leaves awareness to consumers. [This model](presence.mojo)
keeps one remote cursor, selected wing and optional tentative line segment
outside the document. Each packet replaces all three together. A read or
delivery at the deadline or later clears the preview. The host must read it
when drawing and schedule a refresh at expiry for a static screen.

## Reproduce

From the Moxi root with the Mojo environment active and ymo checked out
beside Moxi, run

```sh
mojo run -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/presence.mojo
```

The headless run passed with Mojo 1.1.0 and ymo `6e3be01`. Simulated
times covered reordered packets, a duplicate one millisecond before expiry,
expiry without a new packet, a previously unseen delayed stroke, an
ungranted generation, a writer restart and a late delivery without a
preceding timer tick. The local palette retained focus and the left wing
stayed selected. Full document bytes were unchanged by previews. A real
Replica diff delivered twice after expiry painted the right wing once.
The sole local undo removed the local edit and preserved the peer paint.

## Limits

An unseen newer sequence may still be stale when it arrives **inside** a
valid window. The receiver cannot infer capture time. The trial assumes
a trusted grant source, one remote peer, fresh generations and a monotonic
clock. If the receiver restarts and reuses a generation, old packets could
match again. Session identity and admission must be handled separately.
There is no authentication, network handshake, presence wire format,
automatic renewal, rendering or real keyboard focus test. Commit delivery
and preview clearing are independent, so a preview may briefly overlap an
already committed edit.
