// Browser pointer streams to moxi_ink_input.h and moxi_host.h.
function connectInput(canvas, api, heap, invalidate) {
  const BEGIN = 1, MOVE = 2, END = 3, CANCEL = 4;
  const STYLUS = 1, PRESSURE = 2, TILT = 4, INVERTED = 32;
  const touch = [0, 16, 17, 18, 19], mouse = [0, 1, 6, 5, 19];
  const active = new Map(), bindings = new Map();
  const ptr = heap.alloc(8, 48);
  let sequence = 0n, enabled = false, mask = 0;

  function sample(e, phase, contact) {
    contact.last = e;
    if (!contact.ink) {
      const codes = e.pointerType === 'touch' ? touch : mouse;
      api.moxi_app_input(codes[phase], e.pointerId, e.clientX, e.clientY+scrollY);
      return;
    }
    const dv = new DataView(api.memory.buffer, Number(ptr), 48);
    const radians = Math.PI / 180;
    const tx = Math.tan(e.tiltX * radians), ty = Math.tan(e.tiltY * radians);
    const altitude = e.altitudeAngle ?? Math.atan2(1, Math.hypot(tx, ty));
    const azimuth = e.azimuthAngle ?? ((Math.atan2(ty, tx) + 2*Math.PI) % (2*Math.PI));
    if (e.pressure > 0) contact.pressure = e.pressure;
    // A lift at the last coordinate closes the sample already delivered.
    // Reusing its ID avoids an extra knot or a spurious pressure transition.
    const same = phase === END && contact.x === e.clientX && contact.y === e.clientY;
    if (!same) contact.id = ++sequence;
    contact.x = e.clientX; contact.y = e.clientY;
    dv.setBigUint64(0, contact.id, true);
    dv.setFloat64(8, e.timeStamp / 1000, true);
    dv.setUint32(16, e.pointerId, true);
    dv.setUint32(20, phase, true);
    dv.setFloat32(24, e.clientX, true);
    dv.setFloat32(28, e.clientY, true);
    dv.setFloat32(32, contact.pressure ?? 1, true);
    dv.setFloat32(36, altitude, true);
    dv.setFloat32(40, azimuth, true);
    dv.setUint32(44, STYLUS | (contact.pressure ? PRESSURE : 0) |
      (Number.isFinite(altitude) ? TILT : 0) | (contact.inverted ? INVERTED : 0), true);
    api.moxi_app_ink_input(ptr);
  }
  function send(e, phase) {
    if (phase === BEGIN) {
      if (e.pointerType === 'mouse' && e.button !== 0) return;
      if (e.isTrusted) canvas.setPointerCapture(e.pointerId);
      active.set(e.pointerId, {ink: enabled && e.pointerType === 'pen',
        inverted: e.button === 5 || !!(e.buttons & 32)});
    }
    const contact = active.get(e.pointerId);
    if (!contact) return;
    const batch = phase === MOVE && contact.ink && e.getCoalescedEvents?.();
    if (batch?.length) {
      for (const point of batch) sample(point, phase, contact);
    } else sample(e, phase, contact);
    if (phase === END || phase === CANCEL) active.delete(e.pointerId);
    invalidate();
  }
  for (const [event, phase] of Object.entries({pointerdown: BEGIN, pointermove: MOVE,
    pointerup: END, pointercancel: CANCEL, lostpointercapture: CANCEL}))
    canvas.addEventListener(event, e => send(e, phase));
  function cancelAll() {
    for (const contact of active.values()) send(contact.last, CANCEL);
  }
  window.addEventListener('blur', cancelAll);
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      cancelAll();
      api.moxi_app_input(24, 0, 0, 0);
      invalidate();
    }
  });
  canvas.oncontextmenu = e => e.preventDefault();
  window.addEventListener('keydown', e => {
    // An app can explicitly enable Escape to abandon a captured drag.
    if (e.isComposing || e.altKey || (active.size && e.key !== 'Escape') || document.querySelector('dialog[open]') ||
        e.target instanceof HTMLTextAreaElement ||
        (e.target instanceof HTMLInputElement && !(e.target.type === 'range' && e.key === 'Escape'))) return;
    const key = e.key.length === 1 ? e.key.toLowerCase().charCodeAt(0) :
      ({Escape: 27, Delete: 127, Backspace: 127, Tab: 9})[e.key];
    const mods = (e.shiftKey ? 1 : 0) | (e.metaKey || e.ctrlKey ? 2 : 0);
    const slot = bindings.get(key * 16 + mods);
    if (!slot || !(mask & (1 << (slot - 1)))) return;
    e.preventDefault();
    if (!e.repeat) api.moxi_app_input(23, slot, 0, 0);
    invalidate();
  });
  return {
    enable_ink: v => { enabled = !!v; },
    set_canvas_captures_pan: v => { canvas.dataset.capture = v ? '1' : ''; canvas.style.touchAction = v ? 'none' : 'pan-y'; },
    set_ink_high_frame_rate() {}, // requestAnimationFrame follows the display.
    needs_shortcuts: () => Number(!bindings.size),
    shortcut: (slot, key, mods) => bindings.set(key * 16 + mods, slot),
    enable_shortcuts: bits => { mask = bits; },
  };
}
