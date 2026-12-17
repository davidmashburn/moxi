# Collaborative numerical scratchpad

Proposed December 17, 2026. Can a person edit a small shared array, inspect the result and safely accept a suggestion while another peer is working? Start with a single experimental Moxi application. The [shared formula trial](mojo-roadmap.md#joint-trial--edit-a-shared-formula) can follow once fixed expressions work.

## First prove the libraries compose

Moxi at `84b2302d` and Mojj at `ea4474a` used Mojo 1.1.0. The ymo working tree over `210d0c7` used 1.2.0 and contained uncommitted implementation files. The inspected Moxi branch was `experiment/declarative-groups`. Leave local native-window work out of the baseline.

1. Start from the development branches. Record exact revisions, a digest for any unpublished source, toolchain, target, dependency locks and build commands. Try one executable importing all three libraries under a common compiler. Report the first incompatible dependency or API if it fails.
2. In a headless test, seed one ymo document, materialize its array, evaluate a fixed Mojj expression and render its value with Moxi. Keep a copy at the array boundary initially. Verify the batch spelling and result before adding UI or optimization. A fixture can isolate a failure but cannot pass the integration check.
3. Add a second replica and a deterministic queue on one thread. Moxi owns input, focus and rendering. ymo owns document mutations and its provider owns durable records. Mojj owns derived state. The scripted proposer owns its conversation. Send immutable observations and commands between owners. Move computation to a worker only if input latency warrants it.

## One interaction to reproduce

Use [ymo’s recovery and sync trial](https://github.com/davidmashburn/ymo/blob/project-planning/plans/persistence-and-sync.md) and [Mojj’s incremental trial](https://github.com/davidmashburn/mojj/blob/project-planning/plans/incremental-expressions.md). Keep expression choices in a small allowlist of compiled phrases. If the array and expression list need separate documents, bind the observation to both revisions. Do not promise an atomic edit across documents.

| Step | Expected observation |
|---|---|
| Seed once and synchronize | Both peers show `[1, 2, 3, 4, 5]`. Sum is 15, mean is 3, mean of squares is 11 and maximum is 5. |
| Script a proposal to add `sum of square` | Show the proposed action, author, observed inputs and Accept and Reject controls. Hold it pending. |
| Replace the third value with 7 on the other peer | Both peers settle on `[1, 2, 7, 4, 5]`. The four results become 19, 3.8, 19 and 7. A late evaluation of the original array cannot overwrite them. |
| Attempt to accept the old proposal | Reject it as stale. Show the change and request a fresh observation. |
| Explicitly approve a fresh proposal, then retry it | Exactly one expression is added. Its result is 95. Both views show the same expression list after synchronization. |
| Restart from durable records | Recompute the same results. A retry after restart cannot add a second expression. Show Saved only after commit. |

## Build the observation and authorization path

Start with `src/moxi/capability_bus.mojo`, `conversation.mojo` and `tasks.mojo`. Project the visible controls, stable identifiers, focus, permitted actions, document revision, values and Mojj descriptions into compact text or JSON. Compare the projection with the accessible UI using `accessibility.mojo`. Exclude hidden data, credentials and process addresses.

A proposal carries a stable command ID, expected revision, operation and arguments. Bind identity and granted capabilities at the trusted host. Check the stored outcome for an identical authenticated retry, reject conflicting ID reuse, and recheck permission, scope, revision and phrase validity at application time. Serialize validation and submission with document changes. Never accept raw agent-supplied CRDT updates as an alternate command path. Treat peer admission separately.

Exercise denial, human rejection, malformed input, self-granted permissions, cancellation, document close and a delayed worker completion. Require diagnostics and unchanged document state on refusal. Invalidate pending work across reopen. Persist accepted command identity with the edit so a crash between commit and response is recoverable.

## Replay and decision

Extend `tests/capability.mojo` and `tests/event_replay.mojo` around `src/moxi/event_replay.mojo`. Keep the session fixture, UI trace and durable journal distinct. Record the seed, versioned inputs, ordered deliveries, decisions and completion order. Replay into isolated state without live inference, network writes or repeated external effects. Compare semantic snapshots and document contents at each step, then compare headless frames with fixed fonts and viewport. Exercise the native flow including keyboard focus, rejection, acceptance, close and reopen.

Keep the script and generated data until this path passes. Borrow an inference engine and structured output support if a real task requires variable proposals. Add MCP only for a specific client. Consider shared orchestration or trace libraries when a second application needs the same semantics. Record reproducible failures, input latency and replay differences before investing in a scheduler or a general runtime.
