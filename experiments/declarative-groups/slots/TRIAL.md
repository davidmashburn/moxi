# Dirty draft authoring trial

Each card shows either one editable draft or its empty state. All cards share the
current saved title. The first card starts clean, the second dirty and the third
empty. The starting toolbar can save the current card.

Add the warning **Unsaved changes** beside each dirty draft. Give the author a
**Revert** button that restores just that draft to the document's current saved
title. A clean or empty card displays no warning. Saving or reverting on one
card must preserve the other card's local edits.

Choose a starting surface. From this directory, keep your changes in a scratch
copy so the baseline remains available. For blocks:

```sh
work=$(mktemp -d)
cp -R blocks "$work/candidate"
bash run.sh "$work/candidate" baseline
# Edit candidate/surface.mojo in your scratch directory.
bash run.sh "$work/candidate" target
```

For call-shaped data:

```sh
work=$(mktemp -d)
cp data/card.calls "$work/candidate.calls"
bash run.sh "$work/candidate.calls" baseline
# Edit candidate.calls in your scratch directory.
bash run.sh "$work/candidate.calls" target
```

Use the project source and ordinary tools as you normally would. For an
unassisted attempt, leave AI help off and skip any reference solutions.
Record the first place you looked, files you needed to edit, checks attempted,
where you got stuck, and whether you would have chosen a different surface.
If you try both, record their order and any hints or knowledge carried over.
An incomplete attempt is a result.
