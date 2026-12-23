import assert from 'node:assert/strict';
import {inspectTrial, describeTrial, recordRuleEvent, RuleEvent} from './history.mjs';
import {run, outcome} from './world.mjs';
let settings = {shared:50,overrides:{North:20,East:80,South:60}}, events=[];
const frozen=[];
for (const name of ['East','South','North']) {
  const before=structuredClone(settings);
  settings.shared=settings.overrides[name]; settings.overrides[name]=null;
  events=recordRuleEvent(events,RuleEvent.promote,name,before,settings);
  frozen.push(before);
}
const afterThree=structuredClone({seed:2407,name:'North',midpoint:20,prediction:'equal',observed:'equal',settings,events});
const before=structuredClone(settings); settings=frozen.pop();
events=recordRuleEvent(events,RuleEvent.undo,'North',before,settings);
const afterUndo=structuredClone({seed:2407,name:'North',midpoint:20,prediction:'fewer',observed:'fewer',settings,events});
const source=JSON.stringify([afterThree,afterUndo]);
const r3=inspectTrial(afterThree), r4=inspectTrial(afterUndo);
assert.deepEqual(r3.branches.map(b=>[b.name,b.midpoint,b.source]),[['North',20,'inherit'],['East',20,'inherit'],['South',20,'inherit']]);
assert.deepEqual(r3.changes.map(e=>[e.kind,e.name,e.before.shared,e.after.shared]),[['promote','East',50,80],['promote','South',80,60],['promote','North',60,20]]);
assert.deepEqual(r4.branches.map(b=>[b.name,b.midpoint,b.source]),[['North',20,'local'],['East',60,'inherit'],['South',60,'inherit']]);
assert.equal(r4.changes.at(-1).kind,'undo');
for (const trial of [afterThree,afterUndo]) {
 assert.equal(outcome(run(2407,[0,trial.settings.shared,100]).at(-1),run(2407,[0,trial.midpoint,100]).at(-1)),trial.prediction);
 assert.ok(describeTrial(trial).includes('knots(0,'));
}
r3.branches[0].midpoint=999; r4.changes[0].after.shared=999;
assert.equal(JSON.stringify([afterThree,afterUndo]),source);
assert.throws(()=>inspectTrial({...afterUndo,midpoint:100}));
const equalLocal={seed:2407,name:'North',midpoint:50,prediction:'equal',observed:'equal',settings:{shared:50,overrides:{North:50,East:null,South:null}},events:[]};
assert.equal(inspectTrial(equalLocal).branches[0].source,RuleEvent.local);
assert.equal(inspectTrial(equalLocal).branches[1].source,RuleEvent.inherit);
console.log('PASS: three promotions, undo, inherited/local rules, frozen inputs, independent trajectories, mutation isolation and mismatch rejection');
