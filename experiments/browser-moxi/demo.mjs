import {MOXI_MOD_COMMAND} from '../../native/hosts/moxi_web_host.mjs';
import {instantiateMoxi, EventKind, Control, AppField, NodeField} from './runtime.mjs';
import {mountRuntime} from './moxi-browser.mjs';
import {verify} from './verify.mjs';
const $ = id => document.getElementById(id);
// Browser choices map to the GraphTools values accepted by the Wasm ABI.
const GraphTools = Object.freeze({overview:0, search:1, simulation:2, display:3});
const frames = [], inputSamples = [];
let runtime, bytes, animate = true, failure = null;
const panes = new Map();
function fail(error) {
  failure = String(error); $('failure').textContent = failure;
  for (const id of [...panes.keys()]) dispose(id);
  runtime?.dispose();
  $('status').textContent = 'Runtime unavailable';
}
function record(samples) {
  return sample => {
    samples.push(sample);
    if (samples.length>240) samples.shift();
  };
}
function setAnimate(value) {
  animate = value;
  for (const pane of panes.values()) pane.setAnimate(value);
}
function guarded(fn) { return (...args) => { try { return fn(...args); } catch (e) { fail(e); } }; }
function updatePaneControls() {
  const hasA=panes.has('a');
  for (const id of ['dispose-a','resize-a','tools-a']) $(id).disabled=!hasA;
  $('recreate-a').disabled=hasA;
  $('tools-b').disabled=!panes.has('b');
  $('status').textContent=['No live Mojo/Moxi instances','One live Mojo/Moxi instance','Two live Mojo/Moxi instances'][panes.size];
}
function setTools(id,owner) {
  if(runtime.invoke('moxi_set_graph_tools',owner.handle,GraphTools[$('tools-'+id).value])!==0)
    throw new Error('Could not update graph tools');
}
function mount(id) {
  if (panes.has(id)) return;
  const pane=mountRuntime($(id),runtime,{
    animate, onFrame:record(frames), onInput:record(inputSamples), onError:fail,
    setup(owner) {
      setTools(id,owner);
      for(let i=0;i<100;i++) owner.event(EventKind.frame);
      for(const key of [Control.fit,Control.pause,Control.labels])
        owner.event(EventKind.action,{key,value:1});
    },
  });
  panes.set(id,pane);
  updatePaneControls();
}
function dispose(id) {
  const pane=panes.get(id);
  if (!pane) return;
  panes.delete(id);
  pane.dispose();
  $('tools-'+id).value='overview';
  updatePaneControls();
}
function search(id,text) {
  const pane=panes.get(id);
  if (!pane) return;
  const menu=$('tools-'+id);
  if(menu.value!=='search'){menu.value='search';menu.dispatchEvent(new Event('change'));}
  const bounds=pane.lastFrame.semantics.find(n=>n.id===Control.search).bounds;
  pane.owner.event(EventKind.down,{x:bounds.x+5,y:bounds.y+5});
  pane.owner.event(EventKind.up,{x:bounds.x+5,y:bounds.y+5});
  pane.owner.event(EventKind.key,{key:97,modifiers:MOXI_MOD_COMMAND});
  pane.owner.text(text);pane.owner.event(EventKind.action,{key:Control.find,value:1});pane.refresh();
}
async function runVerification() {
  $('status').textContent='Comparing actual Wasm app with native fixtures…';
  const [fixture,initial,final]=await Promise.all(['native.txt','native-initial.svg','native-final.svg'].map(name=>fetch(`./dist/${name}`).then(r=>{if(!r.ok)throw Error(`Missing ${name}`);return r.text();})));
  const result=await verify(bytes,fixture,initial,final);
  const evidence={userAgent:navigator.userAgent,verification:result,frames,inputSamples,runtime:runtime.stats()};
  $('evidence').textContent=JSON.stringify(evidence,null,2);$('status').textContent=`Passed: ${result.comparisons} native comparisons; 100 disposal cycles`;
  window.moxiDemo.verification=evidence;return evidence;
}
try {
  if(new URLSearchParams(location.search).has('unsupported'))throw Error('Unsupported runtime: WebAssembly memory64 is required; no JavaScript graph fallback (forced feature-gate scenario)');
  const response=await fetch('./dist/browser.wasm');if(!response.ok)throw Error('Build browser.wasm before opening this demo');bytes=new Uint8Array(await response.arrayBuffer());
  runtime=await instantiateMoxi(bytes);mount('a');mount('b');
  for (const id of ['a','b']) {
    const menu=$('tools-'+id);
    menu.onchange=guarded(()=>{
      const pane=panes.get(id);
      if (!pane?.owner) return;
      setTools(id,pane.owner);
      pane.refresh();
    });
  }
  $('dispose-a').onclick=guarded(()=>dispose('a'));
  $('recreate-a').onclick=guarded(()=>mount('a'));
  $('resize-a').onclick=guarded(()=>{ $('a').style.height=$('a').style.height==='720px'?'640px':'720px'; });
  $('animate').onclick=()=>{setAnimate(!animate);$('animate').textContent=animate?'Stop animation':'Start animation';};
  $('verify').onclick=()=>runVerification().catch(fail);
  window.moxiDemo={panes,runtime,frames,inputSamples,runVerification,search,dispose,mount,EventKind,Control,AppField,NodeField,setAnimate,get failure(){return failure;}};
  addEventListener('pagehide',()=>{for(const id of [...panes.keys()])dispose(id);runtime.dispose();},{once:true});
} catch(error) { fail(error); }
