# Build a web app with Moxi

In Moxi, a Mojo component owns the state, controls and event handlers for a screen. The web host turns those controls into HTML. Start with one button, add a second, then run that same component in a desktop window.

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

`build` declares a column with 12 points of padding, 8 points between controls and a 36-point button. The web build compiles this component to WebAssembly (Wasm). When someone presses the HTML button, JavaScript sends its stable ID, `COUNT_BUTTON`, to `update`. Returning `True` requests a fresh view. The adapter changes the text on the existing button, preserving keyboard focus.

To add **Reset**, define `comptime RESET_BUTTON = 2` beside `COUNT_BUTTON`. In `build`, insert `view.add_button_to(column, RESET_BUTTON, "Reset", 36)` before `view.layout()`. In `update`, add this branch before the final `return False`.

```mojo
if event.target == RESET_BUTTON:
    self.count = 0
    return True
```

Rebuild, reload, count up and reset. Both buttons use the same JavaScript host.

For a different screen, replace the fields with your application state. Use `build` to group controls into rows, columns or grids and to derive their labels and enabled states. Give each interactive control a distinct, stable ID and handle its actions in `update`. [Layout and control methods](../src/moxi/column_view.mojo)

## What changes between desktop and web?

Run `bash examples/my-app/run-desktop.sh` from the repository root. Try the same buttons in the macOS window. Both builds import `Page` from `app.mojo`. Each running app has its own count.

| | Desktop | Web |
| --- | --- | --- |
| Entry point | `window.mojo` creates `App[Page]` and runs the window event loop. | `browser.mojo` exposes the component to JavaScript. |
| Display and input | Moxi lays out and draws the controls and routes window events. | `main.mjs` (a JavaScript module) loads Wasm, mounts controls into the page and refreshes them on an action or resize. The browser supplies HTML button behavior. |

[Desktop entry](../examples/web-starter/window.mojo) · [Browser entry](../examples/web-starter/browser.mojo) · [Page host](../examples/web-starter/main.mjs)

The starter forwards button and checkbox activation. For a text field, the adapter already supplies the edited string. Carry it into Wasm in `main.mjs`, deliver a text event from `browser.mojo`, and handle that event in `Page.update` before the activation check. If you add a Wasm entry point, export it in `build.sh`. Browser-specific services such as local storage also go in JavaScript. [DOM adapter](../native/hosts/moxi_web_view.mjs) · [Example of passing text into Wasm](../experiments/fractal-web/runtime.mjs)

The portable UI shown here uses `Component` and `ColumnView`. When bringing over a desktop screen, check its controls against the DOM adapter and its Mojo dependencies against the Wasm build. The higher-level `moxi.authoring` API has a separate desktop runner. [Authoring API comparison](authoring/comparisons.md)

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
