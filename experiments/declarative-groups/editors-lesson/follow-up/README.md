# Check a second editor for a draft

Run the same behavioral check against a candidate that adds **Pin first draft**
to the two-row starter. Both rows stay editable; the pin is a third editor below
them.

- Pin First and queue text. Pin First again and reverse the rows: the edit must
  still reach First, both copies must agree, and Second must stay untouched.
- Queue another edit in the pin and repin to Second: the old edit must be
  rejected, but fresh input must update Second.
- Reverse and repin to First: its row still has its text, but its original
  pinned editor is gone. That editor's queued input must remain invalid.

From the repository root:

```sh
trial=experiments/declarative-groups/editors-lesson/follow-up
bash "$trial/check.sh" "$trial/starter/editors.mojo" baseline
bash "$trial/check.sh" src/moxi_demo/authoring_examples/editors.mojo target
```

To compare a different implementation, pass its file path as the first argument.
The original starter passes the baseline and fails the target at the missing
**Pin first draft** action. [Assertions](target.mojo)
