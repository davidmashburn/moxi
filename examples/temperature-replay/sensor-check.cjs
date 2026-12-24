const assert = require('node:assert/strict');
const temperature = require('./model.js');
const model = require('./sensor.js');
const {training, calibration, heldOut, evaluation, coefficient} = model;
const sessions = [...training, ...calibration, ...heldOut];
assert.equal(new Set(sessions.map(s => s.id)).size, 8);
assert.throws(() => model.fit(heldOut), /training sessions only/);
assert.throws(() => model.fit([...training, ...calibration]), /training sessions only/);
assert.equal(coefficient, model.fit(training));
assert.ok(Number.isFinite(coefficient));
assert.ok(coefficient > 0);
// Independent fixture oracle. Walk the elapsed-time grid, find exact samples
// by linear search, and calculate predictions before looking up the outcome.
function checkAlignment(samples) {
  const rows = model.align(samples, coefficient);
  let index = 0;
  for (let time = 10; time <= 210; time += 10) {
    const previous = samples.find(p => p.time === time - 10);
    const origin = samples.find(p => p.time === time);
    if (!previous || !origin) continue;
    const trend = origin.temperature + 3 * (origin.temperature - previous.temperature);
    const corrected = Number.isFinite(origin.proxy) ? trend + coefficient * (origin.proxy - 650) / 180 : null;
    const target = samples.find(p => p.time === time + 30);
    if (!target) continue;
    const row = rows[index++];
    assert.equal(row.previous, previous);
    assert.equal(row.origin, origin);
    assert.equal(row.target, target);
    assert.equal(row.baseline, origin.temperature);
    assert.ok(Math.abs(row.without - trend) < 1e-12);
    if (corrected === null) assert.equal(row.withProxy, null);
    else assert.ok(Math.abs(row.withProxy - corrected) < 1e-12);
  }
  assert.equal(rows.length, index);
  return rows;
}

for (const s of sessions) {
  checkAlignment(s.samples);
  assert.equal(s.samples.length, 25);
  assert.ok(s.samples.every(p => Number.isFinite(p.proxy) && p.proxy > 300 && p.proxy < 1000));
}
for (const s of evaluation) {
  assert.equal(s.rows.length, 21);
  for (const row of s.rows) {
    assert.equal(row.without, temperature.forecast(row.previous, row.origin).prediction);
    assert.equal(row.withProxy, row.without + coefficient * model.feature(row.origin));
    assert.equal(row.target.time - row.origin.time, 30);
    // Destroy all future samples: predictions at this origin stay identical.
    const poisoned = s.samples.map(p => p.time > row.origin.time ? {...p, temperature: -999, proxy: 99999} : p);
    const other = model.align(poisoned, coefficient).find(r => r.origin.time === row.origin.time);
    assert.equal(other.target.temperature, -999);
    assert.equal(other.withProxy, row.withProxy);
    assert.equal(other.without, row.without);
  }
  // Missing 50 s removes a target, an origin and a previous observation.
  assert.equal(checkAlignment(s.samples.filter(p => p.time !== 50)).length, 18);
  const burst = s.samples.map(p => p.time >= 60 && p.time <= 100 ? {...p, proxy: null} : p);
  const paired = s.rows.filter(r => r.origin.time < 60 || r.origin.time > 100);
  assert.deepEqual(model.summarize(checkAlignment(burst)), {...model.summarize(paired), unavailable: 5});
}
const calibrationRows = calibration.flatMap(s => model.align(s.samples, coefficient));
for (const key of ['without', 'withProxy']) {
  const errors = calibrationRows.map(r => Math.abs(r.target.temperature - r[key])).sort((a, b) => a - b);
  assert.equal(model.radii[key], errors[37]);
}
const samples = heldOut[0].samples;
const single = samples.map(p => p.time === 20 ? {...p, proxy: null} : p);
assert.equal(model.summarize(checkAlignment(single)).count, 20);
const noProxy = samples.map(({proxy, ...sample}) => sample);
assert.deepEqual(model.summarize(checkAlignment(noProxy)), {count: 0, unavailable: 21});
const missingTraining = training[0].samples.map(p => p.time === 70 ? {...p, proxy: null} : p);
assert.throws(() => model.fit([{...training[0], samples: missingTraining}]), /Missing training proxy/);

