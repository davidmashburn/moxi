# Four ways to author the same Moxi group

A workspace owns a saved document and two keyed groups of local drafts. Each
group has collapsible details, a dirty-only filter, and a pinned editor. Pinning
a draft can put two editors for the same draft on screen. Group actions can
arrive after a reorder, filter change, or remount.

Read the four author-written views, then run
`bash experiments/declarative-groups/check.sh` from the repository root.

| View | How to change the screen | Where composition lives |
| --- | --- | --- |
| [Nested Mojo calls](calls/surface.mojo) | Construct a typed value and emit it | A button value can be used in two sections. A heterogeneous tuple stores the fixed children. |
| [Mojo blocks](blocks/surface.mojo) | Emit controls inside keyed scopes using ordinary control flow | A helper emits the same button twice. A row helper iterates the collection with a supplied predicate. |
| [Call-shaped data](data/group.calls) | Edit literal calls, attributes, fragments, and references | The compiler checks the vocabulary and resolves references to earlier fragment definitions. |
| [XML tags](data/group.xml) | Edit elements and attributes describing the same recipe | Tags use the same validation and code generator as call-shaped data. |

All four deliver actions to the current model through the production
`HandlerHost`. Each draft has a collection key, while the pinned and details
sections give its two possible presentations separate editor identities. The
shared model owns filtering, pinned-key selection, and action routing. Changing
the filter predicate updates both data syntaxes through their binding to the
same Mojo method. Changing a group layout or moving a fragment is a source
edit to the view alone. The data recipes compile ahead of time.

## What the author pays for

**Nested calls.** Mojo infers the heterogeneous child types. Reusing a fragment
is ordinary value reuse. A runtime-length collection needs a renderer such as
`DraftRows` because its length cannot be encoded in the static tuple. Its keyed
iteration is in [view_nodes.mojo](view_nodes.mojo). A prior negative probe
passed a bare string as a section child. The compiler highlighted the containing
call and named the failed Item constraint in a note.

**Blocks.** The loop, filter and child key are visible in the same function.
Calling the same helper in two scopes is enough to reuse a subtree in this
example. The context manager balances the scope around calls on the original
mutable UI. An earlier attempt returned a reference from `__enter__`; a plain
`as section` binding populated a copy and left the groups empty.

**Data.** The call reader walks a restricted expression AST. The XML reader
builds the same nodes from elements. Neither executes application expressions.
The [compiler](data/compile_view.py) resolves a fixed vocabulary of model
bindings and generates typed Mojo. It compiles each fragment once and uses that
value at each reference. The implementation accepts only this group's controls,
predicates and handlers. Adding a new domain action requires exposing a binding.
Neither data format implements HTML document flow, CSS, or a general collection
language. The row projection scans the drafts even for a single pinned key.

**Identity when a command changes.** A separate
[command replacement probe](identity_check.mojo) captures Apply and replaces
it with Revert before delivery. With both buttons in the same positional slot,
delivery succeeds and runs the captured Apply. Giving the two commands
different keys retires Apply and rejects the captured action. This matters to
any future editable toolbar or live recipe loader. The group examples use
stable positions for fixed commands and distinct keyed scopes for independently
mounted presentations.

## Verification

Local macOS headless run, December 7, 2026, base `dedf1d0`, Mojo 1.1.0
(`8189361e`), synthetic groups Alpha and Beta, 600 × 1100 app bounds.
The [runner](check.sh) generates both external sources into a temporary
directory, compares their generated Mojo byte for byte, and compiles and runs
the [behavior check](check.mojo) separately against all four surfaces.

| Action | Expected and observed for each surface |
| --- | --- |
| Focus a draft, reverse both group and draft order, then type without specifying a target | The focused editor retained its ID and the edit reached the moved draft. |
| Capture Alpha's Revert, save from Beta, then deliver Revert | Both Alpha drafts took the latest saved title. Keys, order, Beta, and the saved document stayed intact. |
| Filter a clean sibling, then use the footer to revert the remaining dirty draft | The survivor kept focus until the revert made it clean. It then disappeared from the filtered view. |
| Collapse, use the header, and reopen | The header remained usable. Remounted controls received fresh IDs and rejected retired actions and queued text. |
| Edit the pinned copy, collapse the details, edit again, reopen, then switch pins | Distinct editors shared text. Pinned focus survived collapse. The reopened detail showed the new text. The stale pin event was rejected and the other presentation kept its identity. |
| Revert an empty group and then append a draft | Empty stayed empty. The fresh draft kept its key and adopted the current saved title. |

The [compiler checks](data/check_compiler.py) also compare the parsed documents,
rename a shared fragment button once, and reject six malformed recipes. In a
separate Marko probe, the installed official HTML and DOM compilers accepted
`<for|draft| of=input.drafts by="id"><p>${draft.title}</p></for>` with zero
diagnostics. Moxi's [Marko translator](../tags-authoring/compile.cjs)
rejected it at line 1, column 1 with `Unsupported tag structure`.

The check exercises the existing single-column host. Native-window input,
browser rendering, live recipe reload, large-list performance, and independent
human authoring trials remain unverified.
