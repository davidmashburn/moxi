const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const control = process.argv[2] === '--control';
const source = path.resolve(process.argv[3] || __dirname);
const tick = () => new Promise(resolve => setImmediate(resolve));
const expected = [
  ['Clutch released', 12, 12], ['Anchored', 12, 12], ['Engaged', 18, 15.75],
  ['Engaged', 24, 18.25], ['Confidence hold', 24, 18.25],
  ['Confidence hold', 24, 18.25], ['Anchored', 24, 18.25],
  ['Engaged', 21.6, 15.09], ['Clutch released', 21.6, 15.09],
  ['Anchored', 21.6, 15.09], ['Engaged', 26.4, 15.97]
];
function node() {
  return {disabled: false, textContent: '', value: '', dataset: {}, innerHTML: '',
    setAttribute(name, value) { this[name] = value; },
    focus() {}, contains() { return false; }};
}
function harness() {
  const nodes = new Map();
  const listeners = new Map();
  const get = id => {
    if (!nodes.has(id)) {
      const element = node();
      let disabled = false;
      Object.defineProperty(element, 'disabled', {
        get: () => disabled,
        set(value) {
          disabled = !!value;
          if (disabled && document.activeElement === element)
            document.activeElement = document.body; // browser blur on native disable
        }
      });
      element.focus = () => {
        if (disabled || document.activeElement === element) return;
        document.activeElement = element;
        for (const handler of listeners.get('focusin') || []) handler({target: element});
      };
      nodes.set(id, element);
    }
    return nodes.get(id);
  };
  const panels = [];
  get('brush').content = {firstElementChild: {cloneNode() {
    const children = new Map();
    const panel = {querySelector(key) {
      if (!children.has(key)) children.set(key, node());
      return children.get(key);
    }};
    panels.push(panel);
    return panel;
  }}};
  get('brushes').appendChild = () => {};
  const ids = ['next', 'hold', 'reset', 'save', 'reopen', 'apply', 'revert',
    'relaxed', 'curled', 'spread', 'spreadCurled', 'response'];
  const controls = ids.map(get);
  const calls = [];
  let nowMs = 0;
  const document = {getElementById: get, querySelectorAll: () => controls,
    addEventListener(type, handler) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(handler);
    }, body: get('body'), activeElement: get('body')};
  const storage = new Map();
  const context = vm.createContext({document, AbortSignal, console,
    localStorage: {
      getItem: key => storage.has(key) ? storage.get(key) : null,
      setItem: (key, value) => storage.set(key, String(value))
    },
    fetch(_url, options) {
      const call = {widths: JSON.parse(options.body).widths, startedAtMs: nowMs};
      calls.push(call);
      return new Promise((resolve, reject) => {
        call.resolve = () => resolve({ok: true, json: async () => ({
          renderer: 'synthetic delayed transport', binary_sha256: 'mock',
          svgs: call.widths.map(width => '<svg stroke-width="' + width + '"></svg>')})});
        call.reject = () => reject(new Error('synthetic renderer failure'));
      });
    }});
  vm.runInContext(fs.readFileSync(path.join(source, 'model.js'), 'utf8'), context);
  vm.runInContext(fs.readFileSync(path.join(source, 'replay.js'), 'utf8'), context);
  const run = text => vm.runInContext(text, context);
  const read = expression => JSON.parse(run('JSON.stringify(' + expression + ')'));
  const key = (value, extra = {}) => {
    const event = {key: value, preventDefault() {}, ...extra};
    for (const handler of listeners.get('keydown') || []) handler(event);
    const target = document.activeElement;
    if (value === 'Enter' && !target.disabled && target.onclick) target.onclick();
  };
  return {calls, get, panels, run, read, key, focused: () => document.activeElement, at: time => { nowMs = time; },
    next: () => run('void operate(Operation.NEXT)'),
    state: () => read('({frame: instrument.frame, widths: instrument.controllers.map(b=>b.width), states: instrument.controllers.map(b=>b.state)})')};
}
function checkState(h, index) {
  const state = h.state();
  assert.equal(state.frame, index);
  assert.deepEqual(state.states, [expected[index][0], expected[index][0]]);
  state.widths.forEach((width, i) => assert.ok(Math.abs(width - expected[index][i + 1]) < 1e-9));
}
async function finish(h, call, fail = false) {
  assert.ok(call);
  if (fail) call.reject(); else call.resolve();
  await tick();
}
async function start() {
  const h = harness();
  await tick();
  await finish(h, h.calls[0]);
  checkState(h, 0);
  h.get('next').focus();
  return h;
}
async function sequential() {
  const h = await start();
  for (let i = 1; i < expected.length; i++) {
    h.next();
    await tick();
    await finish(h, h.calls.at(-1));
    checkState(h, i);
  }
  return h.calls.length;
}
async function burst() {
  const h = await start();
  for (let i = 1; i < expected.length; i++) {
    h.at(i * 40);
    h.next();
    await tick();
    if (!control) {
      checkState(h, i);
      assert.equal(h.get("next").disabled, i === 10);
      const slots = h.read('({active: !!renders.active, pending: !!renders.pending})');
      assert.ok(Number(slots.active) + Number(slots.pending) <= 2);
    }
  }
  assert.equal(h.calls.length, 2); // initial + first busy render
  const before = h.panels.map(p => p.querySelector('.scene').innerHTML);
  h.at(600);
  await finish(h, h.calls[1]);
  if (control) {
    assert.equal(h.state().frame, 1);
    assert.deepEqual(h.state().widths, [12, 12]);
    return {accepted: 1, lost: 9, terminal: h.state().widths, renders: h.calls.length};
  }
  assert.deepEqual(h.panels.map(p => p.querySelector('.scene').innerHTML), before);
  assert.equal(h.calls.length, 3); // just the latest pending snapshot
  assert.equal(h.calls[2].startedAtMs, 600);
  assert.deepEqual(h.calls[1].widths, [12, 12]); // old snapshot remained stable
  h.calls[2].widths.forEach((v, i) => assert.ok(Math.abs(v - expected[10][i + 1]) < 1e-9));
  h.at(900);
  await finish(h, h.calls[2]);
  checkState(h, 10);
  assert.deepEqual(h.panels.map(p => p.querySelector('output').textContent), ['26.40 px', '15.97 px']);
  assert.equal(h.get('status').textContent, 'Sample 11 / 11 · Engaged');
  assert.equal(h.get('status').dataset.timestampMs, 400);
  assert.equal(h.focused(), h.get('hold'));
  return {accepted: 10, lost: 0, terminal: h.state().widths, renders: h.calls.length};
}
async function schedules() {
  let completed = 0;
  for (let seed = 1; seed <= 40; seed++) {
    const h = await start();
    let cursor = 1, random = seed;
    for (let i = 1; i < expected.length; i++) {
      h.next();
      await tick();
      checkState(h, i);
      random = (Math.imul(random, 1664525) + 1013904223) >>> 0;
      if (random / 2 ** 32 < 0.4 && cursor < h.calls.length) {
        await finish(h, h.calls[cursor++]);
      }
    }
    while (cursor < h.calls.length) await finish(h, h.calls[cursor++]);
    checkState(h, 10);
    assert.deepEqual(h.panels.map(p => p.querySelector('output').textContent), ['26.40 px', '15.97 px']);
    assert.equal(h.read('renders.active'), null);
    assert.equal(h.read('renders.pending'), null);
    completed++;
  }
  return completed;
}
async function resetAndFailure() {
  const h = await start();
  h.next();
  await tick();
  h.run('void operate(Operation.RESET)');
  h.next();
  h.run('void operate(Operation.RESET)');
  await finish(h, h.calls[1], true); // stale failure, repeated timestamp after restart
  assert.equal(h.get('notice').textContent, '');
  assert.equal(h.calls.length, 3);
  await finish(h, h.calls[2]);
  checkState(h, 0);
  h.next();
  await tick();
  const before = h.panels.map(p => p.querySelector('.scene').innerHTML);
  await finish(h, h.calls[3], true);
  checkState(h, 0); // failed current render restores the last published instrument
  assert.deepEqual(h.panels.map(p => p.querySelector('.scene').innerHTML), before);
  assert.match(h.get('notice').textContent, /Retry the operation/);
  h.next();
  await tick();
  await finish(h, h.calls[4]);
  checkState(h, 1); // retry must not consume sample three
  h.get('reset').focus();
  h.run('void operate(Operation.RESET)');
  await tick();
  await finish(h, h.calls[5]);
  checkState(h, 0);
  assert.equal(h.focused(), h.get('reset'));
}
async function operationParity() {
  const sequential = await start(), delayed = await start();
  const operations = [
    'void operate(Operation.NEXT)', 'void operate(Operation.NEXT)',
    'void operate(Operation.HOLD)', 'void operate(Operation.NEXT)',
    'void operate(Operation.HOLD)', 'void operate(Operation.NEXT)',
    'void operate(Operation.CALIBRATE, {...defaultCalibration, response: 2})',
    'void operate(Operation.NEXT)', 'void operate(Operation.NEXT)',
    'void operate(Operation.NEXT)', 'void operate(Operation.NEXT)',
    'void operate(Operation.HOLD)', 'void operate(Operation.NEXT)',
    'void operate(Operation.HOLD)', 'void operate(Operation.NEXT)'
  ];
  for (const operation of operations) {
    sequential.run(operation);
    await tick();
    await finish(sequential, sequential.calls.at(-1));
    delayed.run(operation);
    await tick();
    assert.deepEqual(delayed.state(), sequential.state());
  }
  let cursor = 1;
  while (cursor < delayed.calls.length) await finish(delayed, delayed.calls[cursor++]);
  assert.deepEqual(delayed.panels.map(p => p.querySelector('output').textContent),
    sequential.panels.map(p => p.querySelector('output').textContent));
  return operations.length;
}

