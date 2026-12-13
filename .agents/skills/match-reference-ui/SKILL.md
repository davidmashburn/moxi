---
name: match-reference-ui
description: Match an existing UI's appearance and interactions using paired screen grabs and the same input replay. Use when porting a design, reproducing a component, or tuning a theme against a named reference.
---

# Match a reference UI

## Establish the two surfaces

Identify the requested framework and runtime. Launch a working candidate, perform a representative action, and identify the renderer, control and event path that delivered it. For native Moxi, use Moxi's native scene renderer, controls and event loop. A new demo is valid when the request is for a component or style. When the user names an existing demo or workflow to change, verify through its normal entry point. Record prototype or export evidence against the surface that produced it.

Fix the fixture, viewport, reference version if known, and any intentional differences. If given a still of a named application, look for a runnable reference or recording within the task's permissions. Track the basis of each expectation: a gesture and outcome observed together, documentation or a menu binding, a user requirement, or an inference. A final-state capture alone cannot tell which gesture produced it. If reference input is blocked, continue testing the candidate and qualify the comparison.

### When the original cannot run

Use the strongest available evidence for each claim. A pinned upstream implementation can establish a geometry or value rule, and its renderer can show the resulting output. Label those expectations as predictions until a live gesture confirms them. For a documented workflow, choose an illustrated walkthrough from the publisher or a recording of the requested edition. Cite the page, figure, or timestamp. Before editing, write down the starting state, inputs in order, intermediate selections, and expected results. Identify which details the source leaves open, especially modifiers, timing, and platform conventions. Use the source images to compare visible landmarks. A static figure can establish their arrangement without establishing the input sequence.

Replay the documented steps on the candidate through its normal entry point. At a consequential step, change the fixture or reverse a gesture and test a relationship that should still hold. Record where each replay input enters the app. Invoking an installed menu action exercises a different part of the UI from opening the menu and choosing its item. Save candidate captures and observable state alongside the source references, and record any crop or scale applied to the source illustration. Report agreement with the documented workflow and identify behavior that would need a live original to verify. Use the paired live replay below when both applications can run.

## Explore before writing the replay

Pick an ordinary user goal that crosses states. Start where a user would start, discover the controls from the UI, and follow each interesting result with another action. For an editor, activating edit and then typing without an extra click checks whether input really arrived. At a consequential transition, take one more action whose result depends on the preceding state. Choose the action that distinguishes competing outcomes: navigate across the last sibling and reverse, or undo a move and act on the restored selection. Check which item actually receives the action. Look for the first surprise, reduce it to a reproducible sequence, fix the owning layer, then replay it and a nearby variation. Use the [exploratory interaction probes](references/explore-interactions.md) when deciding what to try next.

For a sustained trial keep a running experiment log. Record the starting state, action and delivery method, expected result and its basis, observation, planned or applied change, and retest evidence. Record blocked inputs and skipped steps at the point they occur. Prioritize paths a user is likely to hit and weakly evidenced claims; stop when the requested flows and relevant boundaries have been exercised or their remaining gaps are explicit.

## Build one replay for both sides

1. Mount the real reference and candidate with identical data, host styles, fonts, scale and initial state. Capture the baseline before tuning. Place each surface at the same screen origin when comparing tiny marks or text. Keep the surrounding host in the test when it affects scrolling, focus or selection.
2. Write the gestures once. Give each implementation a thin adapter that locates the surface and targets, waits for readiness, and reads observable state. Record where input enters each side (desktop, window, view callback or command handler) and which routing, hit testing and focus behavior that path exercises. Drive pointer, touch or keyboard input through the UI. Locate a target by meaning and apply the same relative offset on both sides. For a hit-area comparison, also exercise the same location relative to the surface so a displaced target cannot pass.
3. At each checkpoint, save the two original screen grabs and compare state in user terms such as open panel, focused control, selected record IDs or saved value. Observe the reference to establish expected behavior. Include a case where input should leave state alone. For a drag with a preview, capture the press, movement while held, reversal before release, and the committed result. Read state without moving focus, saving, or otherwise committing the edit. For a threshold such as snapping or fill extent, repeat from the same baseline just inside and just outside the boundary. After a backend round trip, check the committed result as well as the local paint.

Choose the gestures that distinguish plausible implementations. For a disclosure, try keyboard focus, Space down, Space up and a second activation. For a point plot, try a miss just beyond a circle, a modified click and a drag that ends on a different mark. A mouse click alone can make two controls look identical while keyboard activation fails.

When two states look alike, record the underlying distinction and take an action that reveals it. For wrapped text, pair the selected substring and range (with its indexing units) with the caret’s visual line and position. For an editor with an output artifact, inspect the rendered region and the resulting artifact at corresponding checkpoints. Correct path coordinates can coexist with a missing stroke. For timed output, compare what actually plays or renders at start, wrap and stop.

## Tune the owning layer

Compare screen grabs at actual size, then locate the differing pixels. For thin strokes, text and magnified rasters, compare the entire registered region at capture resolution. Center samples can agree while edges blur. Keep measured layout coordinates separate from the rounding used to paint them. A consistent offset across the surface calls for checking layout and capture alignment before adjusting typography. When state differs, inspect the input target, event ordering and acknowledgment before changing paint. Change one cause and replay the same fixture. Keep the independent reference fixed while tuning. Flip between registered captures at actual size, then zoom into the clearest visible mismatch. Group misses with a plausible shared cause, predict what a correction will move, try it, and compare fresh captures. Keep or revert it based on the affected features and the whole view. Continue while a visible discrepancy has a concrete, testable explanation. Record the remaining discrepancy and what prevented further improvement.

Put reusable visual decisions in the candidate's theme or component preset. Keep data encodings, domain state and input rules in their owning components. When reuse is part of the goal, apply the same preset to a second fixture that stresses a different aspect of layout or input. Check readability, geometry and a representative interaction there. Then vary one meaningful style parameter in isolation and replay the affected state. Preserve the reference-matching preset and both fixtures so another person can repeat the comparison. Prefer a fresh trace for each side so the candidate cannot inherit focus or selection from the reference.

## Decide what matches

For same-engine deterministic captures, start with exact pixels. The portable helper compares a pair of opaque screenshots and, optionally, two JSON observations. It requires Python and Pillow. Run it from the skill directory.

```sh
python scripts/compare_checkpoint.py reference.png candidate.png \
  --state reference-state.json candidate-state.json
```

Exit 0 means the checkpoint passed, 1 means the inputs differ beyond the budget, and 2 flags an input or usage error. The JSON result gives the count, bounding box and largest channel difference. Repeated captures of the reference can establish how much its renderer varies. When a measured cause warrants tolerance for a specific checkpoint, set both `--max-different-pixels` and `--max-channel-difference`. A pixel allowance never excuses a state mismatch. For a requested departure from the design, verify its expected effect separately.

Keep the raw pairs, the replay and a short record of the fixture, versions, tested states, residual differences and untested surfaces. A randomized A/B toggle at the same position lets a person judge perceptibility. A passing screenshot comparison alone establishes neither timing nor human indistinguishability.

In Moxi's linked scatter plot, Shift-click had to change both the painted circles and the kernel's selected record IDs. Holding the first outbound message exposed whether a second mark painted immediately. Replaying a click in the title margin distinguished it from a click on empty plot space. The runnable example lives in `examples/linked_notebook/compare_interactions.py` in the Moxi repository.
