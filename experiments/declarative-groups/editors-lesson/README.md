# Three edits to the keyed editors lesson

## Plan

Apply a trial patch to the existing `authoring_examples/editors.mojo` lesson. Keep its Reverse and New drafts actions and its production host. Add a conditional Clear draft button, move a focused editor by reversing the entries, and pin a second editable presentation of the first visible draft. The pin must continue editing that draft after reversal. Resetting the collection must retire it.

Run the original lesson checks against the baseline and the modified model. Verify focus, selection, both copies’ displayed values and the untouched sibling. Try a plausible routing mistake and record whether compilation or behavior catches it. Use the existing AppKit accessibility and field-editor probe for the native interaction. Compare edit sites and concepts before deciding whether the framework needs another public helper. Leave the unassisted authoring trial pending.
