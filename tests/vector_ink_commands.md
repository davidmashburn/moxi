# Opt-in ink keyboard commands

`native/ios/MoxiInkCommands.{h,m}` supplies a UIKit responder command helper for
iOS and Mac Catalyst 15+. It installs nothing automatically. The default mask
is zero and there is no app-specific control ID
or Mojo state pointer in the helper. `native/hosts/moxi_ink_commands.h` supplies
opaque shortcut slots, mask validation and an optional 64-byte raw-key latch.
[The portable application](../examples/mobile/vector-editor/shortcuts.mojo)
declares its bindings. The recording host compares them with the independent
[test expectations](vector_shortcuts.h).

## Integration

Keep one helper per window and retain it on the existing owner controller.
Pass the view that actually becomes first responder. In the current iOS host
this is `(__bridge UIView *)self.host`, a `MoxiIOSHostView`/`MTKView` that permits
first-responder status. `self.canvas` is the paint-only `MoxiCanvas` and does not
currently permit first-responder status. The host's focus attempt during
creation precedes window attachment; request focus after an intentional canvas
interaction, and check the returned result. Do not request focus every frame.

The owner adopts `MoxiInkCommandTarget` and forwards these three methods:

```objc
- (NSArray<UIKeyCommand *> *)keyCommands {
    return [self.inkCommands commandsAppendingTo:[super keyCommands]];
}
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(moxiPerformInkCommand:))
        return [self.inkCommands canPerformCommand:sender];
    return [super canPerformAction:action withSender:sender];
}
- (void)moxiPerformInkCommand:(id)sender {
    [self.inkCommands performCommand:sender];
}
```

The compiled owner example is `CommandTestOwner` in `vector_ink_commands.m`.
Initialize with `initWithCanvas:handler:`. Register each portable declaration
with `addBinding:title:` once per window. Deliver its slot through
`MOXI_APP_SHORTCUT` under the current window's app state. The portable editor
interprets the slot and decides which action to take. Capture the controller
weakly. Ink currently declares the following bindings on Apple platforms.

| Slot | Command | Chord |
| ---: | --- | --- |
| 1 | Undo | Command Z |
| 2 | Redo | Shift Command Z |
| 3 | Select brush | B |
| 4 | Select eraser | E |
| 5 | Select node tool | N |
| 6 | Fit page | Command 0 |
| 7 | Layers | L |
| 8 | Hide controls | Tab |
| 9 | Export SVG | Shift Command E |
| 10 | Pen | P |
| 11 | Box select | V |
| 12 | Duplicate selection | Command D |
| 13 | Delete selection | Delete |
| 14 | Cancel Pen draft, dismiss panel or exit editing | Escape |
| 15 | Toggle Pan | H |
| 16 | Zoom in | = |
| 17 | Zoom out | - |
| 18 | Actual size | 1 |
| 19 | Fit selection | 3 |

Enable only available operations using `enabledMask` and
`moxi_ink_command_mask(command)`. Reassigning the same
mask is idempotent. Set `interactionActive` for the entire pen/eraser/node/
selection/pan/pinch/navigation transaction, including correction and cancel
handling. Disable commands while a modal or application transaction owns input.
The helper cannot infer those application states. An active transaction blocks
all commands; a queued/stale callback rechecks that gate before delivery.

## Focus, system commands, repeat and release

The helper requires its exact canvas to be first responder, rejects a canvas
conforming to `UIKeyInput`, and requires an attached foreground-active scene.
A focused text field or text view therefore excludes the canvas. The helper
never changes focus and never changes the responder chain.

