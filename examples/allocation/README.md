# Orchard Commons allocation

Three fictional neighbors share a screen. Fern asks for garden plots, Ash for grove, and Pip for play. Compare the finite alternatives, edit each person's minimum independently, and inspect how many plots each person still lacks. Changing supply affects every branch. The play-to-grove transfer applies only to Commons.

Run from the repository root on macOS in a graphical session with the locked Pixi environment installed.

```sh
pixi run --locked bash examples/allocation/run.sh
pixi run --locked bash examples/allocation/run.sh oracle
pixi run --locked bash examples/allocation/run.sh check
pixi run --locked python examples/allocation/gallery.py
```

Use **Review a proposal** to cycle through branches, enter a reason and promote the selected allocation. The decision freezes the branch, counts, owner minimums and reason. Further edits update the working comparison. Undo restores the immediately preceding decision and keeps subsequent working edits. Restarting opens the same synthetic fixture. The session is held in memory.

The minimum content size is 420 × 360 points. Narrow windows show counts in the same gardens / grove / play order as the minimums. The accessibility labels retain the full wording. Use Tab and Shift-Tab to move between enabled controls and Enter to activate a focused button.

The headless `oracle` reads all six rows of the static table and compares the counts and 18 owner outcomes with the app. It then checks promotion, edits and undo. The native `check` also resizes the content, exercises keyboard traversal and verifies focused controls against the native accessibility frames. Set `MOXI_ALLOCATION_LAYOUT_DIR` to an existing directory for separate compact captures.

The native replay uses AppKit accessibility actions on the running window. It checks individual preference edits, shared inheritance, the Commons override, promotion, disagreement after a later edit, and undo. Open the [offline slideshow](../../artifacts/demo-slideshows/allocation/index.html) to inspect the captures. The [static alternatives table](static-table.md) gives a facilitator the same opening and proposal comparisons.

Whether participants can better explain the compromise or retain dissent compared with the static table remains open. This replay covers one local scripted session. Participant trials, VoiceOver and physical keyboard navigation require separate checks.

With Playwright for Python and Google Chrome installed, run `python examples/allocation/check_slides.py` to decode the embedded captures offline and exercise keyboard, button and thumbnail navigation.

## Offline session round trip

`session.mojo` saves the current negotiation independently of the promoted decision
and its previous decision. It retains supply, the Commons transfer, each owner's
minimum, selected branch, editing page, unfinished rationale and undo state.
Reasons retain multiline Unicode text, including objections that remain unmet.
A draft containing only whitespace, including nonbreaking or ideographic spaces,
survives reopening but cannot be promoted. Previously saved version 1 decisions
remain readable even if their reasons contain only Unicode spaces.
The detached snapshot is validated before save or replacement of a live workbench.
A missing file leaves the workbench alone; malformed JSON, unsupported versions,
invalid allocations and inconsistent undo state raise without replacing it.

Run the headless checks with `bash examples/allocation/run.sh session` in the
existing Mojo environment. To exercise a fresh process, set
`MOXI_ALLOCATION_SESSION_PATH` to a local file and invoke the check once with
`MOXI_ALLOCATION_SESSION_MODE=write` and again with `=read`.
The normal graphical launch remains explicit and does not write a session file.