async function retryOperations() {
  for (const operation of ['void operate(Operation.HOLD)',
      'void operate(Operation.CALIBRATE, {...defaultCalibration, response: 2})']) {
    const h = await start();
    h.run(operation);
    await tick();
    const accepted = h.read('({held: instrument.heldOpen, mapping: instrument.mapping, state: instrument.controllers.map(b=>[b.state,b.width,b.previous])})');
    await finish(h, h.calls[1], true);
    assert.equal(h.read('instrument.mapping.response'), 1);
    assert.equal(h.read('instrument.heldOpen'), false);
    assert.equal(h.get('save').disabled, true);
    assert.equal(h.get('status').textContent, 'Sample 1 / 11 · Clutch released');
    h.run(operation);
    await tick();
    await finish(h, h.calls[2]);
    assert.deepEqual(h.read('({held: instrument.heldOpen, mapping: instrument.mapping, state: instrument.controllers.map(b=>[b.state,b.width,b.previous])})'), accepted);
    assert.equal(h.get('save').disabled, false);
  }
}

async function chosenFocus() {
  for (const fail of [false, true]) {
    const h = await start();
    h.get('next').focus();
    h.next();
    await tick();
    h.get('relaxed').focus();
    await finish(h, h.calls[1], fail);
    assert.equal(h.focused(), h.get('relaxed'));
    checkState(h, fail ? 0 : 1);
  }
  for (const fail of [false, true]) {
    const h = await start();
    for (let i = 1; i <= 10; i++) h.next();
    assert.equal(h.focused(), h.get('hold')); // immediate terminal fallback
    await tick();
    h.get('relaxed').focus();
    await finish(h, h.calls[1]); // stale first input
    await finish(h, h.calls[2], fail);
    assert.equal(h.focused(), h.get('relaxed'));
    checkState(h, fail ? 0 : 10);
  }
  // Even moving away and returning to Hold is a fresh user focus choice.
  const h = await start();
  for (let i = 1; i <= 10; i++) h.next();
  await tick();
  h.get('relaxed').focus();
  h.get('hold').focus();
  await finish(h, h.calls[1]);
  await finish(h, h.calls[2], true);
  assert.equal(h.focused(), h.get('hold'));
}
async function terminalRecovery() {
  // A failed Restart burst restores sample eleven. Next can only retry a
  // failed Next, even if an earlier input in that burst was a Restart.
  for (const action of ['hold', 'reset', 'calibrate', 'reset-next', 'reset-hold', 'reset-away']) {
    const h = await start();
    const next = h.get('next'), hold = h.get('hold');
    for (let i = 1; i < expected.length; i++) {
      h.next();
      await tick();
      await finish(h, h.calls.at(-1));
    }
    assert.ok(next.disabled);
    if (action === 'calibrate') {
      h.run('void operate(Operation.CALIBRATE, {...defaultCalibration, curled: 20})');
    } else if (action === 'hold') {
      hold.onclick();
    } else {
      h.get('reset').onclick();
    }
    await tick();
    if (action.startsWith('reset-')) {
      next.focus();
      if (action === 'reset-next') h.key('Enter');
      else hold.onclick();
      if (action === 'reset-away') h.get('relaxed').focus();
      await finish(h, h.calls.at(-1));
    }
    await finish(h, h.calls.at(-1), true);
    checkState(h, expected.length - 1);
    if (action === 'reset-next') {
      assert.equal(next.disabled, false);
      assert.equal(h.focused(), next);
      h.key('Enter');
      await tick();
      await finish(h, h.calls.at(-1));
      checkState(h, 1);
    } else {
      assert.ok(next.disabled, action);
      assert.equal(h.focused(), action === 'reset-away' ? h.get('relaxed') : hold);
      h.get('reset').onclick();
      await tick();
      await finish(h, h.calls.at(-1));
      checkState(h, 0);
      assert.equal(next.disabled, false);
    }
  }
}
async function failedChanges() {
  for (const action of ['reset', 'revert', 'next']) {
    const h = await start();
    h.run('void operate(Operation.CALIBRATE, {...defaultCalibration, curled: 20})');
    await tick();
    await finish(h, h.calls[1], true);
    assert.equal(h.read('instrument.mapping.curled'), 28);
    if (action === 'revert') h.get('revert').onclick();
    else h.run(action === 'reset' ? 'void operate(Operation.RESET)' : 'void operate(Operation.NEXT)');
    if (action !== 'revert') {
      await tick();
      await finish(h, h.calls[2]);
    }
    assert.equal(h.read('instrument.mapping.curled'), 28);
    if (action === 'reset') h.get('revert').onclick();
    if (action !== 'next') assert.equal(h.get('curled').value, 28);
  }
  const h = await start();
  h.next(); await tick(); await finish(h, h.calls[1]);
  h.run('void operate(Operation.HOLD)');
  await tick(); await finish(h, h.calls[2], true);
  assert.equal(h.read('instrument.heldOpen'), false);
  h.next(); await tick(); await finish(h, h.calls[3]);
  checkState(h, 2); // failed Hold cannot suppress the next movement
}
async function burstRetry() {
  const h = await start();
  for (let i = 1; i <= 7; i++) h.next();
  await tick();
  await finish(h, h.calls[1]);
  await finish(h, h.calls[2], true);
  checkState(h, 0);
  assert.equal(h.read('failedSnapshot.instrument.frame'), 7);
  h.next(); // retries all accepted input through frame 7
  checkState(h, 7);
  await tick();
  h.next(); // new input during retry builds on frame 7, not frame 0
  checkState(h, 8);
  await finish(h, h.calls[3]);
  assert.equal(h.get('status').textContent, 'Sample 1 / 11 · Clutch released');
  await finish(h, h.calls[4]);
  checkState(h, 8);
  assert.equal(h.get('status').textContent, 'Sample 9 / 11 · Clutch released');
  assert.equal(h.read('renders.active'), null);
  assert.equal(h.read('renders.pending'), null);
}
async function startupRetry() {
  const h = harness();
  await tick();
  await finish(h, h.calls[0], true);
  assert.equal(h.get('next').disabled, true);
  assert.equal(h.get('reset').disabled, false);
  h.get('reset').focus();
  h.run('void operate(Operation.RESET)');
  await tick();
  await finish(h, h.calls[1]);
  checkState(h, 0);
  assert.equal(h.focused(), h.get('reset'));
  assert.equal(h.get('next').disabled, false);
}

