# Spring Study and Counter

Build either Mojo application with Xcode, the locked Pixi environment and an
arm64 iOS simulator. Spring Study opens with a draggable weight, a damping
slider, Pluck and Reset. Counter shows the result of each increment and reset.

| Application | Command | Simulator bundle | Bundle ID |
| --- | --- | --- | --- |
| Spring Study | `pixi run ios-build` | `output/ios-host-sim/MoxiHost.app` | `org.moxi.host-demo` |
| Counter | `pixi run ios-build counter` | `output/ios-host-sim/counter/MoxiHost.app` | `org.moxi.counter` |

Install the bundle on a booted simulator and open it by bundle ID. For example,

```sh
xcrun simctl install booted output/ios-host-sim/MoxiHost.app
xcrun simctl launch booted org.moxi.host-demo
```

## How input reaches the app

The build links one Mojo entry point into the common executable. Each scene
owns its window, aligned state storage and controls. The host selects that
scene's storage before invoking reset, input or frame on the main thread.
A frame receives logical dimensions, safe-area insets and elapsed seconds.
The app emits drawing commands, accessible text and controls with stable IDs.
The presenter copies any UTF-8 strings it needs to retain.

For example, Spring Study declares its slider with a label, ID, bounds, range
and value. UIKit sends changes back with that ID. The Mojo model updates
damping and the next frame uses it when advancing the spring. Plucking or
releasing a moving weight requests further frames until the model settles.
A cancelled gesture releases the active pointer. Counter updates only on
input or layout.

`pixi run mobile-app-tests` exercises the models and links each entry point
to a recording C presenter. It checks the drawing and control contract, input
routing, animation requests and independence of two app instances. The host
ABI is documented in [moxi_app.h](../../native/hosts/moxi_app.h).

## Simulator verification

On December 15, 2026, both apps ran on T3's iPhone 17 simulator with iOS 27.2.
The commands above used Mojo 1.1.0 (8189361e) and the
`arm64-apple-ios15.0-simulator` target. Each bundle linked its selected Mojo
object with the same UIKit entry point, view controller and host adapter.

Counter displayed 0, 1 and 2 after successive taps, then returned to 0 on
Reset. Spring Study's resting weight was centered at y=460 points in both the
original and migrated portrait frames. A recorded drag and pluck moved it
between y=412 and y=586. The accessible damping slider changed from 28% to 48%
and Reset restored 28%. Pluck and Reset remained accessible after rotation.
Closing and reopening Spring Study restored its initial state.