const duplicate = samples[7];
for (const extra of [duplicate, {...duplicate, temperature: duplicate.temperature + 5}]) {
  const repeated = [...samples.slice(0, 8), extra, ...samples.slice(8)];
  assert.throws(() => model.align(repeated, coefficient), /strictly increasing/);
}
const swapped = [...samples];
[swapped[7], swapped[8]] = [swapped[8], swapped[7]];
assert.throws(() => model.align(swapped, coefficient), /strictly increasing/);
for (const time of [NaN, 70.000001]) {
  assert.throws(() => model.align(samples.map(p => p === duplicate ? {...p, time} : p), coefficient), /cadence/);
}
const scores = evaluation.map(s => ({id: s.id, ...model.summarize(s.rows)}));
assert.ok(scores[0].delta < 0 && scores[1].delta < 0, 'coupled synthetic sessions benefit');
assert.ok(scores[2].delta > 0, 'reversed coupling must expose harm');
console.log(JSON.stringify({coefficient, radii: model.radii, scores,
  checks: '8 disjoint sessions; 63 held-out origins; paired ablation; future poisoning; missing inputs; calibration-only bands; shifted failure'}, null, 2));

// Session interchange pins identities, units and assignments before fitting.
const roundTrip = model.readSessions(model.serialize());
assert.equal(roundTrip.serialize(), model.serialize());
assert.deepEqual(roundTrip.training, training);
assert.deepEqual(roundTrip.calibration, calibration);
assert.deepEqual(roundTrip.heldOut, heldOut);
assert.equal(roundTrip.coefficient, coefficient);
assert.deepEqual(roundTrip.radii, model.radii);
assert.deepEqual(roundTrip.evaluation.map(s => roundTrip.summarize(s.rows)), scores.map(({id, ...score}) => score));
assert.deepEqual(roundTrip.summarize(roundTrip.evaluation.flatMap(s => s.rows)),
  model.summarize(evaluation.flatMap(s => s.rows)));

// Exact native frame request arguments, including complete observed traces,
// domains, predictions and both bands. This mirrors the build's wire contract.
function framePayloads(sensor) {
  const scenarios = [{id: 'temperature', mode: 0, samples: temperature.heldOut,
    rows: temperature.rows.map(r => ({...r, without: r.prediction, withProxy: r.prediction})),
    radii: {without: temperature.radius, withProxy: temperature.radius}},
    ...sensor.evaluation.map(s => ({...s, mode: 1, radii: sensor.radii}))];
  return scenarios.flatMap(s => {
    const values = [...s.samples.map(p => p.temperature), ...s.rows.flatMap(r =>
      [r.without - s.radii.without, r.without + s.radii.without,
        r.withProxy - s.radii.withProxy, r.withProxy + s.radii.withProxy])];
    const min = Math.floor((Math.min(...values) - .15) * 2) / 2;
    const max = Math.ceil((Math.max(...values) + .15) * 2) / 2;
    return s.rows.map(row => ({id: s.id, args: [s.mode, row.origin.time, row.without, row.withProxy,
      s.radii.without, s.radii.withProxy, min, max,
      ...s.samples.flatMap(p => [p.time, p.temperature, s.mode ? p.proxy : sensor.proxyCenter])].map(String)}));
  });
}
assert.equal(framePayloads(model).length, 84);
assert.deepEqual(framePayloads(roundTrip), framePayloads(model));

const packet = () => JSON.parse(model.serialize());
for (const change of [p => {delete p.units;}, p => {p.units.temperature = 'F';},
    p => {p.sessions[0].split = 'train,test';}, p => {delete p.sessions[0].split;},
    p => {p.sessions.at(-1).id = p.sessions[0].id;},
    p => {p.sessions[0].id = ' T1';}, p => {p.sessions[0].splits = ['train', 'test'];},
    p => {p.sessions = p.sessions.filter(s => s.split !== 'calibration');},
    p => {p.sessions[0].samples[2].temperature = null;},
    p => {p.sessions[0].samples[2].proxy = 1e308;},
    p => {p.sessions[3].samples[2].temperature = 1e308;},
    p => {p.sessions[0].samples[2].time = 10;},
    p => {p.sessions[0].samples[2].time = 20.000001;},
    p => {p.sessions[0].samples[2].proxy = null;},
    p => {p.sessions[3].samples[2].proxy = null;}]) {
  const invalid = packet(); change(invalid);
  assert.throws(() => model.readSessions(JSON.stringify(invalid)));
}
const encoded = model.serialize();
assert.throws(() => model.readSessions(encoded.replace('"split":"test"', '"split":"test","split":"train"')), /duplicate/);
assert.throws(() => model.readSessions(encoded.replace('"split":"test"', '"split":"test","s\\u0070lit":"train"')), /duplicate/);
const quotedRegime = packet(); quotedRegime.sessions[0].regime = 'literal "split": "train"';
assert.equal(model.readSessions(JSON.stringify(quotedRegime)).training[0].regime, quotedRegime.sessions[0].regime);
assert.throws(() => model.readSessions('{'));
assert.throws(() => model.readSessions(' '.repeat(1024 * 1024 + 1)), /bounded/);
const gapped = packet();
for (const s of gapped.sessions) s.samples = s.samples.filter(p => [0, 10, 40].includes(p.time));
assert.ok(model.readSessions(JSON.stringify(gapped)).evaluation.every(s => s.rows.length === 1));
const immutable = model.readSessions(model.serialize());
assert.ok(Object.isFrozen(immutable) && Object.isFrozen(immutable.training) &&
  Object.isFrozen(immutable.training[0]) && Object.isFrozen(immutable.training[0].samples[0]));
