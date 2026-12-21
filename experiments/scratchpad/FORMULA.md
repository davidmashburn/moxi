# Shared formula replay

Run from the Moxi checkout with sibling `ymo` and `mojj` checkouts.

```sh
pixi run --locked scratchpad-formula
```

Two Moxi text fields start at `sum`. Offline, one author replaces it with
`mean` while the other appends ` of square` in two inputs. Both
replicas exchange Ymo diffs. The replay checks that the first caret stays
after `mean`, the second selection follows `square`, and moving focus to Evaluate
in one view leaves the other focused on its editor.

The fake worker takes local snapshots of a versioned five-number dataset.
Changing the third value from 3 to 7 moves the mean of squares from 11 to 19.
The replay checks Moxi paint commands in both views after out-of-order
completions, including a late worker that missed cancellation. It then checks
each author's single undo group and replays both redos after view teardown.

This trial uses four compiled Mojj phrases and forward ASCII selections.
Moxi codepoint offsets and Ymo UTF-16 offsets coincide for this alphabet.
Only formula updates cross replicas. No parser, native window, persistent
history, network service or background thread is involved.
