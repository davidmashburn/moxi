# Moving a mounted editor into a drawer

A writer selects Atlas or Beacon from a list. On a wide window the draft opens beside the list. On a narrow window it moves into a bottom drawer. Pinning opens a second editor on the same text. A resize should carry the writer's selection with it. Focusing the copy should give the writer a separate selection and composition session.

## Which declaration would we use?

Start with direct Mojo and keyed scopes for a single field. Extract the editor body when it acquires repeated behavior. A byte count beneath both editors was enough to demonstrate the payoff of a shared body. There was little benefit here to making placement an editor abstraction.

| Surface | Lines of variant source | Where the presentation and document keys live | Add a live byte count to both editors |
| --- | ---: | --- | --- |
| [Direct Mojo](direct/drawer_surface.mojo) | 22 | Both scopes appear around each input. A separate function maps each outer scope to its panel. | Add one label beside each input, two sites. |
| [Typed editor](typed/drawer_surface.mojo) | 30 | The caller supplies the document once and a presentation key per use. The placement function still names the two presentation keys. | Add one label to the editor body. |
| [Layout helper](helper/editor_slot.mojo) | 51 | Each slot binds its presentation key to its wide and narrow destinations. Its mount method scopes the input to the current document. | Add one label to the mount method. |

Counts include imports and blank lines, and exclude the shared screen, layout, and checks. The helper's 51 lines include its [28-line caller](helper/drawer_surface.mojo). A local rendering function could also share the editor body. This experiment measured the typed version.

The [byte-count edit](footer.patch) was applied to disposable copies. After a length-changing edit in the narrow drawer and a document switch in the wide layout, the check looked for the updated count under each editor's actual parent. All three passed. No layout or routing change was required for this edit.

## What can go wrong?

- Reuse the primary presentation key for the direct copy and the host reports a duplicate identity when the user pins it. Pinning must create a separate presentation even though both editors write the same draft.
- Give the typed editor a constant document key and a document switch keeps the previous editor identity. The program builds. The lifetime check catches it when switching to Beacon, after ordinary resizing and pinning have succeeded.
- Give the helper's copy the primary drawer as its narrow destination and the program also builds. The two destinations take the same type. The missing editor in the pinned panel shows up in the narrow layout after pinning.

These are three injected mistakes, one per variant. Their detection demonstrates the value of exercising pin, resize and document switch together. It does not estimate how often authors make them. All three versions use the same host and its duplicate-key diagnostic. Closing the drawer keeps the editor mounted. The queue check tests visibility at delivery time, so closing and reopening is not a cancellation boundary. An application that needs hide to cancel pending input would need a separate rule.

## Verification

Run from this directory with the repository's locked Pixi environment. Native checks require a macOS graphical session. An optional directory argument to the native runner saves three captures per variant.

```sh
./check.sh
./check-native.sh
./check-footer.sh
python3 check-mistakes.py
```

The checks used the screen at commit `58522a3`, Mojo 1.1.0 (`8189361e`) and macOS 27.2.1 on December 7, 2026. The three declarations compile independently against the same [screen adapter](desk.mojo) and [draft model](../workspace.mojo).

| Scenario | Expected and observed for all three surfaces |
| --- | --- |
| Select text, start composition, queue an edit, then shrink the window | The headless primary kept its identity, focus, selection and composition. The queued edit replaced the selected character and updated the pinned copy. |
| Pin, unpin, then repin | A fresh copy had the same draft text and empty transient state. A packet for the removed copy was rejected on repin. |
| Close and reopen the drawer, then switch documents | The closed drawer lost focus and rejected the delayed edit through the check's visibility gate. Reopening and widening retained the editor ID. Switching documents invalidated the original packet, including after returning to Atlas. |
| Resize an AppKit window from 1040 × 610 to 480 × 610 points | The selected four characters stayed selected on the same primary editor. The draft list remained visible above the drawer. [Wide](evidence/direct/wide.png) · [Drawer](evidence/direct/drawer.png) |
| Pin through accessibility while text is marked, then focus and edit the copy | Marked text survived pinning. Focusing the copy cleared native marked text. An AppKit commit reached the shared draft and the primary editor. Closing released native editor focus. Reopening and widening preserved both IDs. [Pinned](evidence/direct/pinned.png) |

At each captured state, the PNG was byte-identical across the three surfaces. The native probe supplies the focused presentation ID to Moxi's existing native editor-key hook. Addressed accessibility actions and synthetic AppKit text composition were exercised. Physical IME candidate selection, pointer clicks during composition, and native rendering of the optional byte-count edit were outside this run. The linker warned that a Mojo object targets macOS 27.2 while the link target is 27.0. All three native executables ran on 27.2.1.

The [two-screen follow-up](../reuse/README.md) tests a pin that keeps its own document when the user advances to the next review.
