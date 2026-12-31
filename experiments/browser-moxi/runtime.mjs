import {GraphLimits, graphTransfer, validateGraph} from './fdg/input.mjs';
export {Control, AppField, NodeField, validateGraph} from './fdg/input.mjs';
import {createMemory64Allocator, supportsMemory64} from '../../native/hosts/web-shared/memory64.mjs';
export {supportsMemory64};
/** Explicit single-threaded memory64 runtime for the experimental browser subset. */
export const Limits = Object.freeze({memory: 64 * 1024 * 1024, instances: 8, ...GraphLimits, textBytes: 512, dimension: 4096});
export const Status = Object.freeze({ok: 0, invalidHandle: -1, invalidInput: -2, unsupported: -3});
export const EventKind = Object.freeze({down: 1, key: 2, text: 3, up: 5, move: 6, frame: 10, scroll: 11, cancel: 19, action: 20});
export const RuntimeState = Object.freeze({ready: 'ready', failed: 'failed', disposed: 'disposed'});
export const DiagnosticImports = Object.freeze(['KGEN_CompilerRT_GetStackTrace', 'write', 'dup', 'fdopen', 'fflush', 'fclose', 'KGEN_CompilerRT_fprintf']);
const clock = () => performance.now();

export const Capability = Object.freeze({text:1, wheel:2, animation:4, graph:8});
export const ViewFlag = Object.freeze({dirty:1, animating:2, handled:4});
const ABI_VERSION = 1;
const knownCapabilities = Object.values(Capability).reduce((a,b)=>a|b,0);

function validateApplication(exports, imports) {
  const required = ['moxi_abi_version','moxi_capabilities','moxi_status','moxi_create',
    'moxi_destroy','moxi_event','moxi_render','moxi_resize'];
  for (const name of required) {
    if (typeof exports[name] !== 'function') throw new Error(`Moxi ABI v${ABI_VERSION} requires ${name}`);
  }
  const version = exports.moxi_abi_version();
  if (version !== ABI_VERSION) throw new Error(`Moxi ABI version ${version}, expected ${ABI_VERSION}`);
  const caps = exports.moxi_capabilities();
  if (!Number.isInteger(caps) || (caps & ~knownCapabilities)) throw new Error(`Unsupported Moxi capabilities: ${caps}`);
  if (caps & Capability.graph) {
    for (const name of ['moxi_inspect','moxi_set_graph_tools']) {
      if (typeof exports[name] !== 'function') throw new Error(`Graph module requires ${name}`);
    }
  } else if (imports.some(i=>i.name.startsWith('moxi_graph_'))) {
    throw new Error('Graph imports require the graph capability');
  }
  return caps;
}

export function instantiateMoxi(bytes, options) {
  return instantiate(bytes, options, validateApplication);
}

// Only the independently linked IR audit fixture lacks the application ABI.
export function instantiateAuditFixture(bytes) {
  return instantiate(bytes, {}, () => 0);
}

