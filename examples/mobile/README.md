# iOS simulator demos

Build a Mojo application with Xcode, the locked Pixi environment and an
arm64 iOS simulator. Spring Study opens with a draggable weight, a damping
slider, Pluck and Reset. Counter shows the result of each increment and reset. Ripple Tank uses one Mojo screen for the desktop Metal window and the touch presentation. Hold or drag in the water to make waves, or use the touch layout’s “Drop in center” button.

| Application | Command | Simulator bundle | Bundle ID |
| --- | --- | --- | --- |
| Spring Study | `pixi run ios-build` | `output/ios-host-sim/MoxiHost.app` | `org.moxi.host-demo` |
| Counter | `pixi run ios-build counter` | `output/ios-host-sim/counter/MoxiHost.app` | `org.moxi.counter` |
| Ripple Tank | `pixi run ios-build ripple` | `output/ios-host-sim/ripple/MoxiHost.app` | `org.moxi.ripple` |
| Theme Showcase | `pixi run ios-build theme` | `output/ios-host-sim/theme/MoxiHost.app` | `org.moxi.theme` |

Theme Showcase uses the same Mojo component as `pixi run theme-showcase-demo` on macOS.
Choose a palette, try the five button recipes, toggle the options, or edit the text field.
To run the UIKit presentation on a Mac, build with `pixi run ios-build theme mac` and
open `output/mac-catalyst/theme/MoxiHost.app`.

Choose the Ripple Tank layout independently of the renderer.

| Renderer | Touch layout | Desktop layout |
| --- | --- | --- |
| Native Mac Metal window | `pixi run metal-window-demo --touch` | `pixi run metal-window-demo` |
| iOS Simulator | `pixi run ios-build ripple` | `pixi run ios-build ripple simulator desktop` |
| Mac Catalyst on Apple silicon | `pixi run ripple-touch-mac` | `pixi run ios-build ripple mac desktop`, then open `output/mac-catalyst/ripple-desktop/MoxiHost.app` |

Simulator builds go in `ripple/` or `ripple-desktop/` under `output/ios-host-sim/`.
Both layouts use the bundle ID `org.moxi.ripple`, so installing the other build
switches layouts. Catalyst also supports `pixi run ios-build spring mac` and
`pixi run ios-build counter mac`.

Both renderers run [RippleApp](../../src/moxi_demo/ripple_app.mojo). It chooses
the labels, controls and input behavior for the selected layout and draws the
basin through the same canvas interface. [RippleTank](../../src/moxi_demo/ripple_tank.mojo)
computes the wave positions and reflections once for both renderers. The Metal
adapter records the canvas commands into a scene and hit-tests its buttons.
The UIKit adapter draws into the host view and receives actions from native controls.

Install the bundle on a booted simulator and open it by bundle ID. For example,

```sh
xcrun simctl install booted output/ios-host-sim/MoxiHost.app
xcrun simctl launch booted org.moxi.host-demo
```

## How input reaches the app

Each demo supplies an `App` implementing `HostedApp` in its `application.mojo` with a constructor,
a `frame` method and an `input` method. A frame returns true to request another
animation frame. Each window owns its Mojo strings and collections. Reset
destroys the previous app before constructing a fresh instance. Closing the
window destroys its last instance.

Xcode and the host-interface tests compile the same
[portable host adapter](../../native/hosts/portable_app.mojo) with the selected
app directory on the Mojo import path. The adapter exports the C app callbacks
and accesses the current window’s aligned storage. The app value and its
lifetime header must fit in the contract’s 2048-byte block. Each scene owns
its window, app state and controls.
A frame receives logical dimensions, safe-area insets and elapsed seconds.
The app emits drawing commands, accessible text and controls with stable IDs.
The presenter copies any UTF-8 strings it needs to retain. A native text field
sends its complete value to the app’s optional `text_input` method. The Apple
host supplies allocation, deallocation and formatted diagnostics for the Mojo
object through [a small C runtime bridge](../../native/hosts/mojo_apple_runtime.c).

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
