// Wire values here are independent of the JS protocol constants by design.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {instantiateMoxi} from './runtime.mjs';

const dist = process.env.MOXI_DIST || fileURLToPath(new URL('./dist/',import.meta.url));
const bytes = await readFile(join(dist,'counter.wasm'));
const expected = (await readFile(join(dist,'counter-native.txt'),'utf8')).trim().split(/\s+/).map(Number);
const step = Number(process.env.MOXI_COUNTER_STEP ?? 1);
assert.ok(Number.isSafeInteger(step) && step > 0, 'Expected a positive integer Counter step');
assert.deepEqual(expected,[0,step,2*step,3*step]);
const runtime = await instantiateMoxi(bytes);
assert.equal(runtime.invoke('moxi_abi_version'),1);
assert.equal(runtime.invoke('moxi_capabilities'),0);
assert.ok(!runtime.stats().imports.some(name=>name.startsWith('moxi_graph_')));
assert.throws(()=>runtime.create({initial:{groups:[],links:[]}}),/no initial input/);
assert.equal(runtime.invoke('moxi_create',320,320,0),0n);
const elapsed = {dispatch:[],scene:[],transfer:[]};
for (let i=0; i<100; i++) {
  const owner = runtime.create({width:320,height:320});
  const check = index=>{
    const frame = owner.render();
    const label = 'Count: '+expected[index];
    assert.ok(frame.svg.includes(label) && frame.semantics.some(n=>n.label===label));
    assert.equal(owner.status() & 3,0);
    elapsed.scene.push(frame.sceneMs);
    elapsed.transfer.push(frame.transferMs);
    return frame;
  };
  const {x,y} = check(0).semantics.find(n=>n.label==='Increment').bounds;
  for (const kind of [3,10,11]) assert.equal(runtime.invoke('moxi_event',owner.handle,kind,0,0,0,0,0),-2);
  const start = performance.now();
  owner.event(1,{x:x+5,y:y+5});
  owner.event(5,{x:x+5,y:y+5});
  elapsed.dispatch.push(performance.now()-start);
  assert.equal(owner.status(),5);
  check(1);
  owner.event(2,{key:13}); check(2);
  owner.event(2,{key:32}); check(3);
  owner.dispose();
  assert.equal(runtime.invoke('moxi_status',owner.handle),-1);
  assert.equal(runtime.stats().liveAllocations,0);
}
const medianMs = Object.fromEntries(Object.entries(elapsed).map(([name,values])=>
  [name,values.sort((a,b)=>a-b)[values.length/2]]));
console.log(JSON.stringify({expected,cycles:100,medianMs,...runtime.stats()},null,2));
runtime.dispose();
