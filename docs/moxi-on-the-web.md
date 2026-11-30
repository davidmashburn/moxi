# Build a web app with Moxi

In Moxi, a Mojo component owns the state, controls and event handlers for a screen. The web host turns those controls into HTML. Start with one button, add a second, then run that same component in a desktop window.

For timing data, see the [fractal benchmarks](fractal-benchmarks.md#browser-throughput). They compare Moxi/Wasm with the original JavaScript Canvas 2D renderer and [measure the cost of updating HTML controls from Mojo](fractal-benchmarks.md#cost-of-updating-the-browser-controls).

## How Mojo, JavaScript and HTML work together

For a page built from supported controls, the only source file you need to write is `app.mojo`. The build supplies the HTML page and the JavaScript it runs.

| Layer | What runs in the browser | When you edit it |
| --- | --- | --- |
| Mojo | The component compiles to WebAssembly (Wasm). It owns the app state, describes the controls in `build`, and handles events in `update`. | To change what your app shows or does. |
| JavaScript | The host loads Wasm. Its DOM adapter creates and updates HTML elements and forwards user input to Mojo. | To connect a browser API. A new kind of widget event also needs a matching Mojo entry in the shared bridge. |
| HTML | The generated page supplies a mount point (`<main data-moxi-page="./page.wasm">`) and a module script. The controls appear inside that element as the app runs. | To change the title or surrounding markup, copy the default HTML to `page.html` beside `app.mojo` and edit it. The build uses your copy. |

![Widget descriptions flow from Mojo through JavaScript to HTML controls. A click travels back through JavaScript to Mojo with the control ID.](moxi-web-architecture.svg)

On the first render, Mojo declares a button labeled **Count: 0**. JavaScript creates a real HTML button. Click it, or press Enter while it has focus, and the host passes its ID to Mojo. Mojo increments the count and returns `True`. The host requests a fresh view and changes the existing button’s label to **Count: 1**, preserving focus. [Mojo component](../examples/web-starter/app.mojo) · [Wasm entry points](../native/hosts/web-page/browser.mojo) · [JavaScript host](../native/hosts/web-page/mount.mjs) · [HTML page](../native/hosts/web-page/index.html)

## Start a new app

The web backend is experimental. Building from source currently requires Apple Silicon, Pixi, Python 3 and Apple Clang 21.0.0 (build `clang-2100.3.34.2`, reported by `clang --version`). Pixi supplies Mojo and the linker. To run the result, use a browser with WebAssembly memory64 support, such as current Chrome. [Build requirements](../native/hosts/web-page/build.sh)

From the root of a Moxi checkout, create a directory for your app and start with the counter component.

```sh
pixi install
mkdir -p examples/my-app
cp examples/web-starter/app.mojo examples/my-app/
pixi run web-build examples/my-app
python3 -m http.server 8776 --bind 127.0.0.1 --directory examples/my-app/dist/site
```

Open [your local app](http://127.0.0.1:8776/) and click **Count: 0**. It changes to **Count: 1**. To publish, copy the contents of `examples/my-app/dist/site/` to a static host. That directory includes the Wasm, HTML and JavaScript modules the browser needs.

## What HTML and JavaScript does the build produce?

`web-build` compiles your Mojo component into `page.wasm`. It copies the HTML and JavaScript into `dist/site/`. A different Mojo screen can use exactly the same HTML and JavaScript.

| Output | Where it comes from |
| --- | --- |
| `index.html` | A copy of your app’s optional `page.html`, or the default shell containing an empty mount element and a module script. |
| `page.wasm` | Your compiled `Page` and the Mojo code that exposes mounting, rendering and event handling to the host. |
| `native/hosts/` and `experiments/shared/` | Shared ES modules copied with their relative paths intact. They load Wasm, exchange widget descriptions and input, and update the DOM. |

For the starter, **View Page Source** shows the empty mount element. After the module runs, **Inspect Element** shows a real HTML button inside it. Changing the label in Mojo changes what Wasm asks the host to render. The build emits neither a JavaScript version of `Page` nor prerendered control markup. The reload client is added only by the development server. [Build script](../native/hosts/web-page/build.sh) · [Default HTML](../native/hosts/web-page/index.html)

## Embed Moxi in an existing HTML or JavaScript app

Suppose your site serves the contents of `dist/site/` at `/tools/counter/`. Keep the directory tree together so the loader can import its helpers. In your existing HTML, put an empty element wherever the counter belongs and load the module once.

```html
<section aria-label="Counter" data-moxi-page="/tools/counter/page.wasm"></section>
<script type="module" src="/tools/counter/native/hosts/web-page/mount.mjs"></script>
```

Your existing JavaScript can keep managing navigation and surrounding controls. If you already have an ES module entry point, you can replace the script tag above with `await import("/tools/counter/native/hosts/web-page/mount.mjs")` after the mount element exists. The Wasm URL is resolved against the HTML document’s base URL.

The loader scans for mount elements once. Give Moxi ownership of each element’s children and keep that element in place. A stable region alongside a framework-managed root works with the stock host. For a route or component that repeatedly mounts and unmounts, an `<iframe src="/tools/counter/" title="Counter"></iframe>` gives the page its own lifetime. Mounting directly into a dynamic component would require explicit mount and cleanup hooks in the host. [Loader and mount lifecycle](../native/hosts/web-page/mount.mjs)

## Live reload or hot reload during development

Run **one** of these commands from the repository root. Each builds the app, serves it on localhost and watches for edits until you press Ctrl+C. Stop the static server above first, or add `--port 8777` to use another port.

| Command | What happens when you change the counter’s button label at count 7 |
| --- | --- |
| `pixi run web-live-reload examples/my-app` | The browser reloads the whole page. The new label appears and the count starts at 0. |
| `pixi run web-hot-reload examples/my-app` | The browser swaps in the new Wasm module. The starter keeps the count at 7 and the existing button keeps focus. |

**To preserve your own state**, have `Page` implement `WebReloadState` from `moxi.web_reload`. Its `save_reload_state(self) -> String` method writes the values you want to keep. Its `restore_reload_state(mut self, state: String) -> Bool` method reads them into the newly constructed component. The starter saves its count as decimal text. For a model that changes shape, the restore method can migrate an older format or return `False`. A refused restore leaves the old app running and reports the reason in the browser console. You can edit again or refresh to start fresh. Pages without hooks start with their initial state on each swap. [Counter implementation](../examples/web-starter/app.mojo)

Both commands watch Mojo files in the app and Moxi source directories, the optional `page.html`, and the shared web build and host files. A compiler error appears in the terminal while the last successful build stays interactive. Changes to the generated HTML or JavaScript trigger a full reload in either mode. The development server uses a temporary build directory. Use `web-build` to produce a site for publication.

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

To run your component on macOS, copy the desktop entry and launcher with `cp examples/web-starter/{window.mojo,run-desktop.sh} examples/my-app/`, then run `bash examples/my-app/run-desktop.sh` from the repository root. Try the same buttons in the macOS window. Both builds import `Page` from `app.mojo`. Each running app has its own count.

| | Desktop | Web |
| --- | --- | --- |
| Entry point | `window.mojo` creates `App[Page]` and runs the window event loop. | `browser.mojo` exposes the component to JavaScript. |
| Display and input | Moxi lays out and draws the controls and routes window events. | The shared `mount.mjs` module loads Wasm, mounts controls into the page and refreshes them on an action or resize. The browser supplies HTML button behavior. |

[Desktop entry](../examples/web-starter/window.mojo) · [Browser entry](../native/hosts/web-page/browser.mojo) · [Page host](../native/hosts/web-page/mount.mjs)

## What works out of the box?

| Capability | Current support |
| --- | --- |
| Labels, buttons, checkboxes | **Ready to use.** Declare them in Mojo. Buttons and checkboxes send activation events. For a checkbox, toggle its Boolean in the component and build the next view from that value. |
| Rows, columns and grids | **Ready to use.** The adapter maps these containers to CSS flexbox and grid. It can display portal children in a flex container, but doesn’t reproduce desktop portal clipping or scrolling. |
| Single-line text input | **Ready to use.** Handle `TEXT_INPUT_KIND` in `update` before the counter’s activation-only guard. Store `event.text`, the full edited value. Enter arrives as `KEY_DOWN_KIND` with `KEY_ENTER`. Import these constants from `moxi.event` and build the field from its stored value. |
| Canvas drawing and pointer input | **Needs a drawing host.** The shared host creates the canvas element. To paint into it or handle a drag, connect the drawing and pointer callbacks as the fractal host does. |
| Other desktop widgets or layouts | **Unsupported by the DOM adapter.** A slider, for example, needs an HTML control mapping, its range and value, and an event carrying the new value into Mojo. Unknown widget and container layout kinds raise an error. |
| Browser services | **Available through JavaScript.** For example, a Mojo component that needs local storage requires a host function to read or write it. |

These capabilities apply to the shared host’s `Component` and `ColumnView` path. The higher-level desktop `moxi.authoring` runner and the experimental SVG graph host use different entry points. Any Mojo dependency you bring over must also compile for the Wasm target. [DOM adapter](../native/hosts/moxi_web_view.mjs) · [Fractal drawing host](../experiments/fractal-web/demo.mjs) · [Text-event bridge](../experiments/fractal-web/runtime.mjs) · [SVG graph host](browser-moxi-runtime.md) · [Authoring API comparison](authoring/comparisons.md)

### Which features should Moxi automate next?

A standard Moxi control should work as soon as you declare it in Mojo. Its HTML element, accessible name, enabled state, keyboard behavior and event conversion belong in the shared host. A slider is a good next test. Changing it with a mouse or arrow key should deliver the same value change to `Page.update`. Adding a second slider should require only a new ID and the Mojo state it controls.

Canvas needs a different default. A reusable drawing host could handle resizing, frame presentation and pointer capture while the app supplies the drawing code. Browser-only services such as file selection and storage make sense as opt-in adapters. These are proposed extensions.

## How do Moxi, React, Vue, Svelte, Solid and Marko implement a counter?

For the same counter, these are the state declaration and the button you write inside each component.

| Framework | State | Button |
| --- | --- | --- |
| [Moxi](../examples/web-starter/app.mojo) | `var count: Int`, initialized with `self.count = 0` | `view.add_button_to(column, COUNT_BUTTON, String("Count: ", self.count), 36)` |
| [React](https://react.dev/reference/react/useState) | `const [count, setCount] = useState(0)` | `<button onClick={() => setCount(n => n + 1)}>Count: {count}</button>` |
| [Vue](https://vuejs.org/guide/essentials/reactivity-fundamentals.html) | `const count = ref(0)` in `<script setup>` | `<button @click="count++">Count: {{ count }}</button>` in the template |
| [Svelte](https://svelte.dev/docs/svelte/$state) | `let count = $state(0)` in `<script>` | `<button onclick={() => count++}>Count: {count}</button>` |
| [Solid](https://docs.solidjs.com/tutorial/signals/) | `const [count, setCount] = createSignal(0)` | `<button onClick={() => setCount(n => n + 1)}>Count: {count()}</button>` |
| [Marko](https://markojs.com/docs/reference/reactivity) | `<let/count=0>` | `<button onClick() { count++ }>Count: ${count}</button>` |

The five JavaScript frameworks attach the click handler where they declare the HTML button. React schedules a component render when you call the setter. Vue tracks the ref read by the template, Svelte compiles the binding to reactive state, and Solid tracks the signal read by the button’s text. Marko updates the text expression that reads the changed tag variable.

Moxi puts the handler in `Page.update`. When `COUNT_BUTTON` receives an activation, the handler runs `self.count += 1` and returns `True` so the host rebuilds the view.

For a browser-only form that needs links, file inputs or third-party web components, HTML templates or JSX let you use those elements directly. Moxi pays off when the same screen and its behavior belong on desktop and web, or when the interaction depends on computation you already have in Mojo. The tradeoff is maintaining a Wasm build and extending the host for browser features your app needs.

## Can the frameworks share state or reactivity?

**With Moxi, values can cross the boundary through a custom adapter. Automatic reactive bindings are unavailable.** A Mojo field lives in Wasm memory. Changing it does not notify React, Vue, Svelte, Solid or Marko. Likewise, changing a framework’s state does not call `Page.update`. The stock host handles Moxi widget events and rendering. Its hot-reload hooks transfer snapshots between versions of a Mojo component, which is a separate operation from subscribing to live state.

For example, suppose a Moxi editor and a JavaScript toolbar both show the selected item. Let one side own the selected ID. If JavaScript owns it, an adapter can forward each changed ID to a Mojo entry point and request a render. When the user selects an item in Moxi, a host callback can send that choice back to the JavaScript owner. This requires application code on both sides of the Wasm boundary. Embedding the screen alone requires none of that wiring.

**Between JavaScript frameworks, a shared store is possible.** For example, a Svelte writable store can notify a React component through a small adapter. Implement React’s `subscribe` using the store’s subscription and supply `getSnapshot` to read its current value. Both components can then display the same count. Each framework still schedules its own UI updates. [React external stores](https://react.dev/reference/react/useSyncExternalStore) · [Svelte store contract](https://svelte.dev/docs/svelte/stores#Store-contract)
