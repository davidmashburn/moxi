# Choosing the next interaction

Use a short mission in the user's vocabulary, such as “find an item, change it, and return to where I was.” Preserve the state between actions in the mission. Reset between independent runs. Choose probes relevant to the component.

| Probe | Try | Observe |
| --- | --- | --- |
| Cross a boundary and reverse | Navigate beyond the last item in a group and back. Repeat with an intervening group collapsed. | Reachability, reversibility, focus visibility and scroll position. |
| Switch input methods | Click to activate an inactive window, extend a range with the keyboard, reverse direction, then click elsewhere. | The first click arrives. Focus, selected items and the selection anchor each behave as expected. |
| Isolate the host | Replay the reference in both containers. Match the active window, cell or panel and the container’s keyboard focus behavior. Repeat the original first click and resize. | Compare the target and viewport position at press and release. A host can scroll between them. Compare the two reference captures before attributing a pixel difference to the candidate. |
| Distinguish similar gestures | Try a click with slight movement, a double-click followed by typing, and a deliberate drag that ends outside the target. | Which action fired, when it fired, and whether cancellation preserved content and history. |
| Retract a preview | Insert a stack into a gap or drag a fill handle past the target, back one row, then release. | Compare the held gap or outline, stored contents and selection at the same instant. Check where the displaced items or new values end up after release. |
| Reveal hidden state | Collapse a branch around a selected child and navigate, or reach the same wrap offset from opposite directions and extend the selection. | Record visible rows, focus and selection separately, or compare the resulting substring and caret position. |
| Test an apparent no-op | Make a visible edit, repeat it where the output already has the desired value, then undo once. | Which edit did Undo consume? Compare the full output region and the next available undo action. |
| Straddle a threshold | Type up to a wrap boundary, add one wide character, remove it, then cancel. | Caret, glyphs, surrounding geometry and viewport while typing, on commit and on cancel. |
| Reorder or undo actions | Select several items, move them, undo, then move again. | Contents, selection and the target of the next action all recover. |
| Change the entry path or fixture | Cold launch, resize, then use the visible Open control to load another fixture. | Discoverability, actual file selection, styling after replacement and fit in the current viewport. |

Check the layer that could fail. Controller events verify domain transitions. UI-level input into a running window can additionally exercise focus, hit testing and delivery. An automation hook that supplies a filename after a chooser request leaves the chooser interaction untested. For a visual defect, retain captures during the transition as well as after it. Preserve a short replay for consequential findings.

These probes adapt session-based exploratory testing, order-sensitive event testing and the distinction between focus and selection. [Session-based testing](https://www.satisfice.com/download/session-based-test-management) · [NIST event sequence testing](https://www.nist.gov/publications/combinatorial-methods-event-sequence-testing?pub_id=906770) · [W3C keyboard guidance](https://www.w3.org/WAI/ARIA/apg/practices/keyboard-interface/)
