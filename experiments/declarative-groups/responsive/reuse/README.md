# Sharing placement between two screens

Keep placement in the screen for these two editors. Moving the queue's compact pin took one line in either implementation. The shared slot shortened each screen's declarations, but introduced a generic mount method and a pair of panel IDs. Both versions allowed the same wrong-document write.

## What the second screen changed

The original drawer helper takes a `Desk` and installs `Desk.edit`. That works while both presentations edit the selected draft. In the queue, pin Atlas and advance to Beacon. The pin must still display and write Atlas, while the active editor reads and writes Beacon. The queue also gives the pin a document-specific label. [Original helper](../drawer/helper/editor_slot.mojo) · [Queue model and handlers](review.mojo)

The generalized slot keeps the presentation key and wide and narrow parents together. Each mount receives a document key, label, current value and typed writer. The screen-local implementation uses a small rendering function and a separate function for placement. [Generalized slot](slots/editor_placement.mojo) · [Queue with slots](slots/review_surface.mojo) · [Queue with local routing](plain/review_surface.mojo)

| Variant | Draft desk | Review queue | Shared slot | Total |
| --- | ---: | ---: | ---: | ---: |
| Screen-local | 30 | 25 | — | 55 |
| Shared slots | 23 | 21 | 27 | 71 |

Physical source lines include imports and blank lines. The local desk uses the earlier typed editor. Both counts exclude the same models, layout builders, runtime and tests. They measure the submitted implementations. A different factoring could change the totals.

## One layout edit

The baseline put the compact pinned note below the active note. The edit moved it beside the review request, above the active note. Local routing simplified a conditional to `return CONTEXT`. The slot changed its narrow destination from `DRAWER` to `CONTEXT`. Each edit touched one queue declaration. Both used the existing panels. Neither required changing the draft desk or the shared slot. [Before](evidence/compact-before.png) · [After](evidence/compact-after.png) · [Wide](evidence/wide.png)

The more consequential mistake survived compilation in both versions. Binding the pinned editor to `edit_active` leaves the displayed value and the selection looking correct. The error becomes observable when Atlas stays pinned, Beacon becomes active, and a queued edit to the selection in Atlas runs. The independent-write check failed in both deliberately miswired variants. This argues for testing which document receives a write whenever two editors can diverge.

## Verification

Run from this directory. An optional directory argument to the native check saves the queue captures per variant.

```sh
./check.sh
./check-native.sh
python3 check-handlers.py
```

The baseline is commit `c47e4ac`. The final run used that source plus the compact destination change in both queue declarations and the matching expectations in both checks. The machine ran macOS 27.2.1 and Mojo 1.1.0 (`8189361e`) on December 7, 2026.

| Scenario | Observed outcome |
| --- | --- |
| Run the existing desk checks with each implementation | Both passed the original drawer placement, focus, selection, composition, retirement and document-switch assertions. |
| Pin Atlas, select some text, advance to Beacon, shrink, then deliver a queued edit | In both implementations the active editor retired, the pin retained its ID and selection, and the edit changed Atlas. Editing the active field changed Beacon. Repinning rejected the old packet. |
| Change the expected compact parent before changing the declarations | The original local implementation failed with a missing pinned editor in the expected panel. Both passed after their respective one-line changes. |
| Pin and advance via AppKit accessibility, resize from 1040 × 610 to 480 × 610 points, then commit text through the pinned native field | Both preserved focus and the native three-character selection. The commit updated Atlas and preserved Beacon. Returning to wide retained both IDs. |
| Compare captures and inject a wrong handler | Each state was byte-identical between implementations. The wide capture also matched across revisions. Both wrong-handler variants failed the document-write assertion. |

The native check exercised the queue. The desk ran headless here and has [earlier AppKit coverage](../drawer/README.md). Physical input-method interaction and the full repository suite were outside this trial. The linker reported a 27.2 object with a 27.0 deployment target. The executables ran on 27.2.1.

## Trial plan

Use the existing draft desk and add a review queue. The desk's pin follows the selected document. The queue's pin holds one review while the primary editor switches to another. This difference tests whether the declaration can express two document lifetimes and two edit handlers.

1. Run the desk and queue with screen-local routing, then run both with a shared editor-slot implementation. Keep the original drawer comparisons reproducible.
2. On the queue only, move the compact pinned editor from the editor drawer to the review context. Verify that its identity, text and handler survive a resize and that the desk still routes its pin into its original panel.
3. Compare the actual source edits, extra concepts and failure modes. Exercise the queue in AppKit and retain representative captures. Keep human participation pending.

The [one-key document trial](bindings/README.md) reproduces the crossed writer with raw keyed children and tests two ways of making the author choose the document once.
