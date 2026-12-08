# Let the host supply the render owner

The experimental pin declaration is `keyed_entry["drafts", Draft](ui, key=group.pinned_key)`. The host initializes the root UI from its root model and each child UI from the child and context it is about to render. The projection reads the collection from that snapshot. Delivery resolves the same field and entry key against the live receiver. The caller can choose the wrong key, but supplying a second group at this call is a compile error. A hand-written ancestor route is still responsible for resolving its own child correctly. [Host patch](runtime.patch) · [Projection](projection.mojo)

| Screen | What the author can delete | What it costs |
| --- | --- | --- |
| Keyed editors lesson | The pin search loop and the pin’s write route. | One collection scan per pin render. |
| Grouped workspace | The draft write route, when both the pin and filtered details use the projection. | The visibility loop already holds each matching entry. Looking it up again by key takes another scan per visible row, quadratic work when all rows are visible. |

The stock grouped lesson already uses a whole-collection field for its drafts. Its outer route, like the card screen’s route, supplies the root-owned document as child context. A same-context single-entry projection cannot replace that route. I found no additional single-pin caller in those screens. [Grouped lesson](../../../../src/moxi_demo/authoring_examples/workspace.mojo) · [Cards](../../slots/card.mojo)

The two screens kept their render signatures. The trial changed UI construction at the root and in both child overloads, stored copies of the model and context on each UI, and strengthened the generic bounds on panes, screens, field projection and keyed scopes so Mojo could destroy those fields. A keyed collection copies its entries when copied. Even renderers that never project a pin pay for this representation. The lookup complexity follows from the loops. Runtime and allocation costs were not benchmarked.

**Decision.** Keep this helper experimental. The direct call eliminates an observed editing error, but a pin is a narrow reason to copy models throughout the host. Keep the existing single-pass renderer for filtered collections.

## Reproduce

From the repository root run `bash experiments/declarative-groups/editors-lesson/owner/check.sh`. The script assembles temporary copies of the host and both screens, removes the grouped route, and runs the lesson, workspace, live-context and colliding-key checks. It then inserts the old extra owner argument and expects compilation to fail. The collision check reads Alpha and Beta at local draft key 1, edits Beta, and verifies both groups in the model and on screen. [Collision check](collision.mojo) · [Context and removal check](../entry/context_check.mojo)

Scope is headless Mojo on the current branch. The trial covers these two screens. Native interaction and the full repository suite were outside this run.