Existing commands supplied to `commandsAppendingTo:` retain their order and
win an exact input/modifier collision; letter comparison is case insensitive.
Commands retain `wantsPriorityOverSystemBehavior = NO`. In iOS 15+, UIKit gives
text/focus handling precedence with that setting. See Apple's
[priority contract](https://developer.apple.com/documentation/uikit/uikeycommand/wantspriorityoversystembehavior).
Consequently Tab may navigate rather than hide controls when the focus system
owns it. Do not set priority to YES to force Tab. Commands registered elsewhere
in the responder chain or Catalyst menus are not discoverable through the
supplied array; resolve those collisions in the integrated app by disabling
the corresponding ink mask bit or using the existing action.

UIKit `UIKeyCommand` supplies semantic invocations, not a key-up or repeat flag.
The helper deliberately delivers each accepted invocation. Select-tool actions
should be idempotent. Undo/redo may repeat; toggle and export behavior under a
held key requires an integrated UI check. This helper does not establish a
temporary held-eraser or space-to-pan mode and cannot leave such a mode stuck.
Keyboard layout localization, Caps Lock, hardware repeats, menus, and focus
navigation still need a physical keyboard check.

For a raw responder/client that already receives press begin/end/cancel with
physical HID identity, the optional C latch returns `ACTIVATE` once, `CONSUME`
for repeats/owned release, and `PASS` for everything else. Feed every begin,
including passed keys, so a held key beginning outside canvas focus cannot
become an action on a later repeat. Forward passed events to `super`. End
tracked cancelled presses and reset on focus/window/background loss. Reset
cannot recognize an orphan repeat presented as a fresh begin: the raw adapter
must maintain the platform's physical-press lifecycle. It also does not decide
system shortcut ownership. Do not register matching `UIKeyCommand` objects and
raw dispatch together. The installed UIKit helper does not use the raw latch.
An actual raw UIKit responder must also forward unhandled `pressesChanged:`
events and handle `pressesCancelled:`; it must preserve each handled press's
begin/end-or-cancel pairing.
C modifier bits match `moxi/event.mojo` (Shift 1, Command 2, Control 4, Option 8),
not UIKit's bit positions. A UIKey raw adapter must convert those flags and
use `charactersIgnoringModifiers` for logical chord lookup and `keyCode` for
the physical latch identity. Unsupported extra modifiers must remain rejected.

The existing `MoxiHostKeyFn(context,key,modifiers)` has no release or repeat
field, is not invoked by `moxi_ios_host.m`, and has no counterpart export in
`portable_app.mojo`. It cannot alone drive reliable held-key state. The new
helper bypasses that missing path through existing semantic app actions.

## Verification and limits

Verified on the local Apple Silicon host with the installed Xcode SDK:

- C17 ASan/UBSan test: 4,096 logical key/modifier pairs, 159,383,552 mask/focus/text/
  gesture/foreground combinations, all 256 physical latch identities with
  repeated begin, consumed release, cancellation/reset, invalid and null input.
- Real headless Mac Catalyst UIKit command construction and copies, per-command
  masks, stale/foreign/malformed senders, existing chord preservation, and
  focus/text/gesture/scene gates. Message-level fake canvas/window/scene objects
  avoid creating a UIView, UIWindow, UIApplication, or visible app.
- The same headless UIKit test passed with ASan/UBSan. System frameworks were
  not instrumented, and leak detection was disabled.
- Strict `-Wall -Wextra -Werror` arm64 iOS 15 Simulator compilation of the helper
  and the exact owner-forwarding example; strict Catalyst compilation/linking.

The helper holds up to 32 slots per window, one handler and a weak canvas.
Ink uses nineteen slots. Each query appends at most nineteen entries to a
temporary array; Foundation's allocator overhead is not a hard memory bound.
No input history or document data accumulates. The raw latch is exactly 64
bytes. UI event dispatch, actual text controls, system focus, physical keyboard
layout/repeat, multiwindow interaction and Pencil/navigation transitions have
not been exercised. These tests run headlessly. The vector-editor app opts in through its canvas.

```sh
clang -std=c17 -O1 -g -fsanitize=address,undefined \
  -fno-omit-frame-pointer -Wall -Wextra -Werror \
  tests/vector_ink_commands.c -o /tmp/moxi-ink-commands-c
/tmp/moxi-ink-commands-c
xcrun --sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator \
  -fobjc-arc -fblocks -Wall -Wextra -Werror \
  -c native/ios/MoxiInkCommands.m -o /tmp/moxi-ink-commands-sim.o
INK_COMMANDS_SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun --sdk macosx clang -target arm64-apple-ios15.0-macabi \
  -isystem "$INK_COMMANDS_SDK/System/iOSSupport/usr/include" \
  -iframework "$INK_COMMANDS_SDK/System/iOSSupport/System/Library/Frameworks" \
  -fobjc-arc -fblocks -Wall -Wextra -Werror \
  native/ios/MoxiInkCommands.m tests/vector_ink_commands.m \
  -framework UIKit -framework Foundation -o /tmp/moxi-ink-commands-uikit
/tmp/moxi-ink-commands-uikit
```

For headless Catalyst, compile the implementation and Objective-C test with
target `arm64-apple-ios15.0-macabi`, the macOS SDK's `System/iOSSupport` include
and framework directories, ARC/blocks, and link UIKit/Foundation. The header
comments and compiled owner example are the integration contract. Confidence
is high in the tested policy and callback validation; actual UIKit routing
remains an integration verification item.
