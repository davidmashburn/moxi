# Routing an edit between two open notebooks

**Use one fresh notebook ID per opening in this host.** Allocate it when the notebook opens, keep it through switches and reorders, and pair it with the page key in any saved reference. The shelf looks up that ID among its open notebooks before applying a write. The same ID keys the containing pane in Moxi. Each child editor needs only its page key.

```mojo
self.west = Notebook(self.openings.open(WEST), "New West")
self.remembered = self.west.page(DraftKey.BEACON)
```

The simplest working allocator needed one counter on the shelf. The alternative `MountKey(slot, generation)` also worked and kept the slot visible in the key. It required a generation counter for each slot. The declarations and routing code were identical for all three choices. [Shared notebook and shelf](shelf.mojo) · [Fresh ID](fresh/opening_policy.mojo) · [Slot and generation](generation/opening_policy.mojo) · [Bare slot](slot/opening_policy.mojo)

## What survived replacement?

West and East both had Atlas and Beacon. Before changing the shelf, the check queued an exclamation mark for West Atlas and saved a reference to West Beacon. It inspected the delivery results and all four page values.

| Operation | Bare slot | Slot and generation | Fresh opening ID |
| --- | --- | --- | --- |
| Switch to East, moving West below it | Both writes reached West | Both reached West | Both reached West |
| Close West, publish a frame, reopen its slot | Queued input was rejected. The saved reference marked the new Beacon page | Both rejected | Both rejected |
| Replace West in one published frame | Both writes reached the replacement | Both rejected | Both rejected |

In the last bare-slot case the editor also reused the old caret. West Atlas originally contained `West Atlas.` and the replacement started with `New West Atlas.`. The queued character produced `New West At!las.`. This is how an apparently harmless change from two updates to one can turn a rejected keystroke into a write to another notebook. The saved application reference was independent of the control's lifetime and needed its own lookup in all cases. Newly captured input and references worked on each replacement. [Headless scenarios](instance_check.mojo)

These IDs are local to one shelf. The trial treats close as retirement. Cross-window transfer, persistence across process restarts and resuming a saved reference after reopening the same file would require a separate identity contract.

## Reproduce

Run both checks from this directory.

```sh
bash check.sh headless
bash check.sh native
```

The headless command runs the same scenarios with all three allocators. The bare-slot assertions reproduce the wrong writes so that an unexpected change in behavior fails the check. The native command uses the fresh-ID allocator. An optional PNG path captures the focus and reorder state.

On December 7, 2026, using macOS 27.2.1 and Mojo 1.1.0, the AppKit probe opened a 540 × 720 pt window, focused West Atlas and selected three characters. Switching notebooks moved the same field below East and preserved the native selection. Committing text changed West Atlas only. One-frame replacement retired queued input and the saved Beacon reference. Closing and reopening West again allowed fresh native input and a fresh reference to update the new pages. The full repository suite, physical input methods and the other two allocators in AppKit were untested. Human participation remains pending. [Native probe](instance_native.mojo) · [Reordered window](reordered.png)

## Trial plan

Give two notebooks an Atlas page and a Beacon page in one Moxi host. The editor choice needs to survive switching the active notebook while both are visible. Closing a notebook retires that opening, even when a replacement uses the same display slot and page names.

Compare three ways to identify a notebook alongside its page key: a reusable slot, a slot plus its opening generation (`MountKey`), and an integer allocated once per opening. Use the same notebook pane and actions with each. Exercise both a queued control event and an application-held page reference, since a reference can outlive the control that created it.

Check a switch that reorders the two notebooks, close then reopen with an intervening render, and replacement within one render. Inspect all four page values and whether delivery succeeded. Exercise the preferred working declaration in AppKit. Record what must be allocated, what authors must pass, and which mistakes reach the replacement. Human participation stays pending.
