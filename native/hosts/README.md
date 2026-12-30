# Native host slices

The platform owns its application object and surface. The lifecycle bridge passes
normalized resize, input, composition and frame notifications through `moxi_host.h`.
The iOS application presenter also implements the drawing and control contract in
[`moxi_app.h`](moxi_app.h).

- `moxi_ios_host.m` is a UIKit `MTKView` that reports layout, touch, drawable,
  and frame callbacks. `../ios/MoxiHost.xcodeproj` is an app target and
  `../../scripts/ios_build.sh` builds a signed arm64 simulator app with UIKit,
  Metal, and MetalKit. The shell links either Spring Study or Counter from
  [the portable Mojo applications](../../examples/mobile/README.md).
- `moxi_android_host.cpp` owns an `ANativeWindow*` lifetime and translates NDK
  motion/key events. `../android/` contains the CMake/JNI host and a tiny
  installable APK target; `../../scripts/android_build.sh` builds the arm64
  API-35 APK and forwards IME text through the host ABI.
- `moxi_web_host.mjs` is framework-free browser glue for Canvas/WebGPU or SVG.
  It owns pointer/touch capture, modifier-aware keyboard and pointer input,
  optional wheel input, composition, resize-observer, animation, and teardown
  listeners. `../web/host_demo.html` is a browser-run Canvas example, while
  `presentSVG()` is the deterministic browser fallback.

The desktop Mojo package and platform host artifacts have separate build targets.
`scripts/host_check.sh` checks the mobile artifacts when their SDKs are available
and runs the web host under Node. The iOS simulator target cross-compiles a
selected Mojo application object and links it into the UIKit executable.

## Small app preferences

`moxi.host_preferences.read(key)` and `write(key, data)` exchange opaque byte lists for numeric keys 0–31, up to 256 bytes each. Reading a missing key returns an empty list. Writing an empty list removes the key. A failed or oversized operation raises. Use these calls on explicit settings actions, outside paint and pointer loops. Each app owns its key allocation and payload version.

Use `read_preset(slot)` and `write_preset(slot, data)` for larger, optional tool presets. Slots 0–3 map to separate host keys 64–67 and accept up to 64 KiB each. Read on demand. Replacing a preset may require temporary encoding space and local quota. Retain original artwork separately.

Preferences are app-wide on the device, scoped by app name and origin on the web. Each slot is replaced independently. Another window can change a value, so read again before use. A successful write acknowledges acceptance by the local settings service. Native hosts may flush asynchronously and browser data may be evicted. Keep documents, undo records and secrets out of preferences. The Apple adapter uses Core Foundation, Android uses private shared preferences, and the canvas host uses local storage.
