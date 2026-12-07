# Responsive editor lifetime trial

This implements slice 2 of planning commit `5f1c353`. The workspace uses Moxi's
production `App`, `HandlerHost`, text editor, event dispatch, layout containers,
and native renderer. The presentation adapter in [workspace.mojo](workspace.mojo)
is experimental and does not change the public API.

```sh
bash experiments/declarative-groups/responsive/check.sh
bash experiments/declarative-groups/responsive/check-native.sh
bash experiments/declarative-groups/responsive/run.sh
```

Run from the repository root. The first command exercises the headless workspace. The second opens a native
macOS window, exercises AppKit callbacks and field editor methods, and closes
the window. Pass an existing output directory to either check to capture the
four SVG frames or the native PNGs. The third opens the interactive workspace. Mojo
and the pinned Pixi environment are required; the native commands require macOS
and the Command Line Tools. `run.sh --build-only` builds without opening a window.

At 760 points and above, draft selection and detail occupy adjacent panes.
Below 760 points, **Switch pane** chooses draft selection or detail. Choose
**Atlas notes** or **Beacon notes** to edit a different document. **Move editor**
reparents the primary editor between the two wide panes. In narrow detail, it
occupies the available pane regardless of its wide placement. **Toggle duplicate**
adds or removes a second presentation of the selected draft.

## Lifetime policy

| Transition | Model text | Moxi editor state | Focus |
| --- | --- | --- | --- |
| Wide to narrow detail; explicit move | Retained | Same declaration path and ID; selection and marked text retained | Retained when the editor remains visible |
| Narrow detail to draft list | Retained | Declarations remain mounted; selection and marked text remain in the headless retained state | Moves to the first navigation button; showing detail does not restore editor focus |
| Add duplicate | Shared | New semantic scope and ID; fresh selection and marked text | Primary keeps focus for an addressed action |
| Edit one presentation | Both display current draft | The other editor reconciles an external text replacement, which clears its selection/composition | Existing focus remains |
| Remove duplicate | Retained | Duplicate state retired; remount gets a new ID | Falls back to navigation if it owned focus |
| Select another document | Per-document strings retained | Document key changes both editor paths; old instances retire | Old editor focus falls back to navigation |

The narrow layout keeps hidden declarations mounted, then omits their nodes from
the published view. This makes retention explicit rather than relying on a
coincidental positional slot. It also costs memory for hidden editors. This
bounded two-document experiment does not establish a general retention budget.

`deliver_visible` combines the host's lifetime gate with a published-view gate
before allowing queued text/IME to reach `App`. A hidden editor is still a live
declaration, so its lifetime gate alone is insufficient. Removed duplicates and
replaced document editors additionally fail the host's monotonic-ID gate.

Addressed `ActionEvent` checks preserve editor focus so a layout move can be
tested during composition. A physical click on a toolbar button is a focus
transition, and Moxi ends the previous editor's composition on blur. These are
different interactions and should not be conflated.

## Evidence and limits

See [the verification record](evidence/verification.md) for the tested checkout,
steps, results, artifact links, and native limitations. The checks establish
in-memory lifetime behavior. They do not implement persistence to disk, a
general responsive authoring vocabulary, arbitrary editor caching, or a public
split-view API. The native probe calls real AppKit entry points; it is not a
human test with a physical input method or candidate window.

The [drawer-and-pin comparison](drawer/README.md) runs the same responsive edit with direct Mojo, a typed editor, and a layout helper. It measures the cost of a second edit and exercises mistakes in identity and placement.
