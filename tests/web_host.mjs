import assert from "node:assert/strict";
import {createMemory64Allocator} from "../native/hosts/web-shared/memory64.mjs";
import {
  MoxiWebHost,
  MoxiRasterPresenter,
  accessibilityAttributes,
  MOXI_AX_ROLE_MAP,
  MOXI_HOST_POINTER_DOWN,
  MOXI_HOST_POINTER_UP,
  MOXI_HOST_SCROLL,
  MOXI_HOST_TEXT_INPUT,
  MOXI_HOST_WINDOW_RESIZED,
  MOXI_MOD_COMMAND,
  MOXI_MOD_CONTROL,
  MOXI_MOD_OPTION,
  MOXI_MOD_SHIFT,
} from "../native/hosts/moxi_web_host.mjs";

class FakeSurface {
  constructor() {
    this.listeners = new Map();
    this.width = 0;
    this.height = 0;
    this.captures = [];
    this.releases = [];
  }

  addEventListener(type, handler) {
    this.listeners.set(type, handler);
  }

  removeEventListener(type) {
    this.listeners.delete(type);
  }

  getBoundingClientRect() {
    return {left: 10, top: 20, width: 320, height: 180};
  }

  setPointerCapture(pointerId) {
    this.captures.push(pointerId);
  }

  releasePointerCapture(pointerId) {
    this.releases.push(pointerId);
  }

  emit(type, event) {
    const handler = this.listeners.get(type);
    if (handler) handler(event);
  }
}

const surface = new FakeSurface();
const events = [];
const resizes = [];
const text = [];
const scrolls = [];
let wheelPrevented = false;
const host = new MoxiWebHost(surface, {
  event: (...value) => events.push(value),
  resize: (...value) => resizes.push(value),
  text: (...value) => text.push(value),
  scroll: (...value) => scrolls.push(value),
});

assert.equal(host.start(), true);
assert.equal(host.start(), false);
surface.emit("pointerdown", {
  clientX: 14,
  clientY: 27,
  pointerId: 3,
  buttons: 1,
  shiftKey: true,
  metaKey: true,
  ctrlKey: true,
  altKey: true,
});
assert.deepEqual(events[0], [
  MOXI_HOST_POINTER_DOWN,
  3,
  4,
  7,
  1,
  MOXI_MOD_SHIFT | MOXI_MOD_COMMAND | MOXI_MOD_CONTROL | MOXI_MOD_OPTION,
]);
assert.deepEqual(surface.captures, [3]);
surface.emit("pointerup", {clientX: 14, clientY: 27, pointerId: 3, buttons: 0});
assert.deepEqual(events[1], [MOXI_HOST_POINTER_UP, 3, 4, 7, 0, 0]);
assert.deepEqual(surface.releases, [3]);
surface.emit("wheel", {
  clientX: 18,
  clientY: 32,
  deltaX: 4,
  deltaY: 12,
  shiftKey: true,
  cancelable: true,
  preventDefault: () => { wheelPrevented = true; },
});
assert.equal(wheelPrevented, true);
assert.deepEqual(scrolls[0], [4, 12, 8, 12, MOXI_MOD_SHIFT]);
host.resize(320, 180, 2);
assert.equal(resizes.at(-1)[0], 320);
assert.equal(resizes.at(-1)[2], 2);
assert.equal(surface.width, 640);
host.text("hello", 1, 3);
assert.deepEqual(text.at(-1), ["hello", 1, 3]);
host.presentSVG("<svg/>");
assert.equal(host.lastSVG, "<svg/>");
assert.equal(host.stop(), true);
assert.equal(host.stop(), false);
assert.equal(events.some(event => event[0] === MOXI_HOST_WINDOW_RESIZED), false);
assert.equal(text.length, 1);
assert.equal(MOXI_HOST_TEXT_INPUT, 3);
assert.equal(MOXI_AX_ROLE_MAP[8], "slider");
assert.deepEqual(
  accessibilityAttributes({
    role: 8,
    label: "Volume",
    hint: "Adjust output level",
    enabled: false,
    has_value_range: true,
    value_min: 0,
    value_max: 10,
    value_now: 4,
    focused: true,
  }),
  {
    role: "slider",
    "aria-label": "Volume",
    "aria-description": "Adjust output level",
    "aria-disabled": "true",
    "aria-valuemin": "0",
    "aria-valuemax": "10",
    "aria-valuenow": "4",
    tabIndex: "0",
  },
);
const semanticSnapshot = [{id: 10, role: 2, label: "Save", bounds: {x: 2, y: 3, width: 80, height: 24}}];
assert.equal(host.updateAccessibility(semanticSnapshot), 1);
assert.deepEqual(host.accessibilitySnapshot, semanticSnapshot);
// The presenter must reuse a wrapper while its bytes are live and replace it
// after a raster move or memory growth. The browser suite covers real Canvas.
globalThis.ImageData = class {
  constructor(data, width, height) { Object.assign(this, {data, width, height}); }
};
const images = [];
const present = new MoxiRasterPresenter({putImageData: image => images.push(image)});
const memory = new WebAssembly.Memory({initial: 1});
const bytes = offset => new Uint8ClampedArray(memory.buffer, offset, 4);
present.present(bytes(0), 1, 1);
present.present(bytes(0), 1, 1);
assert.equal(images[0], images[1]);
present.present(bytes(4), 1, 1);
assert.notEqual(images[1], images[2]);
memory.grow(1);
present.present(bytes(4), 1, 1);
assert.notEqual(images[2], images[3]);
assert.equal(images[3].data.buffer, memory.buffer);
delete globalThis.ImageData;

