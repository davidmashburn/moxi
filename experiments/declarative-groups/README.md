# Four ways to author the same Moxi group

A workspace owns a saved document and two keyed groups of local drafts. Each
group has collapsible details, a dirty-only filter, and a pinned editor. Pinning
a draft can put two editors for the same draft on screen. Group actions can
arrive after a reorder, filter change, or remount.

For the design decision and a worked input-lifetime example, see the [authoring guide](AUTHORING.md).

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

The [same-kind reorder check](reorder_check.mojo) exercises a quieter failure. Queue a press for Add copy and capture its command, then swap Add copy and Preview. Under positional identity, both deliveries succeed: the queued press runs Preview and the captured command runs Add copy. With one stable key per command, both run Add copy. A key on the toolbar alone would leave its two children positional. Use a stable key at the level that moves. The [cross-parent trial](print-settings/README.md#moving-or-duplicating-a-command) found the limit of that rule. Emitting the same keyed Button under a different parent created a new input lifetime. Emitting it in both parents created two independently addressable controls.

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
rename a shared fragment button once, and reject six malformed recipes. At the four-surface baseline, in a
separate Marko probe, the installed official HTML and DOM compilers accepted
`<for|draft| of=input.drafts by="id"><p>${draft.title}</p></for>` with zero
diagnostics. Moxi's [Marko translator](../tags-authoring/compile.cjs)
rejected it at line 1, column 1 with `Unsupported tag structure`.

The four-surface check exercises the existing single-column host. The follow-up
trials below exercise native windows, layout changes and live file reload.

## Workspace trials

The [plan](https://github.com/davidmashburn/moxi/blob/5f1c353/docs/design/declarative-workspace-trials.md)
was published before implementation. Each trial isolates a different design decision.

| Decision | What the trial established |
| --- | --- |
| [Live toolbar recipe](live-toolbar/README.md) | A running window accepts a renamed or reordered command and preserves its identity. Changing the action under the same recipe key retires the old command. An invalid file shows a diagnostic while the previous commands and shortcuts still work. |
| [Responsive editor lifetime](responsive/README.md) | Moving a visible editor can preserve selection and composition. Two editors can share draft text while owning separate input state. On macOS, the reused native field editor also needs the focused presentation's identity to clear marked text when focus switches to the duplicate. |
| [Drawer and pinned editor](responsive/drawer/README.md) | Three declarations produced identical native captures. A shared editor body reduced a live byte-count edit from two sites to one. The layout helper still allowed a copy to land in the wrong panel. |
| [Placement across two screens](responsive/reuse/README.md) | Moving a compact pin took one queue declaration edit with local routing or a shared slot. Both accepted a pinned editor bound to the active document’s writer. |
| [One-key document binding](responsive/reuse/bindings/README.md) | A local function takes one document for the text, caption and write route. Raw keyed children allow those choices to diverge. A typed binding gave the same protection in this queue. |
| [An editor shared by two parents](responsive/reuse/bindings/parents/README.md) | Typing a document reference to its parent caught a queue selection passed to a notebook. Two notebook instances could still exchange references and edit the wrong page. |
| [Two open notebooks](responsive/reuse/bindings/instances/README.md) | A fresh opening ID kept queued edits and saved page references with their notebook. Reusing a slot let a replacement inherit the former editor’s caret and receive its keystroke. |
| [Bookmarks between windows](responsive/reuse/bindings/transfer/README.md) | Two windows assigned the same editor ID. A local page reference edited the wrong book, a queued edit was rejected, and a bookmark by catalog ID reopened the intended page after a rename and restart. |
| [Three edits to the existing editors lesson](editors-lesson/README.md) | Direct calls handled a conditional action and a movable pin. A position-based write route compiled and edited the wrong draft after Reverse. |
| [Named slots](slots/README.md) | A saved recipe can supply a second command and replace the empty state while inheriting a working editor. Typed Mojo still owns draft state, slot selection and action delivery. |
| [Keyed Marko drafts](../tags-authoring/README.md) | The translator lowers a bounded loop over literal records to keyed Moxi children. Delayed edits follow the surviving row after reversal and are rejected after removal. Native accessibility presses reversed the rows and removed Beta in a 620 × 800 pt macOS window. [Captured result](../tags-authoring/evidence/keyed-reverse-remove.png) |
| [Unassisted authoring trial](slots/TRIAL.md) | Both starting surfaces and private completed variants were checked against the same task. Human participation is pending. |

A conditional warning exposed a practical difference between the authoring
surfaces. In an initial Mojo blocks attempt the warning took the positional
identity of the following button. The host rejected the change of control kind.
Scoping the conditional child fixed it. The call-data compiler can emit that
scope automatically because it sees the conditional in the recipe.

These results favor stable presentation keys for active editors and explicit
command lifetimes in a live recipe. They leave the choice of default authoring
syntax open. The trials cover small fixtures on macOS and headless Moxi.
Browser behavior, large collections and unassisted author preference remain open.

## Authoring recommendation

Use direct Mojo UI calls and ordinary control flow as the starting point for forms. Use typed node values where authors actually reuse or compose a subtree. The [print settings follow-up](print-settings/README.md) narrowed the earlier recommendation to default to typed trees. Use call-shaped data when saving or reloading a recipe is a feature. This is a design judgment from the implementation and edit probes. The pending human trial measures discoverability separately.

- **Conciseness.** At the four-surface baseline the group took 609 bytes in call-shaped data, 675 in XML, 914 in typed calls, and 1,676 in blocks. These are whole author-written surface files. The baseline blocks defined their scope helper locally, whereas calls import 62 lines of node machinery and the data surfaces share a 134-line compiler plus the node machinery. The numbers measure the cost of declaring another screen with this vocabulary. They say little about adding a new primitive.
- **Simplicity.** In typed calls a button is a value, reuse is a local variable, and its handler is a Mojo method reference. Blocks earn their extra code when the interesting part is which rows exist and how their input is routed. The loop, predicate, row key and route appear together. A specialized node such as DraftRows compresses that decision for callers, but its implementer still needs to understand it.
- **Predictability.** Renaming a label should change the label alone. Reordering a draft should preserve the draft's editor. Replacing Apply with Revert should retire captured Apply input. These expectations held when the runtime had the right keys. Stable position alone allowed the old Apply to run. Inserting an optional warning also collided with the following button in the first blocks attempt. Make conditional scopes automatic in higher-level constructs and make the presentation key visible where authors repeat or duplicate a stateful control.
- **Saved recipes.** Call-shaped data earns its compiler when people edit a saved toolbar or fill established slots. A recipe change could add Close and customize the empty state while inheriting the editor. Introducing a domain operation crosses the vocabulary boundary into Mojo. XML produced byte-identical Mojo for the group and cost slightly more source. Its case depends on a consumer that needs XML tooling.
- **Marko and HTML.** Marko expresses local and shared bindings compactly. Its bounded keyed-list probe also shows the cost of offering a familiar language in part. A loop can compile with the official tools while falling outside the native translator's supported forms. Choose Marko if supporting its semantics becomes a project goal. The XML experiment establishes no result about HTML layout, CSS or the DOM.

Confidence is moderate. Typed calls made the group declaration smaller, while direct UI calls were shorter on the print form and an ordinary if guarded a conditional lookup. Both screens exposed positional-identity hazards. The [shared keyed scope](keyed_scope.mojo) now passes the group and print-form checks, including early return and error unwinding. The blocks group surface is now 1,351 bytes plus the 533-byte helper shared with the form. Evidence from a screen that rearranges reusable subtrees at runtime could shift the balance toward typed values. Human participation remains pending.
