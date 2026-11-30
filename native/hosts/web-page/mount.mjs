import {MoxiWidgetView, WidgetEvent} from "../moxi_web_view.mjs";
import {createMemory64Allocator, supportsMemory64} from "../../../experiments/shared/memory64.mjs";
import {compilerImports} from "../../../experiments/shared/compiler-imports.mjs";
import {widgetImport} from "../../../experiments/shared/widget-import.mjs";

async function loadRuntime(url, revision) {
  if (!supportsMemory64()) throw new Error("This page needs WebAssembly memory64.");
  const response = await fetch(url, revision ? {headers: {"If-Match": `"${revision}"`}} : {});
  if (!response.ok) throw new Error(`Could not load the Moxi page (${response.status}).`);

  let wasm;
  let widgets = [];
  const allocator = createMemory64Allocator({
    memory: () => wasm.memory,
    heapLimit: 64 * 1024 * 1024,
  });
  const decoder = new TextDecoder("utf-8", {fatal: true});
  const readText = (ptr, size) => decoder.decode(allocator.range(ptr, size));
  let savedState;
  const {instance} = await WebAssembly.instantiate(await response.arrayBuffer(), {env: {
    ...compilerImports(allocator),
    moxi_reload_state: (ptr, size) => { savedState = readText(ptr, size); },
    moxi_widget: widgetImport(readText, widget => widgets.push(widget)),
  }});
  wasm = instance.exports;
  allocator.initialize(wasm.__heap_base.value);
  const page = wasm.mount();
  const encoder = new TextEncoder();
  function withText(value, consume) {
    const bytes = encoder.encode(value);
    const ptr = allocator.alloc(1, bytes.length);
    try {
      allocator.range(ptr, bytes.length).set(bytes);
      return consume(ptr, bytes.length);
    } finally {
      allocator.free(ptr);
    }
  }
  return {
    render(width, height) {
      widgets = [];
      wasm.render(page, width, height);
      return widgets;
    },
    dispatch(id, kind, value) {
      if (kind === WidgetEvent.replaceText) {
        return withText(value, (ptr, size) => wasm.widget_event(page, id, kind, ptr, size));
      }
      return wasm.widget_event(page, id, kind, 0n, 0);
    },
    save() {
      wasm.save_state(page);
      return savedState;
    },
    restore(state) {
      if (state !== undefined && !withText(state, (ptr, size) => wasm.restore_state(page, ptr, size))) {
        throw new Error("The new Page could not restore the current state. Reload to start fresh.");
      }
    },
  };
}

async function mount(root) {
  const url = new URL(root.dataset.moxiPage, document.baseURI);
  let runtime = await loadRuntime(url);
  let widgets;
  const view = new MoxiWidgetView(root, (id, kind, value) => {
    if (runtime.dispatch(id, kind, value)) {
      refresh();
    } else if (kind === WidgetEvent.replaceText || kind === WidgetEvent.activate) {
      view.render(widgets);
    }
  });
  function refresh() {
    widgets = runtime.render(root.clientWidth, window.innerHeight);
    view.render(widgets);
  }
  refresh();
  window.addEventListener("resize", refresh);
  return async function prepareSwap(revision) {
    const next = await loadRuntime(url, revision);
    return () => {
      // Capture after fetching so edits made during compilation/loading survive.
      next.restore(runtime.save());
      const nodes = next.render(root.clientWidth, window.innerHeight);
      const previous = runtime;
      const previousWidgets = widgets;
      try {
        view.render(nodes);
      } catch (error) {
        view.render(widgets);
        throw error;
      }
      runtime = next;
      widgets = nodes;
      return () => {
        runtime = previous;
        widgets = previousWidgets;
        view.render(widgets);
      };
    };
  };
}

const pages = Array.from(document.querySelectorAll("[data-moxi-page]"), root =>
  mount(root).catch(error => { root.textContent = error.message; })
);

export async function prepareHotReload(revision) {
  const prepare = await Promise.all(pages);
  if (prepare.some(page => !page)) {
    return () => location.reload();
  }
  const swaps = await Promise.all(prepare.map(page => page(revision)));
  return () => {
    const undo = [];
    try {
      for (const swap of swaps) undo.push(swap());
    } catch (error) {
      for (const rollback of undo.reverse()) rollback();
      throw error;
    }
  };
}
