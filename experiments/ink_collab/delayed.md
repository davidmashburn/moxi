# When a palette reply arrives late

**Capture the read set before dispatch.** A delayed script can otherwise
produce a suggestion for colors the artist no longer sees. The existing
synchronous editor remains unchanged. This [standalone trial](delayed.mojo)
uses a deterministic script, the real Editor and Policy, and ymo updates.

## Reproduction

The script combines two gold wings with XOR and returns black. While that
answer is in flight the artist turns the right wing teal. Recomputing with
teal would give a different answer. Calling `Editor.propose` on return
binds black to the **new** palette. The editor reports the result as current
and explicit acceptance paints the left wing black. The approval gate still
works, but the artist has no indication that the script read an older pair.

## A host with one outstanding request or review

1. The host owns an editor and chooses the target and dependencies. Before
   dispatch it captures the exact versions of the wings it reads. Only an
   opaque correlation handle and one or two RGB values leave the host,
   target first. A busy host returns no handle or colors.
2. The first matching reply consumes the request, including on invalid RGB
   or a version mismatch. Unknown handles leave the real request alone.
   If the versions still match, the host calls `Editor.propose` in the same
   serialized turn. Policy checks the range and authorizes the proposal
   through the capability bus. The script supplies neither target nor caller
   identity, dependency flags, editor request ID or approval.
3. Publication leaves the document unchanged. A trusted UI can dismiss the
   review or explicitly approve its handle. `Editor.accept` checks the policy
   and versions again. A duplicate reply cannot replace a pending color.
   A ten-tick lifetime covers both delivery and review. The host checks it
   on entry, with the deadline itself excluded.

## Sharing the editor with another review

At revision `ab2eda74` an old right-wing review handle applied a newer
left-wing pin in a shared editor. The [palette worker regression](worker.md)
uses the real pin recall path. The host now records the editor request
returned by `propose`. When another UI action replaces that request, the
host refuses to accept or dismiss the new review through the old handle.
The host checks ownership before processing timeouts too.

While waiting for a reply, the host remembers the editor's next request
ID. A different review advances it even if the artist closes that review
before the worker answers. This check assumes IDs increase throughout
one opening. Ordinary unrelated paints do not advance the proposal ID.

## What passed

| Exercise | Observed outcome |
| --- | --- |
| Remote change to the target, or to the other wing in a paired request | Before reply, no proposal. After publication, acceptance returned stale. |
| Same changes followed by a return to gold before synchronization | Both timings still blocked. These two rows cover eight combinations. |
| Other wing changed before and after an unpaired reply | Explicit approval applied the original answer once. Undo restored gold. |
| Wrong, cancelled, older, duplicate and expired messages | No unauthorized paint. A wrong handle left the current request usable. Cancellation and expiry also closed published reviews. |
| A second review opens before delivery or replaces a published result | In both cases cancellation, expiry, late delivery and approval each left the new review intact. Only its own approval painted the wing. |
| A second review opens and closes before delivery | The superseded result was ignored and a fresh job could start. |
| RGB below zero or above 24 bits | Policy refused publication. Retrying that handle with a valid RGB failed. |
| Reopened snapshot, identical colors and repeated local editor request ID | The previous opening's reply and approval were refused. The new review worked. |

The tests compare serialized document bytes across refusals and check that
a sequence of invalid attempts leaves no undo step. Reopening means loading
a ymo update into a fresh editor in memory.

## Limits and reproduction

The host assumes serialized callbacks with no suspension between checking
versions and publishing. A concurrent implementation must protect that
whole operation. Only changes received locally can be detected. The driver
provides monotonic ticks and a unique epoch per opening. The handle combines
that epoch and a sequence number. It carries no editor identity or authority.
Reusing an epoch could admit an old reply. The trial does not implement
durable epoch allocation, authenticated transport, service isolation,
real timers or a UI. A handle alone cannot authenticate an untrusted sender.

From the Moxi root with Mojo active and ymo beside Moxi, run

```sh
mojo run -j 1 -O1 -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/delayed.mojo
```

The original reproduction and host checks ran on macOS arm64 with Mojo
1.1.0 (8189361e), Moxi `584e1f4b` and ymo `6e3be01`. The shared review
regressions were added after Moxi `ab2eda74`.
