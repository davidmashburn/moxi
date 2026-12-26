import {
  MoxiWebHost, MOXI_AX_ROLE_MAP, MOXI_MOD_COMMAND, MOXI_MOD_CONTROL, MOXI_MOD_OPTION, MOXI_MOD_SHIFT,
  MOXI_HOST_ACTION_PRESS,
} from '../../native/hosts/moxi_web_host.mjs';
import {instantiateMoxi, Capability, EventKind, Limits, RuntimeState, ViewFlag} from './runtime.mjs';

const keys = new Map(Object.entries({
  ArrowLeft:1000, ArrowRight:1001, ArrowUp:1002, ArrowDown:1003,
  Home:1004, End:1005, Delete:127, Backspace:8, Enter:13, Escape:27, ' ':32,
}));
const wheelUnit = Object.freeze({line:1, page:2});
const modifiers = event => (event.shiftKey ? MOXI_MOD_SHIFT : 0) |
  (event.metaKey ? MOXI_MOD_COMMAND : 0) | (event.ctrlKey ? MOXI_MOD_CONTROL : 0) |
  (event.altKey ? MOXI_MOD_OPTION : 0);

async function load(module, signal) {
  if (module instanceof ArrayBuffer || ArrayBuffer.isView(module)) return instantiateMoxi(module);
  if (typeof module !== 'string' && !(module instanceof URL)) throw new TypeError('Expected a Wasm URL or bytes');
  const response = await fetch(module, {signal});
  if (!response.ok) throw new Error(`Moxi module fetch failed (${response.status}): ${module}`);
  const bytes = await response.arrayBuffer();
  signal?.throwIfAborted();
  return instantiateMoxi(bytes);
}

/** Mount a trusted, prebuilt module. Startup cancellation ends at resolution. */
export async function mountMoxi(target, {module, signal, ...options}) {
  signal?.throwIfAborted();
  let abort;
  const pending = load(module, signal);
  const cancelled = new Promise((_,reject) => {
    abort = () => reject(signal.reason);
    signal?.addEventListener('abort', abort, {once:true});
  });
  try {
    const runtime = await Promise.race([pending, cancelled]);
    signal?.throwIfAborted();
    const view = attach(target, runtime, options, true);
    if (signal?.aborted) {
      view.dispose();
      signal.throwIfAborted();
    }
    return view;
  } catch (error) {
    // WebAssembly compilation itself cannot be interrupted.
    if (signal?.aborted) pending.then(runtime=>runtime.dispose(), ()=>{});
    throw error;
  } finally {
    signal?.removeEventListener('abort', abort);
  }
}

/** Advanced embedding. The caller owns the runtime and may mount several apps. */
export function mountRuntime(target, runtime, options = {}) {
  return attach(target, runtime, options, false);
}

