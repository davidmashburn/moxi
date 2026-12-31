# Revoking automatic sharing

Run `experiments/ink_collab/sharing.sh` with Mojo and a C compiler on PATH and ymo in the sibling checkout or under `YMO_ROOT`. The trial uses disposable local rooms, actual SQLite journals and the moth fixture. It sends nothing over a network.

## What changes at publication

The trial stages one copy of Live in a temporary directory, adds a grant to that copy and guards its single `_publish` entry immediately before `Mailbox.publish_if_fits`. The control alone bypasses this guard after checking the initial Share gesture and permission, so subsequent edits follow Live’s original publication path. Both arms use the same document editing, private save, inbound receive and mailbox code. The experiment leaves the Live windows unchanged.

The trusted host owns two separate decisions on a Moxi CapabilityBus.

- **Share** means sending the current committed history to the other member and automatically sending new edits until stopped. Only a matching, explicitly confirmed UI gesture can receive a one-shot approval. The host compares the displayed opening, both journal identities, member, Live generation, policy revision and private history head with current values before issuing it.
- **Publish** authorizes one send as the system under an active grant. Each attempt checks both current capability policy and the grant’s scope. There is no automatically issued approval. Local paint and suggestion acceptance have their own Policy and cannot enable publication.

Pause clears the grant even when already paused. Permission transitions also invalidate the grant and queued consent. Re-enabling the capability makes a new Share possible. It never resumes sharing by itself. The test deliberately leaves the online flag stale until the next send to exercise the last check. A real host should also pause immediately on the permission notification so the visible status and Receive action update promptly.

## Observed results

With assertions enabled, the control’s outbox advanced from frame 1 to 2 after revocation. The other artist received the teal paint. The guarded outbox stayed at 1. Reopening the private log showed the teal paint, a received iris fill and then the locally accepted coral suggestion at their respective checkpoints.

A fresh Share advanced the guarded outbox to 2 and the peer received coral. A linked paint advanced it to 3 without another approval token. Revoking and restoring permission between edits kept it at 3 until another explicit Share. Pause worked while publication was disabled. The host rejected delayed consent after Pause, a disable/enable cycle in the same opening, a private edit, reopening and changing rooms.

## Limits

This assumes a trusted host, serialized permission updates through the grant adapter and synchronous publication. A policy change that happens entirely outside the adapter between sends cannot be observed. Calls that bypass the guarded entry, another process with its own grant, a write already in progress and previously shared bytes are outside this guarantee. The local bus tracks authorization. The host enforces scope and intent.

A later Share sends the full current ymo update, including retained history from the paused interval. People who want to send only the finished appearance need a fresh edition. The trial does not test platform UI, background jobs, network delivery or storage failures.