async function storageFocus() {
  let cases = 0;
  for (const [button, key, extra] of [
      ['reopen', 'Enter', {}], ['save', 'o', {ctrlKey: true}],
      ['reopen', 'o', {metaKey: true}]]) {
    for (const fail of [false, true]) {
      for (const supersede of [false, true]) {
        const h = await start();
        h.run('localStorage.setItem(SAVED_MAPPING_KEY, savedMapping({...defaultCalibration, curled: 20}))');
        h.get(button).focus();
        h.key(key, extra);
        await tick();
        assert.equal(h.calls.length, 2);
        assert.equal(h.focused(), h.get(button));
        assert.equal(h.get(button).disabled, false);
        assert.equal(h.get(button)['aria-disabled'], true);
        const revision = h.read('renders.revision');
        h.key(key, extra); // aria-disabled still uses the existing busy guard
        assert.equal(h.read('renders.revision'), revision);
        if (supersede) h.next();
        await finish(h, h.calls[1], fail);
        if (supersede) {
          assert.equal(h.calls.length, 3);
          assert.equal(h.focused(), h.get(button));
          await finish(h, h.calls[2], fail);
        }
        assert.equal(h.focused(), h.get(button));
        assert.equal(h.get(button)['aria-disabled'], fail);
        cases++;
      }
    }
  }
  for (const fail of [false, true]) {
    const h = await start();
    h.run('localStorage.setItem(SAVED_MAPPING_KEY, savedMapping({...defaultCalibration, curled: 20}))');
    h.get('reopen').focus();
    h.key('Enter');
    await tick();
    h.get('relaxed').focus();
    h.next();
    await finish(h, h.calls[1], fail);
    await finish(h, h.calls[2], fail);
    assert.equal(h.focused(), h.get('relaxed'));
    cases++;
  }
  return cases;
}

(async () => {
  const sequentialRenders = await sequential();
  const delayed = await burst();
  if (!control) {
    assert.equal(await schedules(), 40);
    await resetAndFailure();
    await retryOperations();
    await chosenFocus();
    await terminalRecovery();
    await failedChanges();
    await burstRetry();
    await startupRetry();
    assert.equal(await storageFocus(), 14);
    assert.equal(await operationParity(), 15);
  }
  console.log(JSON.stringify({variant: control ? 'control' : 'candidate',
    sequentialRenders, delayed, seededSchedules: control ? 0 : 40,
    overrideRemapTransitions: control ? 0 : 15,
    storageFocusCases: control ? 0 : 14,
    limits: 'headless fake DOM/transport; no native SVG or visible browser verification'}));
})().catch(error => { console.error(error); process.exitCode = 1; });
