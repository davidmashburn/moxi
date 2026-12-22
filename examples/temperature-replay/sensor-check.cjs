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