function attach(target, runtime, {
  initial, onError = console.error, setup, onFrame, onInput, animate = true,
}, owned) {
  const surface = document.createElement('div');
  surface.dataset.moxiSurface = '';
  surface.tabIndex = 0;
  surface.style.cssText = 'position:relative;width:100%;height:100%;touch-action:none';
  const svg = document.createElement('div');
  svg.className = 'svg';
  svg.setAttribute('aria-hidden','true');
  surface.append(svg);
  const listeners = new AbortController();
  let owner, host, lastFrame, input, width, height;
  let closed = false, starting = true, visible = false;

  function dispose() {
    if (closed) return false;
    closed = true;
    listeners.abort();
    host?.stop();
    surface.remove();
    svg.replaceChildren();
    if (owned) runtime.dispose();
    else if (runtime.stats().state === RuntimeState.ready) owner?.dispose();
    return true;
  }
  function fail(error) {
    if (closed) return;
    try { dispose(); } finally { onError(error); }
  }
  const guard = fn => (...args) => {
    if (closed) return;
    try { return fn(...args); }
    catch (error) {
      if (starting) throw error;
      fail(error);
    }
  };
  const listen = (node, name, fn, options) =>
    node.addEventListener(name, guard(fn), {...options, signal:listeners.signal});

  function active() { return visible && !document.hidden && surface.isConnected && !closed; }
  function publish(force = false) {
    if (!active()) return;
    const flags = owner.status();
    if (force || (flags & ViewFlag.dirty)) {
      lastFrame = owner.render();
      const start = performance.now();
      host.presentSVG(lastFrame.svg);
      // The host focuses the active semantic node. A background redraw must
      // never move document focus out of another surface or surrounding HTML.
      host.updateAccessibility(surface.contains(document.activeElement)
        ? lastFrame.semantics : lastFrame.semantics.map(n=>({...n,focused:false})));
      host.accessibilityRoot.style.opacity = 0;
      onFrame?.({sceneMs:lastFrame.sceneMs,transferMs:lastFrame.transferMs,domSubmitMs:performance.now()-start});
    }
    if (animate && (flags & ViewFlag.animating)) host.requestFrame();
    return flags & ViewFlag.handled;
  }
  function layout() {
    const rect = surface.getBoundingClientRect();
    visible = rect.width > 0 && rect.height > 0;
    if (!active()) {
      cancelPointer();
      return;
    }
    if ([rect.width,rect.height].some(n=>n<320 || n>Limits.dimension))
      throw new RangeError(`Moxi surface requires 320–${Limits.dimension} CSS pixels per side`);
    // SVG viewBox dimensions are integer CSS pixels. Match them at every DPR.
    const w = Math.floor(rect.width), h = Math.floor(rect.height);
    const changed = width !== w || height !== h;
    width = w; height = h;
    svg.style.width = w+'px'; svg.style.height = h+'px';
    if (!owner) {
      owner = runtime.create({width,height,initial:input});
      setup?.(owner);
    } else if (changed) owner.resize(width,height);
    publish(changed);
  }
  function cancelPointer() {
    if (!owner || !host?.capturedPointers.size) return;
    // Cancellation updates application state even when painting is suspended.
    owner.event(EventKind.cancel);
    publish();
  }
  function send(fn, event) {
    if (!active() || !owner) return;
    const start = performance.now();
    fn();
    const dispatchMs = performance.now()-start;
    if (publish()) event?.preventDefault();
    onInput?.({dispatchMs,inputToDomMs:performance.now()-start});
  }
  function key(event) {
    const {key} = event;
    // The host's semantic key handler also maps composing and modified keys
    // to actions. Route those keys here once, leaving browser defaults intact
    // unless dispatch actually handles the event.
    if (event.target !== surface && (key === 'Enter' || key === ' ' || key.startsWith('Arrow')))
      event.stopPropagation();
    if (event.defaultPrevented || event.isComposing || key === 'Tab') return;
    const mask = modifiers(event);
    const command = event.ctrlKey || event.metaKey;
    if (event.altKey || (command && key.toLowerCase() !== 'a' && !key.startsWith('Arrow'))) return;
    const code = command && key.toLowerCase() === 'a' ? 97 : keys.get(key);
    const text = !command && (runtime.capabilities & Capability.text) && [...key].length === 1 &&
      lastFrame?.semantics.some(node=>node.focused && MOXI_AX_ROLE_MAP[node.role] === 'textbox');
    if (!text && code === undefined) return;
    if (text) send(()=>owner.text(key),event);
    else send(()=>owner.event(EventKind.key,{key:code,modifiers:mask}),event);
  }
  function wheel(event) {
    if (event.defaultPrevented || !event.deltaY || event.ctrlKey || event.metaKey) return;
    const rect = surface.getBoundingClientRect();
    const unit = event.deltaMode === wheelUnit.line ? 16 : event.deltaMode === wheelUnit.page ? height : 1;
    const value = Math.max(-16,Math.min(16,-event.deltaY * unit / 40));
    send(()=>owner.event(EventKind.scroll,{
      x:event.clientX-rect.left,y:event.clientY-rect.top,value,modifiers:modifiers(event),
    }),event);
  }
  try {
    runtime.signal.throwIfAborted();
    input = runtime.validateInitial(initial) ?? undefined;
    target.append(surface);
    // The scalar key and wheel callbacks lack DOM cancellation and deltaMode.
    // Keep pointer capture, resize, semantics, SVG and RAF in MoxiWebHost.
    listen(surface,'keydown',key,{capture:true});
    if (runtime.capabilities & Capability.wheel) listen(surface,'wheel',wheel,{passive:false});
    listen(document,'visibilitychange',layout);
    listen(window,'blur',cancelPointer);
    listen(surface,'pointerdown',event=>{
      if (event.button === 0) surface.focus({preventScroll:true});
    });
    listen(surface,'lostpointercapture',event=>{
      if (host.capturedPointers.has(event.pointerId)) {
        cancelPointer();
        host.capturedPointers.delete(event.pointerId);
      }
    });
    host = new MoxiWebHost(surface, {
      resize:guard(layout),
      event:guard((kind,id,x,y,buttons,modifiers)=>send(()=>owner.event(kind,{x,y,modifiers}))),
      accessibilityAction:guard((key,value)=>{
        const node = lastFrame?.semantics.find(n=>n.id===key);
        if (node?.enabled && (node.actions & value) && value === MOXI_HOST_ACTION_PRESS)
          send(()=>owner.event(EventKind.action,{key,value}));
      }),
      frame:guard(()=>{
        if (active() && owner && animate && (owner.status() & ViewFlag.animating)) {
          owner.event(EventKind.frame);
          publish();
        }
      }),
    }, {svgTarget:svg,accessibilityTarget:surface,continuousFrames:false});
    listen(runtime.signal,'abort',()=>{
      if (starting) return;
      if (runtime.stats().state === RuntimeState.failed) fail(runtime.signal.reason);
      else dispose();
    });
    host.start();
    // Run after the host dispatches pointerdown. Replacing the SVG during
    // dispatch can detach the mousedown target. WebKit then blurs the focused
    // semantic node before a surface mousedown listener could intervene.
    listen(surface,'pointerdown',event=>{
      if (event.button === 0 && active() && (owner?.status() & ViewFlag.handled))
        event.preventDefault();
    });
    starting = false;
    return Object.freeze({
      dispose, get owner(){return owner;}, get lastFrame(){return lastFrame;},
      refresh:guard(()=>publish(true)),
      setAnimate:guard(value=>{animate=value; publish();}),
      stats:()=>runtime.stats(),
    });
  } catch (error) {
    dispose();
    throw error;
  }
}
