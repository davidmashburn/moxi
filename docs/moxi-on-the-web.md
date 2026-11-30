# Build a web app with Moxi

In Moxi, a Mojo component owns the state, controls and event handlers for a screen. The web host turns those controls into HTML. Start with one button, add a second, then run that same component in a desktop window.

## How Mojo, JavaScript and HTML work together

All three participate at runtime. With the starter, you can add buttons, change their layout and handle their actions entirely in Mojo.

| Layer | What runs in the browser | When you edit it |
| --- | --- | --- |
| Mojo | The component compiles to WebAssembly (Wasm). It owns the app state, describes the controls in `build`, and handles events in `update`. | To change what your app shows or does. |
| JavaScript | The host loads Wasm. Its DOM adapter creates and updates HTML elements and forwards user input to Mojo. | To connect a browser API or carry an event the host doesn’t handle yet. |
| HTML | The starter page supplies a mount point (`<main id="app">`) and a module script. The controls appear inside that element as the app runs. | To change where the app appears or add surrounding page content. |

![Widget descriptions flow from Mojo through JavaScript to HTML controls. A click travels back through JavaScript to Mojo with the control ID.](moxi-web-architecture.svg)

On the first render, Mojo declares a button labeled **Count: 0**. JavaScript creates a real HTML button. Click it, or press Enter while it has focus, and the host passes its ID to Mojo. Mojo increments the count and returns `True`. The host requests a fresh view and changes the existing button’s label to **Count: 1**, preserving focus. [Mojo component](../examples/web-starter/app.mojo) · [Wasm entry points](../examples/web-starter/browser.mojo) · [JavaScript host](../examples/web-starter/main.mjs) · [HTML page](../examples/web-starter/index.html)

## Start a new app

The web backend is experimental. Building from source currently requires Apple Silicon, Pixi, Python 3 and Apple Clang 21.0.0 (build `clang-2100.3.34.2`, reported by `clang --version`). Pixi supplies Mojo and the linker. To run the result, use a browser with WebAssembly memory64 support, such as current Chrome. [Build requirements](../examples/web-starter/build.sh)

From the root of a Moxi checkout, copy the starter to a new directory under `examples/`. Its imports use that directory structure.

```sh
pixi install
cp -R examples/web-starter examples/my-app
bash examples/my-app/build.sh
python3 -m http.server 8776 --bind 127.0.0.1
```

