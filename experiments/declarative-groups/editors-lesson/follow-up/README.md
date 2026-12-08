# Add a second editor for a draft

Your starting screen has two editable drafts and buttons to reverse or replace
the list. Add **Pin first draft**. Pressing it should open a third editor below
the list for the draft currently in the first row. Typing in either copy should
update the same draft. Keep both rows editable. Pressing the button again
selects the draft currently in the first row.

Before editing or running the target check, write down your predictions.

1. Pin First and queue an edit in the pin. Reverse the rows before delivery.
   What will each of the three editors display after delivery?
2. Repeat from a fresh screen, but press **Pin first draft** again after reversing
   and before delivery. What should happen to the queued edit?

Use your own words. Record what you looked up, where you got stuck, and any
change in your prediction. For an unassisted attempt, use API documentation
and ordinary tools, and skip the completed Editors source and AI assistance.

## Run the trial

From the repository root, create a working copy. For the session already
started, use the working copy linked in the conversation.

```sh
trial=experiments/declarative-groups/editors-lesson/follow-up
work=$(mktemp -d)
cp "$trial/starter/editors.mojo" "$work/editors.mojo"
bash "$trial/check.sh" "$work/editors.mojo" baseline
```

Edit your copy of `editors.mojo`. Keep the initial draft texts, their **Draft**
inputs, and the existing **Reverse** and **New drafts** actions so the check can
drive the screen. When ready, run the following with the same paths.

```sh
bash "$trial/check.sh" "$work/editors.mojo" target
```

Return your two predictions, your edited file, and the first result you got.
An unfinished attempt is worth recording too.
