import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

// Like anywidget's blob URL, a data URL cannot resolve relative dependencies.
const asset = name => readFileSync(new URL('../dist/interactive/' + name, import.meta.url));
const {default:widget,Channel,Kind,Life,Protocol,instantiateMoxi,EventKind,Control,AppField} =
  await import('data:text/javascript;base64,' + asset('widget.mjs').toString('base64'));
const phases = [];
const runtime = await instantiateMoxi(asset('browser.wasm'), {observe: phase => phases.push(phase)});
try {
  const owner = runtime.create({graph:{groups:[0,1],links:[[0,1,1]]}});
  assert.equal(owner.inspect(-1,AppField.nodes),2);
  owner.event(EventKind.action,{key:Control.fit,value:1});
  assert.deepEqual(phases,[]);
  owner.event(EventKind.frame);
  assert.deepEqual(phases,[3,4], 'frame dispatch');
  assert.match(owner.render().svg,/<svg/);
  assert.deepEqual(phases,[3,4,0,1,2], 'scene construction and SVG serialization');
} finally {
  runtime.dispose();
}
console.log('Standalone widget: graph transfer, inspection, frame and render phases passed');

// Exercise teardown inside queue(), while the calling widget handler is still
// on the stack. Drive the bundled runtime with a manual animation clock.
async function checkInterruptedSend(during) {
  const frames=new Map(), elements=new Map();
  let id=0, receive, failNext=during==='startup';
  class Element extends EventTarget {
    dataset={};
    querySelector(key) {
      if(!elements.has(key))elements.set(key,new Element());
      return elements.get(key);
    }
    getBoundingClientRect(){return {left:0,top:0,width:1000,height:620};}
    setAttribute(){} focus(){} setPointerCapture(){} releasePointerCapture(){}
  }
  const el=new Element(), surface=el.querySelector('.moxi-surface');
  const values={graph:{groups:[0,1],links:[[0,1,1]]},wasm:asset('browser.wasm').toString('base64')};
  const model={
    get:key=>values[key], on:(_,fn)=>receive=fn, off:()=>receive=null,
    send(message){
      if(message.kind===Kind.dispose)return;
      if(message.kind===Kind.state && failNext)throw Error('Disconnected during '+during);
      receive({...message,kind:Kind.ack});
    }
  };
  const pointer=type=>surface.dispatchEvent(Object.assign(new Event(type),{
    pointerId:1,button:0,clientX:400,clientY:300
  }));
  const mocks={
    window:new EventTarget(),
    ResizeObserver:class {observe(){} disconnect(){}},
    requestAnimationFrame:fn=>{frames.set(++id,fn);return id;},
    cancelAnimationFrame:key=>frames.delete(key)
  };
  const saved=Object.getOwnPropertyDescriptors(globalThis);
  Object.assign(globalThis,mocks);
  let dispose;
  try {
    dispose=widget.render({el,model});
    const view=el.moxi;
    // Make each tested send eligible immediately, independent of Wasm startup time.
    view.channel.lastSend=-Infinity;
    const deadline=performance.now()+5000;
    while(view.life===Life.starting && performance.now()<deadline)await new Promise(setImmediate);
    if(during!=='startup'){
      assert.equal(view.life,Life.live);
      view.channel.lastSend=-Infinity;
      pointer('pointerdown');
      assert.equal(view.snapshot().dragging,true);
      failNext=true;
      view.channel.lastSend=-Infinity;
      if(during==='release')pointer('pointerup');
      else {
        pointer('pointermove');
        for(const [key,fn] of [...frames])if(frames.delete(key))fn(performance.now()+50);
      }
    }
    assert.equal(view.life,Life.failed);
    assert.ok(el.querySelector('.moxi-status').textContent.includes('Disconnected during '+during));
    assert.equal(view.owner,null);
    assert.equal(frames.size,0,'frame retained after '+during+' failure');
    assert.ok(Object.values(view.resources).every(active=>!active));
  } finally {
    dispose?.();
    for(const key of Object.keys(mocks)){
      if(saved[key])Object.defineProperty(globalThis,key,saved[key]);
      else delete globalThis[key];
    }
  }
}
for(const phase of ['startup','move','release'])await checkInterruptedSend(phase);
console.log('Interrupted sends: startup, queued move and release retained no callbacks');

let receive,now=0,acks=0,failures=0;
const messages=[];
const model={on:(_,fn)=>receive=fn,off:()=>receive=null,send:message=>messages.push(message)};
const identity={session:'one',generation:1,view:'view'};
const channel=new Channel(model,identity,{ack:()=>acks++,fail:()=>failures++,now:()=>now});
channel.send(Kind.hello);
for(let i=0;i<10000;i++)channel.queue({releases:Math.floor(i/100),dragging:i%100!==99});
assert.equal(messages.length,1);assert.equal(channel.metrics.maxQueued,2);
receive({v:1,...identity,seq:1,kind:Kind.ack,session:'stale'});assert.equal(acks,0);
now=200;
receive({v:1,...identity,seq:1,kind:Kind.ack});
assert.equal(messages.length,2);assert.equal(messages[1].state.releases,99);assert.equal(messages[1].state.dragging,false);
receive({v:1,...identity,seq:2,kind:Kind.ack});assert.equal(acks,2);
now+=Protocol.heartbeatMs;channel.tick();assert.equal(messages.at(-1).kind,Kind.ping);
now+=Protocol.timeoutMs+1;channel.tick();assert.equal(failures,1);
// No outstanding request means even a malformed ACK without seq is inert.
const late=receive;
assert.doesNotThrow(()=>late({v:1,...identity,kind:Kind.ack}));
channel.dispose();assert.equal(receive,null);
const count=messages.length;
now+=Protocol.heartbeatMs;
channel.dispose();channel.queue({});channel.tick();
late({v:1,...identity,kind:Kind.ack,seq:messages.at(-1).seq});
assert.equal(messages.length,count);assert.equal(channel.pending,null);
assert.equal(acks,2);assert.equal(failures,1);
console.log('Channel: 10,000 updates bounded to two slots; stale ack ignored; final release retained; timeout and disposal passed');

const closed=new Channel({...model,send:()=>{throw Error('Cannot send');}},identity,{ack:()=>{},fail:()=>failures++,now:()=>now});
assert.equal(closed.send(Kind.hello),false);assert.equal(failures,2);
assert.doesNotThrow(()=>closed.dispose());assert.equal(closed.flight,null);
console.log('Closed comm: visible failure without unhandled exception; disposal remains idempotent');

// Reentrant transports can reject Hello before send returns. Exercise the
// bundled widget so the failed view cannot start polling after teardown.
const element={dataset:{},querySelector(){return this;},setAttribute(){},addEventListener(){}};
const rejecting={
  get:()=>'',
  on:(_,handler)=>receive=handler,
  off:()=>receive=null,
  send(message){
    if(message.kind===Kind.hello)receive({...message,kind:Kind.error,detail:'Hello rejected'});
  }
};
const previousCancel=globalThis.cancelAnimationFrame;
globalThis.cancelAnimationFrame=()=>{};
try {
  const dispose=widget.render({model:rejecting,el:element});
  try {
    assert.equal(element.moxi.life,Life.failed);
    assert.equal(element.moxi.resources.timer,false,'failed view retained a heartbeat');
  } finally {
    dispose();
  }
  assert.equal(receive,null);
} finally {
  if(previousCancel===undefined)delete globalThis.cancelAnimationFrame;
  else globalThis.cancelAnimationFrame=previousCancel;
}
