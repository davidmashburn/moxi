# Passing an editable document to a reusable editor

Use a plain `DraftKey` when the parent chooses and mounts its own document. When a child can receive document choices from different screen types, `DocumentRef[Owner]` catches a mistake the key alone accepts. The reference stores one key. The receiving screen supplies the storage.

The same editor ran against a review queue with two named fields and a notebook with a list of pages. Each parent supplied its existing read and save methods and a caption function once. Both declarations then passed one document to the editor. The typed version also named the owner when producing each reference. The editor used the same mount, route and text input for both versions. [Plain declarations](plain/review_surface.mojo) · [Typed declarations](typed/review_surface.mojo) · [Shared editor](shared_editor.mojo)

## What happens when a parent forwards the wrong choice?

The notebook had Beacon open. Each mistake supplied Atlas, then the test delivered an exclamation mark and inspected both stored notes.

| Input to the notebook editor | Plain key | Parent-typed reference |
| --- | --- | --- |
| Atlas selected by the review queue | Compiled and edited the notebook’s Atlas page | Mojo rejected the conversion from `DocumentRef[ReviewQueue]` to `DocumentRef[Notebook]` at the mount call |
| Atlas selected by a different notebook | Compiled and edited the receiving notebook’s Atlas page | Same result. Both notebooks have type `Notebook` |
| Extract the queue reference’s key and construct a new notebook reference | The key already carries no owner information | Compiled and edited the receiving notebook’s Atlas page |

In every misdirected write, Atlas ended as `Notebook Atlas.!` and Beacon stayed `Notebook Beacon.`. The editor read and wrote the same page throughout. What went wrong was the parent's choice of page. A parent type preserves where a selector came from only while callers forward that typed value intact. The [notebook instance trial](../instances/README.md) tests a reusable slot, a slot and generation, and a fresh opening ID against delayed writes after replacement.

## Verification

From the enclosing `bindings` directory, run the three suites.

```sh
python3 check.py --parents headless
python3 check.py --parents mistakes
python3 check.py --parents native
```

On December 7, 2026, the headless check exercised both parents in each variant. The notebook rendered the Beacon caption and text and saved to its Beacon page. The queue delivered delayed edits in both pin directions, kept active and pinned writes separate and rejected an old packet after the same document was pinned again. [Headless check](parent_check.mojo)

The AppKit check focused the pinned Atlas field, selected three characters, switched the active review to Beacon and resized from 1040 × 610 to 480 × 610 pt. Both declarations preserved the selection, committed native text only to Atlas and kept both editor IDs on the return to wide. The queue’s wide and compact captures matched the retained images byte for byte. The notebook was exercised headlessly. Physical input methods and the full repository suite were outside the trial. [Wide capture](../../evidence/wide.png) · [Compact capture](../../evidence/compact-after.png)

## Trial plan

Mount the same editor from the review queue and from a second parent whose Atlas and Beacon notes live in different storage. Keep the editor independent of either screen. Try passing a plain `DraftKey` and passing a document reference typed to its parent. Keep the storage adapters and mounted editor equivalent so that a difference in routing cannot win the comparison by itself.

Exercise delayed edits, switching documents, same-document repinning and the native queue resize. Forward a document choice made for the other parent and a wrong choice from the correct parent. Record which errors compile, which show up in the model and what each parent has to declare. Use the result to decide where a binding earns its type. Human participation stays pending.
