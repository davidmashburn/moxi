# Drawing on Android and the web

## Native Android

The [Android host](../../native/android/hosted/) runs on ARM64 devices with
Android 11 (API 30) or later. Mojo compiles the same portable entry point used
on Apple platforms to an AArch64 Android object. The NDK links that object,
the journal and a JNI adapter into `libmoxi_host.so`. Android Views expose
the controls. Native Canvas replays batches of geometry and composites up
to three incremental caches. The APK has no HTML, JavaScript, WebAssembly,
WebView dependency, network permission or general storage permission.

**Before upgrading a WebView build**, save each drawing as editable SVG.
The native build uses the same package ID but a separate private library.
It cannot open the old IndexedDB library directly. Use **Files and export →
Open artwork** to bring each exported drawing into the new library. Keep the
debug signing key in the ignored output directory for upgrades. Uninstalling
can delete local drawings.

Install JDK 17, Android SDK platform 36, build tools 36.0.0, platform tools
and NDK 28.2.13676358. Set `JAVA_HOME`, `ANDROID_HOME` or `ANDROID_NDK_HOME`
as needed. Select an ARM64 test device with `ANDROID_SERIAL` if more than one
is connected.

```sh
pixi run bash scripts/build_hosted_android.sh
bash scripts/test_hosted_android.sh --package-only
adb install -r output/vector/android/MoxiInk.apk
```

Run `bash scripts/test_hosted_android.sh` to check the signed APK and run
[synthetic pen tests](../../tests/AndroidPen.java) on the selected device.
The test repackages the built DEX and native library with an instrumentation
runner and a sample SVG under a separate package ID. It refuses to replace
an existing test package and removes its installation afterward.

## Web

Build once on the tested Apple silicon toolchain. Open the resulting HTML file
in a browser with WebAssembly memory64, Canvas 2D and IndexedDB. The bundle
contains the editor, runtime and host. It works without a web server or network.
To host it, publish only the generated HTML on a dedicated HTTPS origin.

```sh
pixi run bash scripts/build_hosted_web.sh
open output/vector/web/index.html
```

The build uses Mojo, the [LLVM adapter](../../native/hosts/web-shared/retarget.py),
Clang with a wasm64 target and wasm LLD. The Mojo compiler emits host LLVM IR
and the adapter handles a limited set of instructions. Recheck imports and the
browser tests after compiler upgrades. This build path is experimental.

## Pen and touch

Android delivers touch, mouse and pen events through
[MotionEvent](https://developer.android.com/reference/android/view/MotionEvent).
The host forwards historical samples, normalized pressure, tilt, orientation,
cancellation and eraser tools. It requests the fastest supported refresh rate
at the current resolution during a contact when the editor enables it.

For Wacom on Linux, macOS or Windows, open the HTML build in a browser that
passes the tablet through as a pen. A mouse-only driver mapping loses pressure,
tilt and the inverted tip. The [pointer adapter](../../native/hosts/web-canvas/input.js)
uses [Pointer Events](https://www.w3.org/TR/pointerevents3/) and forwards
coalesced samples, pressure and angles to the shared input contract. Inverting
a supported pen temporarily erases whole strokes. The selected drawing tool
stays selected. A cancelled contact discards its preview. Touch and mouse work
without a pen. Driver-specific buttons, device configuration, pen rotation and
ExpressKey programming are outside this adapter.

## Documents and limits

Ink asks the host to restore the selected drawing and create a drawing if the
library is empty. Other apps can choose each behavior independently when they
open the library. The suggested export names are `Drawing.ink.svg` for editable
SVG and `Drawing.svg` for plain SVG.

- Android replays the shared journal on a background worker. Each drawing has
  a 128 MiB limit including framing. The queue holds up to 512 records or
  20 MiB of payload. Replay reads up to 256 records in 1 MiB, retrying a
  larger record alone up to 16 MiB. Damaged tails open read-only. The
  three bitmap caches together use at most 72 MiB or one quarter of the
  runtime heap limit, whichever is smaller. Larger viewports draw directly. A memory warning releases caches and
  defers reallocation for ten seconds.
  Imports and exports use private staging files and Android’s document picker.
  Wait for saving to finish before leaving. Keep independent SVG backups.
- The browser library is local to a browser profile and storage origin. Moving
  a local HTML file, clearing site data or using private browsing can remove
  access to drawings. Keep editable SVG backups. A browser download confirms
  handoff only. Android reports the result of writing the chosen file.
- IndexedDB appends records under unique drawing and sequence keys. Open a
  drawing in one editing tab at a time. Concurrent writers fail on a duplicate
  key. Wait for saving to finish before closing. A quota failure can leave
  edits only in memory. Export before leaving if the storage warning appears.
- In the browser the working document limit is 128 MiB. The host queues at most 512 records
  or 20 MiB and fetches up to 256 records per batch, stopping after crossing
  1 MiB. A single large record can exceed that target. The WebAssembly heap
  ceiling is 512 MiB. The three cached layers and visible canvas target 96 MiB
  combined before browser overhead, temporary transparency groups and exports.
- PNG export uses a full surface up to 16 megapixels and 16,384 pixels per
  side. SVG import and export can temporarily hold entire files in memory.
  Ink shares its editable decoder and [ordinary SVG reader](svg_import.md)
  across hosts. Nested transforms, inherited styles, basic shapes and bordered
  paths work within that subset. Opacity must map exactly to byte alpha. Files
  relying on the older browser or Android reader rounding 0.5 to 128 now
  reject. Use 0.5019607843137255 for 128. Raster export still varies by host.

## Verification

| Target | Evidence | Still to verify |
| --- | --- | --- |
| Android 16 Pixel 7 emulator | Native ARM64 APK, touch drawing and relaunch, copy and new drawing, SVG import and export, PNG save, synthetic stylus input | Physical tablets, stylus pressure and tilt, sustained latency, memory pressure |
| Chrome 159, Firefox 159, Playwright WebKit 27.2 on macOS | Automated pixel, input, storage, import, export and layout checks | Released Safari and other browser versions |
| Wacom on macOS, Linux and Windows | Shared browser input adapter exercised with synthetic pen events on macOS | Physical tablet, driver and OS combinations, native desktop pen delivery |

Run [the browser checks](../../tests/vector_web.py) with Playwright and its
matching browsers installed. Use `--engine chrome` for an installed Chrome.

```sh
uv run --with playwright python tests/vector_web.py --engine chromium
uv run --with playwright python tests/vector_web.py --engine firefox
uv run --with playwright python tests/vector_web.py --engine webkit
```

For each physical tablet, record the OS, browser, tablet and driver versions.
Draw a light-to-heavy stroke, change tilt with a tilt-sensitive brush, invert
the pen to erase, return to the tip and draw again. Cross the canvas edge while
drawing, cancel a contact and verify that no mark or stuck gesture remains.
Reload the page and compare the drawing to its editable SVG round trip. Measure
frame times and memory on the target hardware before making performance claims.