async function instantiate(bytes, {heapLimit = Limits.memory, memory64 = supportsMemory64()} = {}, validate) {
  if (!memory64) throw new Error('Unsupported runtime: WebAssembly memory64 is required; no JavaScript graph fallback');
  if (!Number.isSafeInteger(heapLimit) || heapLimit < 65536 || heapLimit > Limits.memory) throw new RangeError('invalid heap limit');
  const started = clock();
  let instance, state = RuntimeState.ready, failure = null;
  let nextHandle = 1n, textInput = new Uint8Array(), transferMs = 0;
  const handles = new Map(), frames = new Map();
  const decoder = new TextDecoder('utf-8', {fatal: true});
  const allocator = createMemory64Allocator({memory: () => instance?.exports.memory, heapLimit});
  const {range: memoryRange, alloc, free} = allocator;
  function readText(pointer, size) { return decoder.decode(memoryRange(pointer, size)); }
  const fmax = (a,b) => Number.isNaN(a) ? b : Number.isNaN(b) ? a : Math.max(a,b);
  const fmin = (a,b) => Number.isNaN(a) ? b : Number.isNaN(b) ? a : Math.min(a,b);
  const graphs = graphTransfer();
  const env = {
    KGEN_CompilerRT_AlignedAlloc: alloc, KGEN_CompilerRT_AlignedFree: free,
    sin: Math.sin, cos: Math.cos, fmax, fmin, fmaxf: fmax, fminf: fmin,
    // wasm64 C ABI lowers i128 return to a result pointer, then low/high limbs.
    __multi3: (out, al, ah, bl, bh) => {
      const a = (BigInt.asUintN(64, ah) << 64n) | BigInt.asUintN(64, al);
      const b = (BigInt.asUintN(64, bh) << 64n) | BigInt.asUintN(64, bl);
      const result = BigInt.asUintN(128, a * b);
      const range = memoryRange(out, 16);
      const view = new DataView(range.buffer, range.byteOffset, range.byteLength);
      view.setBigUint64(0, BigInt.asUintN(64, result), true); view.setBigUint64(8, result >> 64n, true);
    },
    moxi_can_create: () => handles.size < Limits.instances && nextHandle < 2n ** 63n ? 1 : 0,
    moxi_register: address => {
      if (handles.size >= Limits.instances || nextHandle >= 2n ** 63n) throw new Error('handle capacity');
      const handle = nextHandle++; handles.set(handle, address); return handle;
    },
    moxi_resolve: handle => handles.get(handle) ?? 0n,
    moxi_forget: handle => { handles.delete(handle); frames.delete(handle); },
    ...graphs.imports,
    moxi_text_size: () => textInput.length,
    moxi_text_byte: i => textInput[i],
    moxi_svg: (handle, ptr, length) => {
      const start = clock(); frames.set(handle, {svg: readText(ptr, length), semantics: []}); transferMs += clock() - start;
    },
    moxi_semantic: (handle, id, parent_id, role, lp, ln, vp, vn, x, y, width, height, enabled, focused, selected, actions) => {
      const start = clock();
      frames.get(handle).semantics.push({id, parent_id, role, label: readText(lp, ln), value: readText(vp, vn), bounds: {x,y,width,height}, enabled: !!enabled, focused: !!focused, selected: !!selected, actions});
      transferMs += clock() - start;
    },
  };
  for (const name of DiagnosticImports) env[name] = () => { throw new Error(`Unsupported Mojo diagnostic path: ${name}; module must be discarded`); };
  const module = await WebAssembly.compile(bytes);
  const imports = WebAssembly.Module.imports(module);
  for (const item of imports) if (item.module !== 'env' || item.kind !== 'function' || !Object.hasOwn(env, item.name)) throw new Error(`Unapproved runtime import: ${item.module}.${item.name}`);
  instance = await WebAssembly.instantiate(module, {env});
  const capabilities = validate(instance.exports, imports);
  const lifetime = new AbortController();
  allocator.initialize(instance.exports.__heap_base.value);
  const startupMs = clock() - started;
  function invoke(name, ...args) {
    if (state !== RuntimeState.ready) throw new Error(`Moxi runtime ${state}: ${failure ?? ''}`);
    if (!Object.hasOwn(instance.exports, name) || !name.startsWith('moxi_')) throw new TypeError('unknown ABI operation');
    try { return instance.exports[name](...args); }
    catch (error) {
      // Unwinding a foreign JS exception cannot run Mojo destructors. Never reuse
      // any object after a trap; discard the whole memory instance on dispose.
      state = RuntimeState.failed; failure = String(error); handles.clear(); frames.clear(); lifetime.abort(error); throw error;
    }
  }
  function check(status) { if (status !== Status.ok) throw new RangeError(`Moxi operation rejected: ${status}`); }
  function validateInitial(initial) {
    if (initial === undefined) return null;
    if (!(capabilities & Capability.graph)) throw new TypeError('This application takes no initial input');
    return validateGraph(initial);
  }
  function create({width = 1000, height = 760, graph = null, initial = graph ?? undefined} = {}) {
    const input = validateInitial(initial);
    const handle = capabilities & Capability.graph
      ? graphs.create(invoke, width, height, input)
      : invoke('moxi_create', width, height, 1);
    if (handle === 0n) throw new RangeError('Moxi creation rejected: dimensions, initial input, or instance capacity');
    let disposed = false;
    function owned() { if (disposed) throw new Error('Moxi owner disposed'); }
    return Object.freeze({
      handle,
      status() { owned(); return invoke('moxi_status', handle); },
      event(kind, {x = 0, y = 0, value = 0, key = 0, modifiers = 0} = {}) { owned(); check(invoke('moxi_event', handle, kind, x, y, value, key, modifiers)); },
      text(text) {
        owned(); textInput = new TextEncoder().encode(text);
        try { this.event(EventKind.text); } finally { textInput = new Uint8Array(); }
      },
      resize(width, height) { owned(); check(invoke('moxi_resize', handle, width, height)); },
      inspect(index, field) { owned(); return invoke('moxi_inspect', handle, index, field); },
      render() {
        owned(); const start = clock(), transferBefore = transferMs;
        check(invoke('moxi_render', handle));
        return {...frames.get(handle), sceneMs: clock() - start - (transferMs - transferBefore), transferMs: transferMs - transferBefore};
      },
      dispose() { if (disposed) return false; check(invoke('moxi_destroy', handle)); disposed = true; return true; },
    });
  }
  return Object.freeze({create, invoke, capabilities, validateInitial, signal:lifetime.signal,
    stats: () => ({state, failure, ...allocator.stats(), instances: handles.size, wasmBytes: bytes.byteLength, startupMs, imports: imports.map(i => i.name)}),
    dispose() {
      try {
        if (state === RuntimeState.ready) for (const handle of [...handles.keys()]) check(invoke('moxi_destroy', handle));
      } finally {
        instance = null; handles.clear(); frames.clear(); allocator.reset(); state = RuntimeState.disposed;
        lifetime.abort();
      }
    },
  });
}
