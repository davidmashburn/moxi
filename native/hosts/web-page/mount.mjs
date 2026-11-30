import {MoxiWidgetView, WidgetEvent} from "../moxi_web_view.mjs";
import {createMemory64Allocator, supportsMemory64} from "../../../experiments/shared/memory64.mjs";
import {compilerImports} from "../../../experiments/shared/compiler-imports.mjs";
import {widgetImport} from "../../../experiments/shared/widget-import.mjs";

async function mount(root) {
  if (!supportsMemory64()) throw new Error("This page needs WebAssembly memory64.");
  const response = await fetch(new URL(root.dataset.moxiPage, document.baseURI));
  if (!response.ok) throw new Error(`Could not load the Moxi page (${response.status}).`);

  let wasm;
  let widgets = [];
  const allocator = createMemory64Allocator({
    memory: () => wasm.memory,
    heapLimit: 64 * 1024 * 1024,
  });
  const decoder = new TextDecoder("utf-8", {fatal: true});
  const readText = (ptr, size) => decoder.decode(allocator.range(ptr, size));
  const {instance} = await WebAssembly.instantiate(await response.arrayBuffer(), {env: {
    ...compilerImports(allocator),
    moxi_widget: widgetImport(readText, widget => widgets.push(widget)),
  }});
  wasm = instance.exports;
  allocator.initialize(wasm.__heap_base.value);
  const page = wasm.mount();
  const encoder = new TextEncoder();
  const view = new MoxiWidgetView(root, (id, kind, value) => {
    let changed;
    if (kind === WidgetEvent.replaceText) {
      const bytes = encoder.encode(value);
      const ptr = allocator.alloc(1, bytes.length);
      try {
        allocator.range(ptr, bytes.length).set(bytes);
        changed = wasm.widget_event(page, id, kind, ptr, bytes.length);
      } finally {
        allocator.free(ptr);
      }
    } else {
      changed = wasm.widget_event(page, id, kind, 0n, 0);
    }
    if (changed) {
      refresh();
    } else if (kind === WidgetEvent.replaceText || kind === WidgetEvent.activate) {
      // Restore a native edit or toggle that the component declined.
      view.render(widgets);
    }
  });
  function refresh() {
    widgets = [];
    wasm.render(page, root.clientWidth, window.innerHeight);
    view.render(widgets);
  }
  refresh();
  window.addEventListener("resize", refresh);
}

for (const root of document.querySelectorAll("[data-moxi-page]")) {
  mount(root).catch(error => { root.textContent = error.message; });
}
