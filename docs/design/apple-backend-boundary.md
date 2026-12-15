# Keep Objective-C inside the Apple backends

Proposed on December 15, 2026. Implementation baseline is [main at 1a33d6b1](https://github.com/davidmashburn/moxi/tree/1a33d6b1). This plan requires no uncommitted implementation files.

## Decision

An author must be able to build and run a Moxi application on Apple platforms without writing, importing, generating, or maintaining Objective-C or Objective-C++. The application owns its model, layout, drawing intent, interaction rules, labels and accessible actions in portable Moxi code. Only backend-specific core code may use Objective-C where an Apple API requires it. This applies to existing demos as well as new ones.

The backend owns UIKit/AppKit lifecycle, event and coordinate translation, presentation, native accessibility objects and OS services such as a save panel. Its interfaces use Moxi concepts. For example, the app supplies a slider value, range, label and action through the control contract. The backend can present a native slider and report its change. A backend method named for spring damping or a particular inspector would violate the boundary even if its source lived under `native/`.

## First deliverable — Spring Study

The [205-line controller](https://github.com/davidmashburn/moxi/blob/1a33d6b1/native/ios/MoxiDemoViewController.m) currently draws the spring in Core Graphics, integrates its motion, handles dragging and constructs UIKit controls. The [iOS host](https://github.com/davidmashburn/moxi/blob/1a33d6b1/native/hosts/moxi_ios_host.m) already supplies touch, frame and accessibility bridges. Preserve the interaction the user can try today while replacing the application implementation.

1. **Prove execution on the simulator.** Start with the existing [mobile Counter probe](https://github.com/davidmashburn/moxi/tree/1a33d6b1/experiments/mobile-runtime). It exports a real Mojo transition and checks target objects. Link it into the signed simulator app, trigger it from a touch and show the returned state through the host. Record the compiler, target, link inputs and observed transition. If the locked toolchain cannot link or run the required runtime, capture the first failing symbol or operation and keep the mobile runtime gate open. This is the first executable slice of [H5](../../CROSS-PLATFORM-HOST-ARCHITECTURE-PLAN.md#h5--cross-platform-host-matrix).
2. **Extract one portable spring application.** Capture the current portrait layout and gestures before migration. Define equilibrium, displacement, velocity, damping and active pointer in one Mojo model. Move the coil, weight, reference line, labels and controls to Moxi scene and control APIs. Feed the model elapsed frame time and normalized input. Keep the update independent of Apple clocks, pixels and objects. Preserve grab offset, release, cancellation, damping, pluck and reset semantics.
3. **Mount that application in a reusable shell.** Keep the scene delegate and window creation in the iOS backend. Select the portable app through the build entry point. Reuse the [host contract](https://github.com/davidmashburn/moxi/blob/1a33d6b1/src/moxi/host_contract.mojo), scene primitives, event and accessibility representations. Trace one frame from model update through presentation and one control action back to the model. Add only the generic operations those traces need. Define who owns the app instance and frame data, when buffers expire, and how cancellation and teardown release input and callbacks.
4. **Replace the demo controller and its build wiring.** Build Spring Study and Counter with the same backend sources. Switching apps changes only the portable entry point and packaging metadata. Remove the former controller from the product target and source tree once the replacement passes the checks below. Keep simulator and physical-device support claims separate.

## Migrate the other demos by responsibility

Inventory the source and build inputs together. At the baseline, [examples](https://github.com/davidmashburn/moxi/tree/1a33d6b1/examples) contains 14 tracked implementation files ending in `.m` or `.mm` across ten example directories. Some implement features, others drive tests or capture evidence. Include standalone examples, experiments shipped as demos, included implementation fragments and generated build inputs in the inventory. For each file, record the target that consumes it, the behavior it owns, its replacement and the scenario that proves parity.

| Starting group | Migration and evidence |
|---|---|
| Spatial Assembly, Spatial Explorer, Spatial World Panel, Inspectable Transforms | Move control definitions, hit rules, focus and domain actions into the application. Expose any missing presentation or text-input capability once in core. Replay selection, navigation, edits and cancellation against the existing demos. |
| Investigation Tools and FDG | Separate app-specific commands from text measurement, document services and save panels. Test success and cancellation through the portable service contract. Keep SDK implementation and Apple-specific test drivers with the backend. |
| Lived Spaces | Audit the Objective-C++ window alongside the existing C++ model. Port application drawing, layout and input decisions to the portable layer. Verify representative navigation and rendering against the current demo before retiring its window implementation. |
| Allocation, Application Operations, Motion Model, and FDG probes | Trace build membership first. Replace synthetic input and capture with shared test facilities. Isolate unavoidable Apple test calls in backend test support. Verify that the shipped app builds independently of that support and that the existing acceptance scenarios still run. |

Start with Spring Study and Counter, then migrate a desktop demo with real controls. Use that second backend to check the public interface before migrating the remaining groups. Coordinate the desktop work with the [example authoring migration](example-authoring-migration.md). Preserve specialized rendering through portable application inputs and backend-owned implementations.

## Acceptance and enforcement

- **Portable behavior.** With a deterministic frame clock, replay grab, drag, release and cancel. Assert the grabbed point stays under the pointer, increased damping reduces the oscillation envelope, and reset restores the initial position, velocity and slider value. Run the same app model on the simulator and a desktop or headless host.
- **Visible behavior.** On T3’s iPhone simulator, launch and relaunch the packaged app, drag the weight, change damping, pluck, reset and resize or rotate. Compare resting and displaced frames and verify the slider and both buttons expose usable accessibility labels and actions. Save the revision, build command and observed results beside the implementation evidence.
- **Application boundary.** Add a CI check over application sources **and effective target inputs**. Cover Objective-C++ extensions, Objective-C language flags, included implementation files, generated glue and direct Apple UI imports. Start with an explicit ledger of existing violations and reject additions immediately. Remove entries as demos migrate. Add a failing fixture for an app-local wrapper and a passing fixture for a portable app linked to backend core.
- **Completion.** The ledger reaches zero for applications and shipped demos. The remaining Apple implementation files each have an identified backend capability or backend-test owner. A clean checkout builds both iOS apps using the same shell, and a reviewer can change spring physics, labels or controls without editing a native file.

## Implementation status on December 15, 2026

Implemented on `feat/portable-apple-demos` at `43ab8b43`. Integration into `main` is pending. The original iOS shell ran Spring Study in Objective-C. The replacement runs Spring Study and Counter from Mojo entry points through the same three UIKit host files. Both apps built from clean source and ran on T3’s iPhone 17 simulator. Spring Study passed drag, damping, pluck, reset, rotation and relaunch checks. Counter responded to taps and reset. Physical iPhone execution and hosted CI remain unverified.

The source and build inventory has zero application Objective-C entries. The implementation guide at `docs/apple-backend-boundary.md` maps the previous inputs to their portable replacements and backend services. All 37 Spatial Assembly, Spatial Explorer and World Panel captures matched their references. The linked notebook matched its original AppKit behavior at all 158 checkpoints. Chrome and AppKit still differ while dragging selected axis text.
