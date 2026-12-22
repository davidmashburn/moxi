# Mobile counter compiler probe

Can the locked Mojo compiler export an existing Moxi screen's increment operation
to a mobile host? The probe imports the authoring example's Counter. The host
supplies the current count, and the exported function constructs the model,
invokes its increment method and returns the updated count. This tests a narrow
C ABI before introducing mobile view lifecycle or renderer dependencies.

Run each target independently from the repository root.

```sh
pixi run --locked bash experiments/mobile-runtime/probe.sh host
pixi run --locked bash experiments/mobile-runtime/probe.sh ios-simulator
pixi run --locked bash experiments/mobile-runtime/probe.sh ios-device
pixi run --locked bash experiments/mobile-runtime/probe.sh android
```

The host probe links the Mojo object to a C executable that calls it three
times. Each mobile probe checks the emitted object's architecture, format and
exported function. The Apple probes also check the device or simulator platform
and minimum OS. The checks use `file` and LLVM objdump (Apple's `objdump` on
macOS). Set `LLVM_OBJDUMP` to select an LLVM binary elsewhere.

## Results on November 25, 2026

| Target | Observed result with Mojo 1.1.0 |
| --- | --- |
| macOS arm64 | Linked C and Mojo. Consecutive transitions returned 1 and 2, and incrementing −3 returned −2. |
| iOS arm64 | Object exported the function. Mach-O recorded platform 2 (iOS) and minimum OS 17.0. |
| iOS Simulator arm64 | Object exported the function. Mach-O recorded platform 7 (iOS Simulator) and minimum OS 17.0. |
| Android AArch64 API 26 target triple | Produced an AArch64 ELF relocatable object exporting the function. The API level was supplied to the compiler. |

On a fresh rebuild of all four targets, the checker rejected swapped device and
simulator objects, a host object passed as Android, and a device object missing
the exported function.

At the time of the November probes, the Xcode license agreement blocked the
simulator and the Android build script could not find its platform or NDK.

On December 22, the iOS Simulator ran both the Counter and Spring Study apps.
Increment, reset, rotation and relaunch passed in Counter. The Android probe
below ran the same scalar transition in a separate activity. Physical devices,
distribution signing and general Android runtime packaging remain unverified.

## Android execution probe (December 22, 2026)

Build a disposable arm64 APK from the repository root with JDK 17, Android
platform 36, Build Tools 36.0.0, LLVM objdump, zip and uuidgen on the host.
Set `ANDROID_SDK_ROOT` to the SDK directory and optionally
`ANDROID_BUILD_TOOLS` to a separate Build Tools directory. The Mojo compiler
package supplies `lld`. Set `LLD` to its path if needed.

```sh
pixi run --locked bash experiments/mobile-runtime/android/build.sh
```

The script checks the original Android object, links the Mojo JNI bridge and
counter into one shared library, then verifies the exports, signature, alignment,
package ID, launcher, SDK levels and ABI. Each build prints a fresh package ID
and APK path under `dist/mobile-runtime`. It deletes its debug signing key and
does not install the APK.

Install only the printed APK on an arm64 test emulator. Open **Moxi Counter
probe** and expect 0, then 1 and 2 after two separate presses of **Increment**.
A fresh launch after force-stop starts at 0. Uninstall the printed package ID
when finished. The activity also checks −3 → −2 via JNI at startup.

On a Pixel 7 emulator running Android 16, both presses and the fresh launch
matched those expectations. Mojo 1.1.0 compiled the existing `counter.mojo`
for `aarch64-linux-android26`. The Java activity holds the count and passes it
through the JNI export in `android/bridge.mojo` to `moxi_mobile_increment`.
That function constructs the shared authoring example's Counter and calls
`Counter.increment()`. Omitting the counter object failed the link on that
symbol. The optimized transition needed no external runtime symbols.

The default probe bypasses the shell's C++ callbacks and renderer. A model
that needs Mojo runtime libraries must supply Android builds of those libraries
before the strict link can pass. API 26 is the minimum declared here. Only API
36 ran.

## Android shell input experiment (December 22, 2026)

With the tools above, CMake 3.22 or newer and `ANDROID_NDK_HOME` set to the
NDK root (tested with r27d), build either variant in a fresh temporary directory
using the same script. Both produce disposable APKs with distinct package IDs.

```sh
pixi run --locked bash experiments/mobile-runtime/android/build.sh fallback
pixi run --locked bash experiments/mobile-runtime/android/build.sh shell
```

Both launch the existing `org.moxi.host.MoxiActivity`. The fallback keeps the
touch display and has no counter or linked Mojo action. The shell adds two
Android buttons. Each click sends one press through `nativeAction`,
`moxi_android_host_action` and the C++ action callback. The host owns one
count per activity. [The Mojo bridge](android/action.mojo) reconstructs the
[portable Counter](../../examples/mobile/counter/application.mojo) with that
count and calls its real `App.input` with the button target. Java displays the
result. Ordinary host builds omit the CMake option and retain the fallback.

On the Pixel 7 arm64 emulator at API 36, two **Increment** presses changed
0 → 1 → 2 and **Reset** returned 0. A press outside the controls updated the
touch display and left the count unchanged. Incrementing once and relaunching
the package with a fresh process returned 0. Remove each test package by its
printed ID after testing.

This covers the Counter input path only. Activity recreation starts a new
count. The shell does not call the Mojo frame renderer, persist a full app
instance or package a general Mojo runtime. P10 remains open.
