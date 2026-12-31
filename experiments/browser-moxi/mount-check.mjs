// Real browser checks against the same loopback server as browser-check.mjs.
import assert from 'node:assert/strict';
import {mkdir, readFile, writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
const Engine = Object.freeze({chromium:'chromium', webkit:'webkit', firefox:'firefox'});
const engine = process.env.MOXI_BROWSER_ENGINE || Engine.chromium;
assert.ok(Object.values(Engine).includes(engine), 'Expected chromium, webkit or firefox');
const automationModule = import.meta.resolve(process.env.MOXI_PLAYWRIGHT_MODULE || 'playwright');
const {[engine]: browserType} = await import(automationModule);
const here = path.dirname(fileURLToPath(import.meta.url));
const origin = new URL(process.env.MOXI_DEMO_URL || 'http://127.0.0.1:8765/experiments/browser-moxi/');
assert.ok(['127.0.0.1','localhost','[::1]'].includes(origin.hostname));
const output = process.env.MOXI_EVIDENCE_DIR || path.join(here,'dist/mount',engine);
await mkdir(output,{recursive:true});
const executablePath = process.env.MOXI_BROWSER_EXECUTABLE || (engine===Engine.chromium ? process.env.MOXI_CHROME : undefined);
const browser = await browserType.launch({headless:true,executablePath});
const viewport = {width:800,height:720};
const page = await browser.newPage({viewport,deviceScaleFactor:2});
page.setDefaultTimeout(10000);
const errors = [];
page.on('pageerror',error=>errors.push(String(error)));
const checks = [];
const check = (step,expected,observed)=>{
  assert.deepEqual(observed,expected,step);
  checks.push({step,expected,observed});
};
const count = id=>page.locator('#'+id+' svg text').nth(1).textContent();
const click = async id=>{
  const button = page.locator('#'+id+' [role=button]');
  await button.scrollIntoViewIfNeeded();
  const box = await button.boundingBox();
  await page.mouse.click(box.x+box.width-5,box.y+box.height/2);
};
try {
  const hashes={};
  const served=['dist/browser.wasm','dist/counter.wasm','dist/runtime-test.wasm','counter.html',
    'runtime.mjs','moxi-browser.mjs','fdg/input.mjs','../../native/hosts/web-shared/memory64.mjs','../shared/demo.css',
    '../../native/hosts/moxi_web_host.mjs'];
  const digest = bytes=>createHash('sha256').update(bytes).digest('hex');
  const model=process.env.MOXI_COUNTER_MODEL || path.resolve(here,'../../src/moxi_demo/authoring_examples/counter.mojo');
  for(const file of [...served,'dist/counter-native.txt','dist/toolchain.txt','counter/adapter.mojo','counter/native.mojo',
    'browser.mojo','support.mojo','mount-check.mjs','fdg/adapter.mojo','fdg/exports.mojo','build.sh','../../native/hosts/web-shared/retarget.py',
    '../../pixi.lock','../../pixi.toml','../../scripts/canvas-build-backend']) {
    hashes[file]=digest(await readFile(path.join(here,file)));
  }
  hashes['model/counter.mojo']=digest(await readFile(model));
  for(const file of served) {
    const response=await page.request.get(new URL(file,origin).href);
    assert.equal(response.status(),200,file);
    assert.equal(digest(await response.body()),hashes[file],'Served bytes differ for '+file);
  }
  await page.goto(new URL('counter.html',origin).href);
  check('Counter model heading',process.env.MOXI_COUNTER_LABEL ?? 'Running total',
    await page.locator('#counter svg text').first().textContent());
  const expected = (await readFile(path.join(here,'dist/counter-native.txt'),'utf8')).trim().split(/\s+/).map(n=>'Count: '+n);
  const observed = [await count('counter')];
  await click('counter'); observed.push(await count('counter'));
  for (const key of ['Enter','Space']) { await page.keyboard.press(key); observed.push(await count('counter')); }
  check('Authoring example at DPR 2, pointer then Enter then Space vs native',expected,observed);
  await page.screenshot({path:path.join(output,'counter.png')});

  // An ordinary page without the demo stylesheet or any app scripts.
  const fixture = new URL('mount-test.html',origin).href;
  await page.route(fixture,route=>route.fulfill({contentType:'text/html',body:`
    <style>section {width:340px;height:320px} body {margin:0}</style>
    <input id="outside"><div style="height:500px"></div>
    <section id="a"><span id="keep" hidden>keep</span></section><section id="b"></section>`}));
  await page.goto(fixture);
  await page.evaluate(async firstCount=>{
    const {mountMoxi,mountRuntime} = await import('./moxi-browser.mjs');
    const {instantiateMoxi} = await import('./runtime.mjs');
    const module = await (await fetch('./dist/counter.wasm')).arrayBuffer();
    const frames=[],inputs=[],failures=[];
    const options = {module,onFrame:f=>frames.push(f),onInput:i=>inputs.push(i),onError:e=>failures.push(String(e))};
    // WebKit has no CDP listener inspection. Track only the mount's surface
    // and document registrations, including removal by AbortSignal.
    const registrations=new Set();
    const {addEventListener,removeEventListener}=EventTarget.prototype;
    EventTarget.prototype.addEventListener=function(type,fn,opts){
      addEventListener.call(this,type,fn,opts);
      if(this.matches?.('[data-moxi-surface]') || (this===document && type==='visibilitychange'))
        registrations.add({target:this,type,fn,signal:opts?.signal});
    };
    EventTarget.prototype.removeEventListener=function(type,fn,opts){
      removeEventListener.call(this,type,fn,opts);
      for(const entry of registrations)
        if(entry.target===this && entry.type===type && entry.fn===fn) registrations.delete(entry);
    };
    const liveListeners=()=>[...registrations].filter(entry=>!entry.signal?.aborted).map(entry=>entry.type);
    const observers=new Set(), rafs=new Set();
    const request=window.requestAnimationFrame, cancel=window.cancelAnimationFrame;
    window.requestAnimationFrame = fn=>{
      const id=request(t=>{rafs.delete(id);fn(t);}); rafs.add(id);return id;
    };
    window.cancelAnimationFrame = id=>{rafs.delete(id);cancel(id);};
    window.ResizeObserver=class extends ResizeObserver {
      observe(target){observers.add(this);super.observe(target);}
      disconnect(){observers.delete(this);super.disconnect();}
    };
    const settle=()=>new Promise(resolve=>request(()=>request(()=>request(()=>resolve()))));
    const resources=()=>[observers.size,rafs.size,document.querySelectorAll('[data-moxi-surface], [data-moxi-accessibility], svg').length];
    const a=document.querySelector('#a'), b=document.querySelector('#b');
    let pageClicks=0;
    a.addEventListener('click',()=>pageClicks++);
    const left=await mountMoxi(a,options),right=await mountMoxi(b,{module,onError:options.onError});
    window.test={firstCount,liveListeners,a,b,left,right,options,frames,inputs,failures,mountMoxi,mountRuntime,instantiateMoxi,settle,resources,clicks:()=>pageClicks};
    await settle();
  },expected[1]);
  check('Idle Counter mounts do not schedule continuous work',[2,0,6],await page.evaluate(()=>test.resources()));
  await page.evaluate(()=>{
    test.pointerDefaults=[];
    test.a.addEventListener('pointerdown',event=>test.pointerDefaults.push(event.defaultPrevented));
  });
  await click('a');
  // The first blank click clears focus. Repeating it has no app action.
  const surface=page.locator('#a [data-moxi-surface]');
  await surface.scrollIntoViewIfNeeded();
  const box=await surface.boundingBox();
  for(let i=0;i<2;i++) await page.mouse.click(box.x+5,box.y+box.height-5);
  check('Cancel handled press and focus clearing only, preserve idle pointer default',
    [true,true,false],await page.evaluate(()=>test.pointerDefaults));
  await page.locator('#outside').fill('ordinary HTML');
  await page.evaluate(async()=>{test.a.style.width='320px';await test.settle();});
  check('Resize does not steal focus from surrounding HTML',['outside','ordinary HTML','320'],await page.evaluate(()=>
    [document.activeElement.id,document.activeElement.value,test.a.querySelector('svg').getAttribute('width')]));
  await click('a');
  check('Scrolled 320px edge hit and independent state',[expected[2],expected[0]],[await count('a'),await count('b')]);
  await click('b');
  await page.keyboard.press('Enter');
  check('Only focused Counter handles Enter',[expected[2],expected[2]],[await count('a'),await count('b')]);
  check('Unsupported wheel and unhandled key keep browser defaults',[true,true],await page.evaluate(()=>{
    const el=test.b.firstElementChild;
    return [el.dispatchEvent(new WheelEvent('wheel',{cancelable:true,deltaY:2})),
      el.dispatchEvent(new KeyboardEvent('keydown',{key:'q',cancelable:true}))];
  }));
  check('Composition and browser shortcuts never activate a semantic button',[true,true,expected[2]],await page.evaluate(()=>{
    const button=test.b.querySelector('[role=button]');
    const enter=options=>button.dispatchEvent(new KeyboardEvent('keydown',{
      key:'Enter',bubbles:true,cancelable:true,...options,
    }));
    return [enter({isComposing:true}),enter({metaKey:true}),test.right.lastFrame.semantics[1].label];
  }));
  await page.screenshot({path:path.join(output,'isolation.png'),fullPage:true});
  const measurements=await page.evaluate(()=>({stats:test.left.stats(),frames:test.frames.slice(),inputs:test.inputs.slice()}));
  check('Double disposal, stale semantic click and unrelated page handler',[true,false,0,true,true],await page.evaluate(()=>{
    const stale=test.a.querySelector('[role=button]'),before=test.clicks();
    test.retiredSurface=test.a.querySelector('[data-moxi-surface]');
    const first=test.left.dispose(),second=test.left.dispose();
    stale.click();test.a.click();
    return [first,second,test.left.stats().instances,!!test.a.querySelector('#keep'),test.clicks()===before+1];
  }));
  await click('b');
  check('B still interactive after A disposal',expected[3],await count('b'));
  const empty=[0,0,0];
  check('Detach, dispose, then 12 mount/interact/dispose cycles',empty,await page.evaluate(async()=>{
    const {b,right,a,options,mountMoxi}=test;
    b.remove();right.dispose();document.body.append(b);
    for(let i=0;i<12;i++){
      const view=await mountMoxi(a,options);
      a.querySelector('[role=button]').click();
      if(!view.lastFrame.svg.includes(test.firstCount)) throw Error('Semantic press failed');
      view.dispose();
      if(view.stats().instances || view.stats().memoryBytes) throw Error('Runtime retained');
    }
    await test.settle();
    return test.resources();
  }));
  check('All retired surface and visibility registrations released',[],await page.evaluate(()=>test.liveListeners()));
  const cdp=engine===Engine.chromium ? await page.context().newCDPSession(page) : null;
  async function listeners(expression) {
    const {result}=await cdp.send('Runtime.evaluate',{expression});
    const {listeners}=await cdp.send('DOMDebugger.getEventListeners',{objectId:result.objectId,depth:0});
    return listeners.map(item=>item.type);
  }
  if(cdp) check('Detached surface retains no input listeners',[],await listeners('test.retiredSurface'));
  check('Disposing a shared runtime releases both mounts',[2,0,false,false,...empty],await page.evaluate(async()=>{
    const {a,b,mountRuntime,options}=test;
    const runtime=await test.instantiateMoxi(options.module);
    const left=mountRuntime(a,runtime,options),right=mountRuntime(b,runtime,options);
    const before=runtime.stats().instances;
    runtime.dispose();
    return [before,runtime.stats().instances,left.dispose(),right.dispose(),...test.resources()];
  }));
  check('Zero-size deferral and reveal',[0,1,1],await page.evaluate(async()=>{
    test.a.hidden=true;
    const v=await test.mountMoxi(test.a,test.options);
    const before=v.stats().instances;
    test.a.hidden=false;await test.settle();
    const result=[before,v.stats().instances,test.a.querySelectorAll('svg').length];
    v.dispose();return result;
  }));
  const startup=await page.evaluate(async()=>{
    const {a,options,mountMoxi,resources}=test;
    const rejected=[];
    async function reject(overrides,pattern,signal){
      try { await mountMoxi(a,{...options,...overrides,signal}); }
      catch(error) {
        if(!pattern.test(String(error)) || resources().some(Boolean)) throw error;
        rejected.push(String(error));return;
      }
      throw Error('Unexpected successful mount');
    }
    await reject({module:'./dist/missing.wasm'},/404/);
    await reject({module:new Uint8Array([1,2])},/CompileError/);
    await reject({module:'./dist/runtime-test.wasm'},/ABI/);
    // Simulate incompatible declarations on an otherwise real module.
    const instantiate=WebAssembly.instantiate;
    try {
      for(const [name,value,pattern] of [['moxi_abi_version',2,/version 2, expected 1/],
        ['moxi_capabilities',16,/Unsupported Moxi capabilities/]]) {
        WebAssembly.instantiate=async (...args)=>{
          const instance=await instantiate(...args);
          return {exports:{...instance.exports,[name]:()=>value}};
        };
        await reject({},pattern);
      }
    } finally { WebAssembly.instantiate=instantiate; }
    await reject({initial:42},/no initial input/);
    await reject({module:'./dist/browser.wasm',initial:{groups:[1],links:[[0,1,1]]}},/invalid edge/);
    await reject({setup(){throw Error('partial startup');}},/partial startup/);
    a.style.width='319px';await reject({},/CSS pixels/);a.style.width='320px';
    const validate=WebAssembly.validate;
    try { WebAssembly.validate=()=>false;await reject({},/memory64/); }
    finally { WebAssembly.validate=validate; }
    const pre=new AbortController();pre.abort();
    await reject({},/AbortError/,pre.signal);
    const fetching=new AbortController(), fetchModule=window.fetch;
    let cancelledFetch=false;
    try {
      window.fetch=(_, {signal})=>new Promise((_,reject)=>{
        signal.addEventListener('abort',()=>{cancelledFetch=true;reject(signal.reason);},{once:true});
      });
      const pending=reject({module:'./pending.wasm'},/AbortError/,fetching.signal);
      fetching.abort();await pending;
      if(!cancelledFetch) throw Error('Pending fetch was not cancelled');
    } finally {window.fetch=fetchModule;}
    // Block compilation until after the caller has observed rejection.
    const compile=WebAssembly.compile,controller=new AbortController();
    let resume,entered;
    const blocked=new Promise(resolve=>resume=resolve),started=new Promise(resolve=>entered=resolve);
    try {
      WebAssembly.compile=async bytes=>{entered();await blocked;return compile(bytes);};
      const failure=reject({},/AbortError/,controller.signal);
      await started;controller.abort();await failure;
      // Observe the delayed runtime's lifetime signal, even though no view
      // is returned to the cancelled caller. Bound the wait on failure.
      const Controller=window.AbortController;
      let released,timer;
      const disposed=new Promise((resolve,reject)=>{
        released=resolve;
        timer=setTimeout(()=>reject(Error('Late runtime was not disposed')),5000);
      });
      try {
        window.AbortController=class extends Controller {
          constructor(){super();this.signal.addEventListener('abort',released,{once:true});}
        };
        resume();await disposed;
      } finally {window.AbortController=Controller;clearTimeout(timer);}
    } finally {WebAssembly.compile=compile;resume();}
    await test.settle();
    return rejected;
  });
  check('Startup failures and cancellation before startup, during fetch and compilation',13,startup.length);
  check('No startup callbacks, DOM, observers or animation requests',[0,...empty],
    await page.evaluate(()=>[test.failures.length,...test.resources()]));
  const trap=await page.evaluate(async()=>{
    const {a,options,mountRuntime,instantiateMoxi,failures}=test;
    const runtime=await instantiateMoxi(options.module,{heapLimit:131072});
    const view=mountRuntime(a,runtime,options);
    const stale=a.querySelector('[data-moxi-surface]');
    try {for(let i=0;i<8;i++)runtime.create().render();}
    catch(error) {if(!/heap capacity/.test(String(error))) throw error;}
    stale.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter'}));
    const result=[runtime.stats().state,failures.length,view.dispose(),...test.resources()];
    runtime.dispose();
    return result;
  });
  check('Heap trap poisons module, reports once, automatically releases host',['failed',1,false,...empty],trap);
  check('Fresh module recovers after trap and post-start abort has no effect',expected[1],await page.evaluate(async()=>{
    const controller=new AbortController();
    const view=await test.mountMoxi(test.a,{...test.options,signal:controller.signal});
    controller.abort();test.a.querySelector('[role=button]').click();
    const label=view.lastFrame.semantics[1].label;view.dispose();return label;
  }));
  check('Late unsupported resize stops dispatch and reports exactly once',[2,false,...empty],await page.evaluate(async()=>{
    const view=await test.mountMoxi(test.a,test.options);
    test.a.style.width='4100px';await test.settle();test.a.style.width='320px';await test.settle();
    return [test.failures.length,view.dispose(),...test.resources()];
  }));
  const failures=await page.evaluate(()=>test.failures);
  assert.match(failures[0],/heap capacity/);assert.match(failures[1],/CSS pixels/);
  check('Graph input, animation, hidden surface and simulated document pause/resume',[2,true,true,true,true,true,...empty],await page.evaluate(async()=>{
    const {mountMoxi,a,settle,resources}=test;
    let frames=0;
    const view=await mountMoxi(a,{module:'./dist/browser.wasm',initial:{groups:[1,2],links:[[0,1,1]]},onFrame:()=>frames++});
    await settle();const advanced=frames>1;
    a.hidden=true;await settle();const paused=frames;await settle();
    const quiet=paused===frames;
    a.hidden=false;await settle();
    const resumed=frames>paused;
    // Simulate document visibility independently of zero-size layout.
    Object.defineProperty(document,'hidden',{configurable:true,value:true});
    document.dispatchEvent(new Event('visibilitychange'));
    const background=frames;
    await settle();
    const suspended=frames===background && resources()[1]===0;
    delete document.hidden;
    document.dispatchEvent(new Event('visibilitychange'));
    await settle();
    const result=[view.owner.inspect(-1,6),advanced,quiet,resumed,suspended,frames>background];
    view.dispose();return [...result,...resources()];
  }));
  if(cdp) check('No document visibility listeners remain',[],(await listeners('document')).filter(type=>type==='visibilitychange'));
  await cdp?.detach();
  check('No mount listeners after failure and recovery',[],await page.evaluate(()=>test.liveListeners()));
  check('No uncaught browser errors',[],errors);
  const evidence={capturedAt:new Date().toISOString(),engine,
    automation:JSON.parse(await readFile(new URL('package.json',automationModule),'utf8')).version,
    node:process.version,origin:origin.href,source:'working tree with SHA-256 hashes',browser:browser.version(),viewport,deviceScaleFactor:2,
    base:execFileSync('git',['rev-parse','HEAD'],{cwd:here,encoding:'utf8'}).trim(),served,hashes,checks,measurements,startup,failures};
  await writeFile(path.join(output,'mount.json'),JSON.stringify(evidence,null,2)+'\n');
  console.log(JSON.stringify({checks:checks.length,errors,output}));
} finally {await browser.close();}
