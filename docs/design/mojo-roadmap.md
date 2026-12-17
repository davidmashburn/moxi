# Adopt Mojo features behind Moxi’s existing host contracts

Proposed on December 17, 2026. Inspected `experiment/declarative-groups` at `84b2302d` with Mojo 1.1.0. The cited Mojo sources match local `main` at `722bc0a7`. Local native-window edits and an untracked lockfile are outside this proposal. Start implementation from the current development baseline.

Moxi should keep its stable event routing, component ownership and request lifetimes while reducing the number of invalid event states and unsafe callback operations. Continue layout, accessibility, declarative authoring and host work independently. This proposal adds no release dependency on a roadmap feature.

## First experiment — replay one event path

`src/moxi/event.mojo` puts routing information and 25 total fields in one event. A resize and a task completion can both carry unrelated keyboard state. Start with a fixture using today's event type. Route a resize, a text composition update, a pointer cancellation and a request completion through the existing dispatcher. Record target, action, payload, state changes, invalidation and replay output.

When payload unions and matching work, give resize and completion distinct payloads behind the dispatcher. Keep target and action on the envelope, preserve all request identifiers and leave other cases on the existing path. Translate at the native, browser and Python boundaries. Preserve public constructors, integer codes, recorded events and unknown-input behavior.

- Replay the identical sequence through both paths. Compare dispatch order, focus, selection, redraws and final state. Compile a deliberately incomplete match and check the diagnostic.
- Exercise a native window and browser mount, then dispose and remount. Run the Python component example against the same host contract. Report each actual host separately.
- Compare event size, allocations per frame and dispatch time with the baseline. Retain the old path if behavior diverges or a material regression remains unexplained. Expand to paint commands, accessibility actions, capability messages, animation and lifecycle states only after this trial.

## Other independent experiments

1. **Owned actions and heterogeneous panes.** In `src/moxi/authoring/actions.mojo`, the allocation, invoker and destructor must all agree on the erased type. Try an owned dynamic trait behind `Action` once copying, destruction and mutation are specified. Compare with [direct method bindings](direct-method-binding.md) and the [ownership decision](shared-document-comparison.md). Copy an action, release its original owner, reorder children, invoke a surviving binding, remove its target and deliver a queued event. Require correct identity, no stale mutation, one final destruction and measured allocation costs. Try a mixed pane list separately. Keep typed slots and homogeneous keyed lists for known trees.
2. **Collection lifetimes.** Audit the origin casts in `src/moxi/auto_history.mojo` separately from callback storage. Try scoped, disjoint model and recorder access. Test gesture cancellation, undo, redo, reallocation and reentrant dispatch. Require an escaping reference to fail compilation or a stale handle to fail safely. Remove only casts the compiler can replace safely.
3. **Async adapter.** Keep `src/moxi/tasks.mojo` responsible for scopes, generations, cancellation, timeouts and delivery on the UI loop. Feed a real suspended operation through the existing completion API. Replace a request with the same key, complete it out of order, close its scope and dispose the window. Compare with deterministic scheduler tests. Only the current live result may mutate state. Keep the existing adapter if the loop blocks or a late result survives.
4. **Tooling and distribution.** Track clean and incremental demo builds, diagnostic quality and host packaging. Use extensions and access control to isolate backend internals. Evaluate reflection for inspectors only when it preserves existing component contracts. Require a built, running sample on each newly claimed target. Dynamic OOP and a new package manager can wait for concrete consumer requirements.

## Joint trial — edit a shared formula

Start with the [numerical scratchpad](collaborative-scratchpad.md) to verify a common compiler, fixed expressions, durable edits and stale proposal handling. Add concurrent formula editing after that baseline works.

Extend the [collaborative editing plan](multi-input-and-collaboration.md) with two views editing one formula. Moxi owns focus, selection, rendering and request scopes. ymo owns replicated edits and document undo. Mojj evaluates the agreed expression against a versioned dataset. Keep intermediate arrays local. After a remote edit, deliver the old evaluation last. Both views must show the converged formula and current result, with responsive input and one undo operation per intended edit. Exercise this first with replayed updates and a fake worker. No network service is required.

## Compiler checks shared with the other projects

The [Mojo roadmap](https://mojolang.org/project/roadmap/#phase-2) has no delivery dates. The [reference](https://mojolang.org/docs/reference/enum-union-declarations/) documents syntax ahead of the installations checked here. On December 17, 2026, Mojo 1.1.0 and 1.2.0 rejected separate `enum` and `union` declarations. Both accepted an unused async function. Version 1.2.0 warned that async was experimental. The probes never reached matching or exercised a running task.

Use the same small examples across Moxi, ymo and Mojj. Run each separately on the locked compiler and an isolated nightly. Record compiler build, target, flags, exit status, diagnostics and observed output. Distinguish unsupported syntax, accepted syntax, correct execution and expected compile failures. Start with a payload round trip and an omitted match case. Add an owned dynamic callback with a destructor, collection borrows across growth and removal, disjoint versus overlapping mutations, and cancellation during suspension as specifications appear. Keep nightly results advisory. Require the relevant project checks on a supported compiler before changing defaults.

Only source inspection and the declaration probes informed this plan. UI replay, runtime safety, builds on new targets and performance comparisons remain open.
