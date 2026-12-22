import test from "node:test";
import assert from "node:assert/strict";
import {Kind, Order, Timing, initial, append, edit, revise, selected, validate, schedule, angleAt} from "./score.mjs";

function score() {
  let d = append(append(initial(), Kind.motion), Kind.group);
  d = edit(d, x => { x.selected = 3; });
  d = append(append(d, Kind.motion), Kind.motion);
  return edit(d, x => { selected(x).children[1].beats = 3; });
}
test("sequences concatenate and a group spans its longest motion", () => {
  assert.deepEqual(schedule(score()), {duration:8, events:[
    {id:2,start:0,end:2}, {id:4,start:2,end:4}, {id:5,start:2,end:8}]});
});
test("revision reinterprets every instance and preserves slot identity across reopen", () => {
  const d = score();
  const next = revise(d, {...d.schema, beat:3, order:Order.reverse});
  assert.deepEqual(schedule(next), {duration:12, events:[
    {id:4,start:0,end:3}, {id:5,start:0,end:9}, {id:2,start:9,end:12}]});
  assert.equal(next.revision, 2);
  assert.equal(selected(next).id, 3);
  assert.deepEqual(next.root, d.root);
  assert.deepEqual(validate(JSON.parse(JSON.stringify(next))), next);
});
test("incompatible group, invalid timing, duplicate names and unknown types fail atomically", () => {
  const d = score(), before = JSON.stringify(d);
  for (const patch of [{capacity:1},{beat:0},{beat:1.5},{names:{...d.schema.names,group:"Sweep"}}]) {
    assert.throws(() => revise(d, {...d.schema,...patch}));
  }
  assert.throws(() => append(d, "unknown"));
  assert.equal(JSON.stringify(d), before);
});
test("moving joint sums overlapping motions and leaves the original sketch intact", () => {
  const d = score(), arm = edit(d, x => { x.sketch.arm = 36; });
  assert.deepEqual(arm.sketch, {...d.sketch,arm:36});
  assert.equal(d.sketch.arm, null);
  const {events} = schedule(arm);
  assert.equal(angleAt(events,1),60);
  assert.ok(Math.abs(angleAt(events,3)-90)<1e-8);
});
test("leaf slots and capacity enforce the insertion grammar", () => {
  const group = score();
  const full = revise(group,{...group.schema,capacity:2});
  assert.throws(() => append(full, Kind.motion), /Capacity/);
  assert.throws(() => append(edit(group, x => { x.selected=2; }),Kind.sequence), /Select a sequence/);
});

test("steps preserve long tails and count empty slots as rests", () => {
  let d = append(append(append(initial(), Kind.motion), Kind.group), Kind.motion);
  d = edit(d, x => { x.root.children[0].beats = 4; });
  const step = revise(d, {...d.schema, timing: Timing.step});
  // The empty middle slot delays #4 by one beat. #2 rings past #4.
  assert.deepEqual(schedule(step), {duration:8, events:[
    {id:2,start:0,end:8}, {id:4,start:4,end:6}]});
  const tail = append(append(step, Kind.group), Kind.group);
  assert.equal(schedule(tail).duration, 10);
  const short = edit(tail, x => { x.root.children[0].beats = 1; });
  assert.deepEqual(schedule(short), {duration:10, events:[
    {id:2,start:0,end:2}, {id:4,start:4,end:6}]});
  assert.equal(angleAt(schedule(short).events, 3), 0);
  assert.throws(() => validate({...step, format:1}), /version/);
  assert.throws(() => validate({...d, format:2}), /version/);
  const serial = revise(step, {...step.schema, timing: Timing.serial});
  assert.equal(serial.format, 1);
  assert.deepEqual(schedule(serial), schedule(d));
  for (const timing of [null, "", "unsupported"]) {
    assert.throws(() => revise(d, {...d.schema, timing}), /sequence timing/);
  }
});

test("step siblings can cross even when neither interval contains the other", () => {
  const d = edit(append(append(initial(), Kind.motion), Kind.motion), x => {
    for (const motion of x.root.children) motion.beats = 2;
  });
  const step = revise(d, {...d.schema, timing: Timing.step});
  assert.deepEqual(schedule(step), {duration:6, events:[
    {id:2,start:0,end:4}, {id:3,start:2,end:6}]});
  assert.ok(Math.abs(angleAt(schedule(step).events, 3) - 60 * Math.SQRT2) < 1e-8);
  assert.equal(schedule(d).duration, 8);
});
