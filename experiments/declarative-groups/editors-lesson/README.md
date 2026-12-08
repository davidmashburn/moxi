# Three edits to the keyed editors lesson

This lesson now runs in the Playground under **Getting started → Editors** and uses the public `moxi.authoring.KeyedScope`. The headless and native checks exercise that model. The mutation and projection experiments use the original two-draft starter to reproduce their earlier comparisons. [Authoring guide](../../../docs/authoring/README.md)

The shipped lesson places Clear after its text field. Hiding the trailing button leaves the editor in the same declaration slot, so the draft needs no extra scope. Refilling the draft brings Clear back without reviving an action captured from the previous button. The pin still uses a scope because it moves relative to the list.

Adding a third draft exposed a separate mistake: Reverse swapped entries 0 and 1 and left the third in place. The lesson now uses `entries.reverse()`. The [regression check](../../../tests/demo_authoring.mojo) reverses three distinct key/text pairs and also checks empty and single-entry collections.

Direct Mojo calls carried all three edits on the existing two-draft lesson. The useful distinction was how much each edit asked the author to remember. Clear belonged to the draft itself. Moving a focused editor depended on preserving its presentation key. Duplicating a draft needed a second presentation and a write route back to the same entry.

| Edit | What the author changed | What the checks observed |
| --- | --- | --- |
| Insert Clear draft before each nonempty input | One pane gained a handler and an ordinary conditional with a keyed scope. Both presentations inherited it. | Clearing removed the button while preserving the editor ID. Refilling restored the button. A second headless variant placed Clear last and passed the same checks with a plain conditional. |
| Move a focused editor | The lesson already moves entries on Reverse. To move the pin independently, the workspace added a placement flag, a toggle, and two calls to the same keyed render helper on either side of the list. | Both the original draft and its pin kept native focus and their respective selections during their moves. A queued edit for the pin still delivered after it moved. |
| Show a draft in two places | The workspace stored the chosen entry key, cleared it on reset, rendered the existing Editor under a pin scope and forwarded actions to the collection’s existing keyed route. The Editor needed no pin-specific code. | After Reverse, a fresh native edit through the pin updated both displayed copies and left the other draft intact. Repinning to a different entry and replacing the collection each retired old input. |

A one-line routing mistake compiled. The pin still displayed the intended draft, but its handler wrote to the first *visible* entry. Before Reverse those were the same entry. The headless check queued a pin edit, reversed the collection, delivered the edit, then checked both model values. That sequence exposed the wrong write. A screenshot of the initial pin would have missed it.

**API judgment.** Keep ordinary control flow for this lesson. Use a scope for a group that moves; a trailing conditional needs none. A [one-key projection](entry/README.md) removed the pin-specific route, but the [host-bound version](owner/README.md) required copying models into every UI, even where nothing was pinned. Keep that helper experimental. [Original trial patch](lesson.patch) · [Shipped lesson](../../../src/moxi_demo/authoring_examples/editors.mojo)

## Reproduce

From this directory, run the following. `conditional` runs the same assertions against the trial's scoped leading Clear and the shipped trailing Clear. `mistake` succeeds only when the wrong write route compiles and fails the expected assertion. The [pin check](follow-up/README.md) separately exercises queued edits across repeated pinning.

```sh
bash check.sh headless
bash check.sh conditional
bash check.sh mistake
bash check.sh native
```

The shipped trailing-Clear lesson passed the headless and AppKit checks. In the [round-trip pin check](follow-up/target.mojo), pinning First again kept its queued edit valid. Switching to Second and back to First rejected the old pin’s delayed edit; fresh input reached First alone.

On December 7, 2026, the existing authoring checks passed against the original lesson and the patched lesson based on `fdd4ad5`. In a 520 × 740 pt AppKit window on macOS 27.2.1, the probe selected three characters in First and reversed the list. It then selected two characters in the pin, moved it above the list, and committed text through the native field editor. The capture shows the resulting order and values. The probe also moved the pin back, cleared the sibling and reset the drafts. The alternate trailing button was checked headlessly. Physical keyboard input, other backends and the full repository suite were untested. [Behavior assertions](lesson_check.mojo) · [Native interaction](lesson_native.mojo) · [Edited window](after.png)

## Plan

Apply a trial patch to the existing `authoring_examples/editors.mojo` lesson. Keep its Reverse and New drafts actions and its production host. Add a conditional Clear draft button, move a focused editor by reversing the entries, and pin a second editable presentation of the first visible draft. The pin must continue editing that draft after reversal. Resetting the collection must retire it.

Run the original lesson checks against the baseline and the modified model. Verify focus, selection, both copies’ displayed values and the untouched sibling. Try a plausible routing mistake and record whether compilation or behavior catches it. Use the existing AppKit accessibility and field-editor probe for the native interaction. Compare edit sites and concepts before deciding whether the framework needs another public helper.