Open [your local app](http://127.0.0.1:8776/examples/my-app/) and click **Count: 0**. It changes to **Count: 1**. Leave the server running. After editing Mojo, rerun the build command in another terminal and reload the page.

## Write the screen in Mojo

Open `examples/my-app/app.mojo`. The `Page` struct holds one integer field, `count`, initialized to zero. Its two methods define the screen. [Complete component](../examples/web-starter/app.mojo)

```mojo
def build(self, bounds: Rect) -> ColumnView:
    var view = ColumnView(bounds, 0, 0)
    var column = view.add_column(CONTROLS, bounds.height, 12, 8)
    view.add_button_to(column, COUNT_BUTTON, String("Count: ", self.count), 36)
    view.layout()
    return view^

def update(mut self, event: Event, view: ColumnView) -> Bool:
    if not event.is_activation():
        return False
    if event.target == COUNT_BUTTON:
        self.count += 1
        return True
    return False
```

`build` declares a column with 12 points of padding, 8 points between controls and a 36-point button. Give each control a stable ID so `update` can identify which one was pressed.

To add **Reset**, define `comptime RESET_BUTTON = 2` beside `COUNT_BUTTON`. In `build`, insert `view.add_button_to(column, RESET_BUTTON, "Reset", 36)` before `view.layout()`. In `update`, add this branch before the final `return False`.

```mojo
if event.target == RESET_BUTTON:
    self.count = 0
    return True
```

Rebuild, reload, count up and reset. Both buttons use the same JavaScript host.

For a different screen, replace the fields with your application state. Use `build` to group controls into rows, columns or grids and to derive their labels and enabled states. [Layout and control methods](../src/moxi/column_view.mojo)

## What changes between desktop and web?

Run `bash examples/my-app/run-desktop.sh` from the repository root. Try the same buttons in the macOS window. Both builds import `Page` from `app.mojo`. Each running app has its own count.

| | Desktop | Web |
| --- | --- | --- |
| Entry point | `window.mojo` creates `App[Page]` and runs the window event loop. | `browser.mojo` exposes the component to JavaScript. |
| Display and input | Moxi lays out and draws the controls and routes window events. | `main.mjs` (a JavaScript module) loads Wasm, mounts controls into the page and refreshes them on an action or resize. The browser supplies HTML button behavior. |

[Desktop entry](../examples/web-starter/window.mojo) · [Browser entry](../examples/web-starter/browser.mojo) · [Page host](../examples/web-starter/main.mjs)

## What does the web starter support?

| Capability | Current support |
| --- | --- |
| Labels, buttons, checkboxes | **Ready to use.** Declare them in Mojo. Buttons and checkboxes send activation events. For a checkbox, toggle its Boolean in the component and build the next view from that value. |
| Rows, columns and grids | **Ready to use.** The adapter maps these containers to CSS flexbox and grid. It can display portal children in a flex container, but doesn’t reproduce desktop portal clipping or scrolling. |
| Single-line text input | **Displays out of the box.** The adapter emits edited text and Enter events. The starter forwards only activation. To store an edit, pass its string through `main.mjs` and `browser.mojo`, then handle the text event in `Page.update` before its activation check. |
| Canvas drawing and pointer input | **Needs a drawing host.** The starter creates the canvas element. To paint into it or handle a drag, connect the drawing and pointer callbacks as the fractal host does. |
| Other desktop widgets or layouts | **Unsupported by the DOM adapter.** A slider, for example, needs an HTML control mapping, its range and value, and an event carrying the new value into Mojo. Unknown widget and container layout kinds raise an error. |
| Browser services | **Available through JavaScript.** For example, a Mojo component that needs local storage requires a host function to read or write it. |

These capabilities apply to the starter’s `Component` and `ColumnView` path. The higher-level desktop `moxi.authoring` runner and the experimental SVG graph host use different entry points. Any Mojo dependency you bring over must also compile for the Wasm target. [DOM adapter](../native/hosts/moxi_web_view.mjs) · [Fractal drawing host](../experiments/fractal-web/demo.mjs) · [Text-event bridge](../experiments/fractal-web/runtime.mjs) · [SVG graph host](browser-moxi-runtime.md) · [Authoring API comparison](authoring/comparisons.md)

## How does authoring compare with React, Vue, Svelte and Solid?

For the same counter, these are the state declaration and the button you write inside each component.

| Framework | State | Button |
| --- | --- | --- |
| [React](https://react.dev/reference/react/useState) | `const [count, setCount] = useState(0)` | `<button onClick={() => setCount(n => n + 1)}>Count: {count}</button>` |
| [Vue](https://vuejs.org/guide/essentials/reactivity-fundamentals.html) | `const count = ref(0)` in `<script setup>` | `<button @click="count++">Count: {{ count }}</button>` in the template |
| [Svelte](https://svelte.dev/docs/svelte/$state) | `let count = $state(0)` in `<script>` | `<button onclick={() => count++}>Count: {count}</button>` |
| [Solid](https://docs.solidjs.com/tutorial/signals/) | `const [count, setCount] = createSignal(0)` | `<button onClick={() => setCount(n => n + 1)}>Count: {count()}</button>` |

In all four, you attach the click handler where you declare the HTML button. React schedules a component render when you call the setter. Vue tracks the ref read by the template, Svelte compiles the binding to reactive state, and Solid tracks the signal read by the button’s text. In Moxi you declare a widget by ID, handle its event in Mojo, and explicitly report when the view needs rebuilding.

For a browser-only form that needs links, file inputs or third-party web components, HTML templates or JSX let you use those elements directly. Moxi pays off when the same screen and its behavior belong on desktop and web, or when the interaction depends on computation you already have in Mojo. The tradeoff is maintaining a Wasm build and extending the host for browser features your app needs.
