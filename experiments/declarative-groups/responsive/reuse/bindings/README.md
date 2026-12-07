# Binding a review editor to one document

Use a screen-local function that takes a presentation and one document. The caller can pin Atlas while editing Beacon without choosing a separate reader, caption or writer.

```mojo
mount_note(ui, model, ACTIVE, model.selected)
if model.pinned:
    mount_note(ui, model, REFERENCE, model.held)
```

The outer keyed scope distinguishes two presentations of Atlas. Inside it, the child key identifies the document. Advancing to Beacon replaces the active editor and keeps the pin alive. Removing and recreating the pin gives it a fresh control ID even when the document key is still Atlas.

## What each author can get wrong

| Surface | Document references in one pin declaration | Crossed-read/write attempt | Wrong single document |
| --- | ---: | --- | --- |
| [Raw child](raw/review_surface.mojo) | 3, one each for text, caption and routing key | Compiles. An Atlas pin can still display Atlas while an edit updates Beacon. After delivery, Atlas still contained `Add an example.` and Beacon contained `Add an example.?`, overwriting its own note. A separate mutation changed the displayed text while keeping the correct routing key. | Multiple choices can diverge. |
| [One-key function](function/review_surface.mojo) | 1 | Passing a second document to the function fails compilation. The function derives text, caption and routing key from its argument. | Passing the active document for the pin compiles. Switching reviews exposes the mistake. |
| [Typed binding](bound/review_surface.mojo) | 1 | Passing two documents to the binding constructor fails compilation. Its mount method calls the same one-key function. | Same failure when the pin is constructed with the active document. |

These counts describe the declarations shown. With raw `ui.child`, assigning a local variable can eliminate repeated mentions of `model.held`, but the text and routing key remain independently supplied arguments. The compiler verifies the wrapper's signature. The shared mount implementation and the route into the current model still need behavioral checks. [Mount function](note_mount.mojo) · [Child and write route](note_child.mojo)

The extra binding type adds a value that can be passed or stored. This queue consumes each binding where it is created. Passing a document to an editor shared by two parent types gave the type a concrete job. Mojo rejected a queue reference forwarded to a notebook, while two notebook instances still accepted each other’s references. [Two-parent trial](parents/README.md)

## Reproduce

Run these commands from this directory with the locked Pixi environment. The last command opens AppKit windows. Pass `--captures DIRECTORY` to retain PNGs for each surface.

```sh
python3 check.py headless
python3 check.py mistakes
python3 check.py native
```

| Scenario | Expected and observed |
| --- | --- |
| Pin Atlas, select its first character, queue a replacement, advance to Beacon, resize and deliver | All three declarations preserved the pin's identity and selection. Atlas became `Pdd an example.` and Beacon kept its original text. A subsequent active edit changed Beacon independently. |
| Pin Beacon, queue an insertion, advance to Atlas and deliver | The published fields showed their respective documents. Only Beacon acquired the exclamation mark. |
| Unpin Atlas and pin Atlas again | The new control had a different ID. The host rejected the old packet. |
| Inject independent wrong-read and wrong-route changes, extra document arguments and valid-but-wrong document choices | Two raw mutations compiled and failed the respective value assertions. Both extra-argument mutations failed compilation. Both wrong single keys compiled and failed the pinned display assertion. |
| Use accessibility to pin Atlas, focus it, select three characters, advance to Beacon, resize, then commit native text | All three surfaces kept the selection through the resize, wrote the native edit to Atlas and preserved Beacon. Returning to wide preserved both IDs. |

Verification on December 7, 2026 used the review queue from `bca6238`, the raw child and initial check from `5dcffdf`, and the accompanying one-key declarations and runners on macOS 27.2.1 with Mojo 1.1.0. The wide (1040 × 610 pt) and compact (480 × 610 pt) captures matched the queue evidence for each implementation. [Wide capture](../evidence/wide.png) · [Compact capture](../evidence/compact-after.png)

The native probe drives AppKit accessibility and text insertion. Physical input methods, arbitrary document deletion and recreation, and the full repository suite were outside this trial. Human participation remains pending.

## Trial plan

Start with a keyed `ui.child` on the existing Atlas and Beacon review queue. Keep the presentation key separate so two editors can show Atlas at once. Queue an edit to the pinned Atlas field, advance to Beacon and deliver it. Verify both documents, then remove and recreate the same Atlas pin and try delivering its old input.

Try supplying the correct read and a conflicting child routing key. If it compiles, compare a screen-local one-key function with a typed one-key binding. Count the independent document choices at each authoring site. Attempt the same mistake on each surface, check what happens when the one supplied key itself is wrong, and run the working variants through the existing native queue check.