// An input burst needs one frame. A job can request its next slice inside
// the callback, then leave the host completely idle after its final slice.
const pending = new Map();
let sequence = 0;
globalThis.requestAnimationFrame = fn => { pending.set(++sequence, fn); return sequence; };
globalThis.cancelAnimationFrame = id => pending.delete(id);
let slices = 0;
const demand = new MoxiWebHost(new FakeSurface(), {
  frame() { if (++slices === 1) demand.requestFrame(); },
}, {continuousFrames: false});
function tick() {
  const [[id, callback]] = pending;
  pending.delete(id);
  callback();
}
demand.start();
demand.requestFrame();
assert.equal(pending.size, 1);
tick();
tick();
assert.equal(slices, 2);
assert.equal(pending.size, 0);
demand.requestFrame();
demand.stop();
assert.equal(pending.size, 0);
delete globalThis.requestAnimationFrame;
delete globalThis.cancelAnimationFrame;

// Use a page-count adapter so hosts without native memory64 can run this
// test too. Real WebAssembly growth detaches the previous buffer.
const pageSize = 65536;
function createHeap(initial, maximum, limit = maximum) {
  const memory = new WebAssembly.Memory({initial, maximum});
  const grows = [];
  const adapter = {
    get buffer() { return memory.buffer; },
    grow(pages) {
      assert.equal(typeof pages, "bigint");
      grows.push(Number(pages));
      return BigInt(memory.grow(Number(pages)));
    },
  };
  const heap = createMemory64Allocator({memory: () => adapter, heapLimit: limit * pageSize});
  heap.initialize(initial * pageSize);
  return {heap, grows};
}

{
  // 16 KiB tiles should not cause a full heap copy every four tiles.
  const {heap, grows} = createHeap(64, 160);
  const pointers = [];
  for (let i = 0; i < 256; ++i) {
    const ptr = heap.alloc(16, pageSize / 4);
    heap.range(ptr, 1)[0] = i;
    pointers.push(ptr);
  }
  assert.ok(grows.length <= 16);
  assert.equal(heap.stats().liveBytes, 64 * pageSize);
  assert.ok(heap.stats().memoryBytes <= 136 * pageSize);
  for (const [i, ptr] of pointers.entries()) {
    assert.equal(heap.range(ptr, 1)[0], i);
    heap.free(ptr);
  }
  assert.equal(heap.stats().heapTop, 64 * pageSize);
  assert.equal(heap.stats().liveBytes, 0);
  assert.equal(heap.stats().heapHighWater, 128 * pageSize);
}
{
  // A module maximum below the host budget can still fit the exact request.
  const {heap, grows} = createHeap(64, 65, 80);
  const first = heap.alloc(8, 1);
  assert.deepEqual(grows, [4, 1]);
  const before = heap.stats();
  assert.throws(() => heap.alloc(16, pageSize), RangeError);
  assert.deepEqual(heap.stats(), before);
  assert.equal(heap.alloc(1, 15), first + 1n);
  assert.equal(heap.stats().heapTop, 64 * pageSize + 16);
}
{
  const {heap, grows} = createHeap(64, 80, 66);
  heap.alloc(8, 2 * pageSize - 1);
  assert.deepEqual(grows, [2]);
  assert.throws(() => heap.alloc(8, 1), /capacity exceeded/);
  assert.equal(heap.stats().memoryBytes, 66 * pageSize);
}
{
  const {heap, grows} = createHeap(64, 128);
  heap.alloc(8, 12 * pageSize);
  assert.deepEqual(grows, [12]);
}
console.log("Moxi Web host test passed");
