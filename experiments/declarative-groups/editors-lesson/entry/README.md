# Mount one keyed entry

Keep this helper experimental. It saves a pin-specific route on the editors lesson. The grouped workspace already selects pinned and visible rows through the same collection renderer, and its filtered details still need that renderer. Two working callers gave different answers about whether the abstraction simplified the screen.

```mojo
keyed_entry["editors", Editor](ui, self, NoneType(), key=self.pinned.value())
keyed_entry["drafts", Draft](ui, group, document, key=group.pinned_key)
```

The helper looks up the named field and mounts the child matching the key. At delivery, it resolves the same field and key on the live parent and passes the current context to the action. A missing entry emits no child. The caller owns the presentation scope and any surrounding caption. Both calls spell out the child type. The compiler checks it against the field and checks the child context against the host context. Lookup scans the collection. [Implementation](projection.mojo)

| Screen | What changed for the author |
| --- | --- |
| [Keyed editors lesson](editors.patch) | Removed the pin-specific route and search loop. The patch adds four lines and deletes nine, including imports. The pin still chooses a key and a placement. |
| [Grouped draft workspace](surface.patch) | Replaced one filtered-row call with one projection inside the existing path scope. Three lines added, one deleted. The details list still uses the original write route. |

### Which mistakes survive?

- **Independent write key.** An attempted `write_key=` argument failed compilation. With the current parent, the pin declaration has one choice of entry for both reading and delivery.
- **Wrong selector.** Selecting the first visible key compiled. Reverse changed the pin from First to Second and retired the queued edit. Fresh input updated Second in both presentations. The application picked the wrong draft, but the pin displayed the draft it edited. [Selector probe](wrong_selector.mojo)
- **Wrong owner.** Passing a different group of the same type compiled too. Two groups both had entry key 1. The pin read “Other first” while its action edited the live Alpha group. Rendering again showed “Other first”. A shared field name and key do not establish that the render argument is the action receiver. [Owner probe](wrong_owner.mojo)

The narrower signature removes the original independent route choice at a normal call site. I would revisit a public API if another real caller can drop a route and the API can take the render owner from the host. This experiment provides no evidence about the cost of changing host ownership.

### Verification

Run these commands from this directory. The runner patches temporary copies of both surfaces and uses the production host.

```sh
bash check.sh headless
bash check.sh mistake
bash check.sh owner
bash check.sh native
```

On December 7, 2026, against base `f9f5301`, both existing behavior checks passed. In the grouped screen a captured pinned Apply saved the correct Alpha draft after reversal. Beta then changed the document. Alpha’s captured Revert read the new title and changed only the pinned Alpha draft. Removing that key and adding a new entry left the pin empty and rejected both captured actions. [Context and missing-key check](context_check.mojo)

In the 520 × 740 pt AppKit lesson window on macOS 27.2.1, reversing the list and moving the pin retained native selection. A native edit updated both copies and preserved the sibling. Clearing and resetting still worked. The PNG captured after the edit matched the previous lesson capture byte for byte. The grouped workspace was exercised headlessly. The full repository suite and other backends were untested. Human participation remains pending. [Native check](../lesson_native.mojo) · [Verified capture](../after.png)

## Plan

Try one field projection with a collection field name and one entry key. Derive both the rendered child and the write destination from those inputs. Keep presentation scope at the call site. Compare the original pin in the keyed editors lesson with the pinned draft in the grouped workspace, where actions also receive a mutable shared document.

Run both existing behavior checks, the AppKit lesson flow, and a deliberately wrong-key edit. Check what the caller can still express, whether a missing key renders anything, and which routes and lookups the author can remove. Use those results to decide whether a public helper earns its cost.
