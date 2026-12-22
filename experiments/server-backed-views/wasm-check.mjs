import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {fingerprint} from './fingerprint.mjs';
import {instantiateMoxi,EventKind,Capability,ViewFlag,Status} from '../browser-moxi/runtime.mjs';
const {inputs}=await fingerprint();
assert.deepEqual(inputs,[...new Set(inputs)].sort());
for(const dependency of ['browser.mojo','support.mojo','runtime.mjs','fdg/input.mjs']){
  assert.ok(inputs.includes('experiments/browser-moxi/'+dependency),dependency);
}
const runtime=await instantiateMoxi(await readFile(new URL('./dist/density.wasm',import.meta.url)));
assert.equal(runtime.invoke('moxi_abi_version'),1);
assert.equal(runtime.capabilities,Capability.wheel);
assert.throws(()=>runtime.create({initial:{}}),/no initial input/);
const a=runtime.create({width:640,height:480}),b=runtime.create({width:640,height:480});
// Reading lifecycle flags must never set the transport to ready.
assert.equal(a.status(),ViewFlag.dirty);
assert.match(a.render().svg,/Loading grid/);
assert.equal(a.status(),0);
assert.equal(runtime.invoke('moxi_set_transport_status',a.handle,2),Status.ok);
assert.equal(a.status(),ViewFlag.dirty);
assert.equal(a.status(),ViewFlag.dirty);
assert.match(a.render().svg,/Connection error/);
assert.equal(runtime.invoke('moxi_set_transport_status',a.handle,3),Status.invalidInput);
assert.equal(a.status(),0);
assert.match(a.render().svg,/Connection error/);
assert.throws(()=>a.event(EventKind.key),RangeError);
assert.throws(()=>a.event(EventKind.down,{x:100001}),RangeError);
assert.equal(runtime.invoke('moxi_grid',a.handle,0,0,1,1),0);
for(let i=0;i<1024;i++)assert.equal(runtime.invoke('moxi_count',a.handle,i%100),0);
assert.equal(runtime.invoke('moxi_count',a.handle,10),-2);
assert.equal(runtime.invoke('moxi_grid',a.handle,NaN,0,1,1),-2);
assert.equal(runtime.invoke('moxi_set_transport_status',a.handle,0),0);
a.event(EventKind.down,{x:200,y:200});assert.ok(a.status() & ViewFlag.handled);a.event(EventKind.move,{x:270,y:230});a.event(EventKind.up,{x:270,y:230});a.event(EventKind.scroll,{x:270,y:230,value:4});
const wasm=a.render().svg,native=(await readFile(new URL('./dist/native.svg',import.meta.url),'utf8')).trim();
const number=/-?\d+(?:\.\d+)?/g,colors=/rgba\([^)]*\)/g;
assert.equal(wasm.replace(number,'N'),native.replace(number,'N'),'SVG structure and text');
function closeNumbers(left,right,tolerance){const aa=left.match(number).map(Number),bb=right.match(number).map(Number);assert.equal(aa.length,bb.length);for(let i=0;i<aa.length;i++)assert.ok(Math.abs(aa[i]-bb[i])<=tolerance,`scalar ${i}: ${aa[i]} vs ${bb[i]}`);}
closeNumbers(wasm.match(colors).join(' '),native.match(colors).join(' '),1); // native FMA vs Wasm can cross an 8-bit color rounding boundary
closeNumbers(wasm.replace(colors,''),native.replace(colors,''),0.0002);

assert.notEqual(a.inspect(0,0),0);assert.equal(b.inspect(0,0),0);assert.equal(a.inspect(0,6),1024);
const before=runtime.stats().liveBytes;
for(let i=0;i<20;i++)a.render();assert.equal(runtime.stats().liveBytes,before);
a.event(EventKind.down,{x:300,y:200});a.event(EventKind.up,{x:300,y:200});assert.ok(a.inspect(0,5)>=0);
for(let i=1;i<=32;i++)assert.equal(runtime.invoke('moxi_exact',a.handle,i),0);
assert.equal(runtime.invoke('moxi_exact',a.handle,33),-2);
assert.equal(a.dispose(),true);
assert.equal(a.dispose(),false);
assert.throws(()=>a.status(),/disposed/);
assert.equal(runtime.invoke('moxi_status',a.handle),Status.invalidHandle);
assert.equal(runtime.invoke('moxi_set_transport_status',a.handle,0),Status.invalidHandle);
assert.equal(runtime.invoke('moxi_destroy',a.handle),-1);assert.equal(b.inspect(0,0),0);b.dispose();
assert.equal(runtime.stats().liveBytes,0);
for(let i=0;i<20;i++){const c=runtime.create({width:640,height:480});c.render();c.dispose();assert.equal(runtime.stats().liveBytes,0);}
console.log(JSON.stringify({passed:['ABI v1 wheel, read-only lifecycle flags, transport error and stale handles','native/Wasm SVG structure and numeric parity: geometry 0.0002px, 8-bit color 1','independent views','grid/exact caps','nonfinite rejection','stable live allocations after renders','20 dispose/recreate cycles'],stats:runtime.stats()},null,2));
