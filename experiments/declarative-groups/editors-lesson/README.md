# Three edits to the keyed editors lesson

This lesson now runs in the Playground under **Getting started → Editors** and uses the public `moxi.authoring.KeyedScope`. The headless and native checks exercise that model. The mutation and projection experiments use the original two-draft starter to reproduce their earlier comparisons. [Authoring guide](../../../docs/authoring/README.md)

For the unassisted follow-up, open the [participant brief](follow-up/README.md) before reading the implementation below.


Direct Mojo calls carried all three edits on the existing two-draft lesson. The useful distinction was how much each edit asked the author to remember. Clear belonged to the draft itself. Moving a focused editor depended on preserving its presentation key. Duplicating a draft needed a second presentation and a write route back to the same entry.

| Edit | What the author changed | What the checks observed |
| --- | --- | --- |
| Insert Clear draft before each nonempty input | One pane gained a handler and an ordinary conditional with a keyed scope. Both presentations inherited it. | Clearing removed the button while preserving the editor ID. Refilling restored the button. A second headless variant placed Clear last and passed the same checks with a plain conditional. |
| Move a focused editor | The lesson already moves entries on Reverse. To move the pin independently, the workspace added a placement flag, a toggle, and two calls to the same keyed render helper on either side of the list. | Both the original draft and its pin kept native focus and their respective selections during their moves. A queued edit for the pin still delivered after it moved. |
| Show a draft in two places | The workspace stored the chosen entry key, cleared it on reset, rendered the existing Editor under a pin scope and forwarded actions to the collection’s existing keyed route. The Editor needed no pin-specific code. | After Reverse, a fresh native edit through the pin updated both displayed copies and left the other draft intact. Repinning to a different entry and replacing the collection each retired old input. |

A one-line routing mistake compiled. The pin still displayed the intended draft, but its handler wrote to the first *visible* entry. Before Reverse those were the same entry. The headless check queued a pin edit, reversed the collection, delivered the edit, then checked both model values. That sequence exposed the wrong write. A screenshot of the initial pin would have missed it.

**API judgment.** Keep ordinary control flow for this lesson. A trailing optional control is especially cheap when the layout allows it. The existing keyed scope helper has a second concrete use here for placement independent of order. The best candidate for a narrower API is a way to mount one entry of a keyed collection by key, deriving both its displayed value and write route. This trial identifies the mistake such an API should prevent. It does not measure whether adding the API would simplify a second caller. [Trial patch](lesson.patch) · [Original lesson](../../../src/moxi_demo/authoring_examples/editors.mojo)

The follow-up applied a one-key collection helper to this lesson and the grouped workspace, including wrong-key and wrong-owner probes. [Keyed entry projection](entry/README.md)

## Reproduce

From this directory, run the following. The runner patches a temporary copy of the real lesson. The mistake command succeeds only when the mutated screen compiles and fails the expected behavior assertion.

```sh
bash check.sh headless
bash check.sh conditional
bash check.sh mistake
bash check.sh native after.png
```

On December 7, 2026, the existing authoring checks passed against the original lesson and the patched lesson based on `fdd4ad5`. In a 520 × 740 pt AppKit window on macOS 27.2.1, the probe selected three characters in First and reversed the list. It then selected two characters in the pin, moved it above the list, and committed text through the native field editor. The capture shows the resulting order and values. The probe also moved the pin back, cleared the sibling and reset the drafts. The alternate trailing button was checked headlessly. Physical keyboard input, other backends and the full repository suite were untested. Human participation remains pending. [Behavior assertions](lesson_check.mojo) · [Native interaction](lesson_native.mojo) · [Edited window](after.png)

## Plan

Apply a trial patch to the existing `authoring_examples/editors.mojo` lesson. Keep its Reverse and New drafts actions and its production host. Add a conditional Clear draft button, move a focused editor by reversing the entries, and pin a second editable presentation of the first visible draft. The pin must continue editing that draft after reversal. Resetting the collection must retire it.

Run the original lesson checks against the baseline and the modified model. Verify focus, selection, both copies’ displayed values and the untouched sibling. Try a plausible routing mistake and record whether compilation or behavior catches it. Use the existing AppKit accessibility and field-editor probe for the native interaction. Compare edit sites and concepts before deciding whether the framework needs another public helper. Leave the unassisted authoring trial pending.
