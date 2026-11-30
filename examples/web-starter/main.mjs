import {MoxiWidgetView, WidgetEvent} from "../../native/hosts/moxi_web_view.mjs";
import {createMemory64Allocator, supportsMemory64} from "../../experiments/shared/memory64.mjs";
import {compilerImports} from "../../experiments/shared/compiler-imports.mjs";
import {widgetImport} from "../../experiments/shared/widget-import.mjs";

const root = document.querySelector("#app");

async function start() {
  if (!supportsMemory64()) throw new Error("This page needs WebAssembly memory64.");
  const response = await fetch(new URL("./dist/page.wasm", import.meta.url));
  if (!response.ok) throw new Error("Build the page with build.sh, then reload.");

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
  const view = new MoxiWidgetView(root, (id, kind) => {
    if (kind === WidgetEvent.activate && wasm.activate(page, id)) refresh();
  });
  function refresh() {
    widgets = [];
    wasm.render(page, root.clientWidth, window.innerHeight);
    view.render(widgets);
  }
  refresh();
  window.addEventListener("resize", refresh);
}

start().catch(error => { root.textContent = error.message; });
