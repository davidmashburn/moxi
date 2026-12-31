# Accessibility and native-widget contract

Moxi keeps accessibility data in the view tree and lets each platform publish
that data through its native API. The portable contract is intentionally more
precise than display text: each `Semantics` node has stable identity, a role,
label, value, hint, bounds, enabled/focused/selected state, explicit
checked/expanded state, optional numeric range metadata, and action bits.

## Portable semantics

Use the view setters when application state changes:

```mojo
node.set_accessibility_label("Playback volume")
node.set_accessibility_value("value 42")
node.set_accessibility_value_range(0.0, 100.0, 42.0)
node.set_checked(True)
node.set_expanded(False)
```

`set_accessibility_value_range` is the machine-readable path. The string
value remains useful to screen readers that want a localized description, but
native adapters do not need to parse it. `ProgressControl` publishes a
`0..1` range, `SliderControl` publishes its configured minimum/maximum/current
value, and checkbox/switch/tree/combo/dialog controls publish their boolean
state explicitly.

`AccessibilitySnapshot.is_valid()` checks duplicate ids, missing parents, and
cycles. `NativeWidgetRegistry` mirrors the same metadata for platform
presenters, so a visual widget and its accessibility node cannot silently
drift at the registry boundary.

## macOS AppKit bridge

`MacOSRenderer.update_accessibility()` rebuilds a bounded AX hierarchy for the
current laid-out frame. The AppKit bridge provides:

- stable `moxi-<id>` identifiers and parent/child navigation;
- visible-child and selected-child collections for nested list/table/tree/tab
  presenters;
- roles, labels, help text, bounds, enabled/focused/selected state;
- explicit value behavior for toggles and scalar controls, including min/max;
- dialog role/hidden state follows its open/expanded semantic state;
- AXPress, AXPick, AXIncrement, AXDecrement, AXExpand, and AXCollapse;
- AX activation keeps the stable semantic target on the backend event instead
  of converting it into a coordinate click;
- single-line text nodes accept settable `AXValue` assignments as targeted
  replacement events, including Unicode values;
- value-change notifications for text, toggle, disclosure, and scalar-range
  changes, plus selected-child and focused-element notifications;
- nested hit testing that prefers the deepest control under the pointer.

An accessibility object can send input only while its window publishes that
object for its ID. Reordering a retained control preserves its identity. If a
control disappears and a new one takes its ID, focus, value and action requests
on the old object have no effect. This check happens when the callback runs.
It does not cancel events already queued by a live control.

The macOS SDK used by older deployments has no distinct switch role, so Moxi
uses the interoperable checkbox role with a precise `switch` role description.
This preserves compatibility while keeping the control distinguishable to
assistive technology.

## Native widget fidelity

The AppKit presenter remains custom-drawn so it can consume retained Moxi
commands without owning platform handles. The collection controls now expose
distinct visual affordances: combo open direction, selected list rows, table
headers/grid/selection, tree disclosure and branch state, menu checkmarks,
dialog title chrome, tab selection, and a canvas grid. These visuals are fed
by the same semantic selected/expanded flags used by AX.

AppKit uses an `NSTextField` field editor for focused single-line inputs.
For a focused wrapped input, the [multiline editor](../native/macos_source_editor.inc)
places an `NSTextView` inside an `NSScrollView`. AppKit handles editing,
selection, scrolling and composition while Moxi owns the value and rebuilds
the view. The canvas still implements `NSTextInputClient` for text events
directed to the canvas itself. See the [desktop evidence](support-matrix.md#desktop-host-evidence)
for open IME and screen-reader checks.

This is semantic/native depth for the macOS slice, not a claim of complete
platform-native behavior. Editable table cells, menu tracking, system dialog
modality, and native ownership for every collection control remain platform
work. The contract tests assert portable state and native sources compile with
warnings as errors; device-level screen-reader automation is still a release
follow-up.

## Linux GTK4 AT-SPI bridge

The retained GTK presenter publishes the semantic hierarchy through invisible
GTK accessibility proxies positioned at Moxi's published bounds. GTK owns the
AT-SPI transport; Mojo owns layout, values and actions. The external client in
`native/tests/linux_services_check.py` verifies parent relationships, roles,
hints, enabled/checked/selected state, Unicode text, caret and selection,
keyboard focus, window-relative bounds and activation through the desktop
registry. Activation enqueues an addressed Mojo `ACTION` event.

GTK 4.14 maps disabled state to AT-SPI `SENSITIVE` and supplies window-relative
component coordinates; its backend returns zero origins for screen coordinates.
These limits follow the upstream
[state mapping](https://github.com/GNOME/gtk/blob/4.14.5/gtk/a11y/gtkatspicontext.c)
and [coordinate conversion](https://github.com/GNOME/gtk/blob/4.14.5/gtk/a11y/gtkatspicomponent.c).
The external checks establish transport and observable behavior, not spoken
screen-reader traversal. Orca, Wayland and editable-text mutation through AT-SPI
remain separate acceptance work.

## Browser ARIA bridge

`native/hosts/moxi_web_host.mjs` exposes the same snapshot as
`host.updateAccessibility(nodes)` or an array of node objects. Pass an
optional `accessibilityTarget` DOM element to the constructor to create a
managed, positioned ARIA layer. Without a DOM (for example in a worker or a
Node test), the snapshot is still retained and the pure
`accessibilityAttributes(node)` mapper remains available.

The bridge maps roles, names, descriptions, checked/selected/expanded state,
numeric ranges, disabled state, focus order, and bounds. Enter/Space and
arrow-key activation call `callbacks.accessibilityAction(id, action)` using
the same action bits as `Semantics`. The layer is removed by `stop()`.

## iOS and Android host bridges

The iOS host exposes virtual `UIAccessibilityElement` objects through
`moxi_ios_host_set_accessibility_node()`. It preserves parent/child order,
screen-space bounds, labels, values, hints, checked/selected state, adjustable
range traits, focus notifications, and activation/increment/decrement callbacks.
The simulator demo publishes a small tree so the bridge can be inspected with
VoiceOver when run in an iOS simulator.

The Android host exposes a virtual `AccessibilityNodeProvider` without an
AndroidX dependency. The provider supports virtual hierarchy, bounds, class
roles, labels/hints/values, checkable state, accessibility focus, hover
exploration, click/adjust actions, and `ACTION_SET_TEXT`; actions cross the
NDK callback boundary as scalar target/action pairs. Its demo nodes are a
host-artifact contract test; wiring a Mojo WebAssembly/mobile runtime to
publish live snapshots remains separate work.
