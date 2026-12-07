# Print settings authoring trial

A print settings form tests whether a typed tree earns its overhead on a screen with ordinary controls, a Boolean binding and no repeated rows. Two-sided printing and Add copy form the [baseline](https://github.com/davidmashburn/moxi/commit/3c7f3b8). The [follow-up edit](https://github.com/davidmashburn/moxi/commit/3b50014) inserts Flip on short edge between the two-sided checkbox and the copy count. The binding preference belongs to the model and survives a switch back to one-sided output.

| Whole surface file | Baseline | With the optional control | What the edit required |
| --- | ---: | ---: | --- |
| [Direct Mojo blocks](blocks/surface.mojo) | 340 bytes | 514 bytes | An ordinary if and an explicit identity scope around the new checkbox. |
| [Typed Mojo calls](calls/surface.mojo) | 449 bytes | 602 bytes | A keyed When containing a Checkbox, and 14 new lines in the generic node library to implement When. |

Both use the same model, bindings and production host. Counts include imports and whitespace. The typed adapter grew from 42 to 56 lines. Its nodes are parameterized by screen, whereas the older draft group's nodes were tied to its model and document context. The calls form needs an explicit screen type on a plain Label because its text cannot identify the owner. No print-specific node was needed.

**Two different ways to get a small edit wrong.** With the scope removed from a temporary copy of the blocks surface, the first duplex toggle exited with `control kind changed: /p2`. The binding checkbox took the position previously occupied by the copy count. The keyed When handles mounting correctly, but Mojo constructs its child before calling When. In the [evaluation probe](evaluation_check.mojo), a lookup available only in duplex mode raises even when When is hidden. An ordinary if skips that lookup. Both show the long-edge value in duplex mode. Authors using a value tree must guard a partial lookup before constructing its node.

## A scope for direct calls

Both the draft group and the form now use the same [KeyedScope](../keyed_scope.mojo). The form writes an ordinary `if settings.duplex`, then `with KeyedScope(ui, "binding"):` around the checkbox. The block surface grew from 514 to 536 bytes including the import. The scope balances entry and exit on the original UI, including when control leaves through a return or an error. A [separate check](scope_check.mojo) verifies nested paths, skips an unavailable lookup on early return, and confirms that a sibling after a caught error occupies the expected root position.

The native presses were repeated on both surfaces after the change. Both captures matched the retained PNG byte for byte.

## Moving or duplicating a command

The [placement check](placement_check.mojo) renders Add copy in a toolbar, a footer, or both. The typed surface constructs one Button per render and can emit it twice. The direct surface calls the same helper at either site. Both use the same child key and bind to the same model method.

- **Move directly.** After removing the toolbar button and mounting the footer button, the footer had a fresh ID. The toolbar’s captured command and queued press were both rejected. A fresh footer command incremented the count once.
- **Overlap before moving.** With both buttons present, they had distinct IDs. Removing the toolbar preserved the footer ID. The footer’s pending command and press were accepted, and the toolbar’s were rejected. Restoring the toolbar created another fresh ID and left the original input retired.

The key belongs to its parent scope. Sharing the declaration is useful for editing a label or handler once. It gives each mounted copy its own input lifetime. For an editor that must keep selection while changing panes, the [responsive trial](../responsive/README.md) kept the same presentation identity and changed its placement.

The [AppKit check](placement_native.mojo) issued accessibility presses to both controls in a 480 × 420 pt native window, removed the toolbar, rendered again, and only then drained the native queue. Both original target IDs arrived exactly once. Only the footer press incremented the count. Both authoring surfaces passed on macOS 27.2.1 on December 7, 2026, using the placement fixture from `82874f6`. The test controls the queue order explicitly. Physical-device timing and other native backends remain unverified.

## Verification

Run from this directory with the pinned Pixi environment.

```sh
bash check.sh
bash check-native.sh
```

- Headless, both surfaces passed. Capture Add copy, show the binding, select short edge, queue input for the binding, hide it, and show it again. The old binding input was rejected while hidden and after remount. The preference survived. Add copy retained its identity and the original queued action incremented the count once.
- Native AppKit, macOS 27.2.1, December 7, 2026. At 480 × 420 points, accessibility presses enabled duplex, selected short edge, added a copy and disabled duplex. The binding disappeared and the count reached two. Both surfaces produced byte-identical captures after adding a copy. [Native capture at 2×](evidence/duplex.png). Set MOXI_LIFECYCLE_CAPTURE_DIR to an absolute directory to save a capture per surface.
- The native link emitted a 27.2 versus 27.0 deployment-target warning. These checks cover an in-memory form on this macOS version, with no printer interaction. Other platforms, physical input and the full repository suite were outside this run.