const poisonedTests = packet();
for (const s of poisonedTests.sessions.filter(s => s.split === 'test')) {
  for (const [i, sample] of s.samples.entries()) sample.temperature += i * i * 11;
}
const poisonedFit = model.readSessions(JSON.stringify(poisonedTests));
assert.equal(poisonedFit.coefficient, model.coefficient);
assert.deepEqual(poisonedFit.radii, model.radii);
assert.notDeepEqual(poisonedFit.summarize(poisonedFit.evaluation.flatMap(s => s.rows)),
  model.summarize(evaluation.flatMap(s => s.rows)));
const changedCalibration = packet();
changedCalibration.sessions.find(s => s.split === 'calibration').samples[7].temperature += 500;
const recalibrated = model.readSessions(JSON.stringify(changedCalibration));
assert.equal(recalibrated.coefficient, model.coefficient);
assert.notDeepEqual(recalibrated.radii, model.radii);

// Run the presentation consumer against a minimal headless DOM.
// No native geometry is fabricated or validated here: frame slots are absent.
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
function consume(sensor) {
  const elements = new Map();
  const get = id => {
    if (!elements.has(id)) elements.set(id, {value: '10', min: '10', max: '210', dataset: {}, children: [],
      setAttribute() {}, append(child) {this.children.push(child);}});
    if (id === 'scenario' && elements.get(id).value === '10') elements.get(id).value = 'temperature';
    return elements.get(id);
  };
  const events = new EventTarget();
  const context = vm.createContext({TemperatureReplay: temperature, SensorForecast: sensor,
    addEventListener: events.addEventListener.bind(events),
    document: {getElementById: get, createElement: () => ({children: [], append(c) {this.children.push(c);}})},
    setInterval() {throw new Error('Unexpected wall clock playback');}, clearInterval() {}});
  vm.runInContext(fs.readFileSync(path.join(__dirname, 'consumer.js'), 'utf8'), context);
  // History traversal can restore form values without input or change events.
  get('scenario').value = 'D';
  get('cursor').value = '130';
  events.dispatchEvent(new Event('pageshow'));
  assert.equal(get('plot').dataset.frame, 'D:130');
  assert.match(get('scenario-title').textContent, /session D/);
  assert.match(get('route').textContent, /130–160 s/);
  assert.match(get('details').textContent, /845\.82 arbitrary units/);
  assert.equal(get('plot-error').hidden, false);
  get('cursor').value = '140';
  get('cursor').oninput();
  assert.equal(get('plot').dataset.frame, 'D:140');

  const result = [];
  for (const id of ['temperature', ...sensor.evaluation.map(s => s.id)]) {
    get('scenario').value = id;
    get('scenario').onchange({target: get('scenario')});
    for (let time = 10; time <= 210; time += 10) {
      get('cursor').value = String(time); get('cursor').oninput();
      result.push(Object.fromEntries(['plot', 'route', 'details', 'verdict', 'scores'].map(k =>
        [k, k === 'plot' ? get(k).dataset.frame : get(k).textContent])));
    }
  }
  return result;
}
assert.equal(consume(roundTrip).length, 84);
assert.deepEqual(consume(roundTrip), consume(model));
console.log('PASS: timestamped session JSON; 84 exact frame payloads and headless consumer states; frozen splits; test-outcome fit/calibration isolation; invalid packet rejection.');
