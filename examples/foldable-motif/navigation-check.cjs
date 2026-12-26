// Usage: node navigation-check.cjs BUILT.html OUTPUT_DIRECTORY [chrome|webkit]
// File cases are offline. Cache cases serve only the supplied HTML on loopback.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const {createHash} = require('node:crypto');
const {pathToFileURL} = require('node:url');
const {chromium,webkit} = require('playwright');
const Engine = Object.freeze({Chrome:'chrome',WebKit:'webkit'});
const Transport = Object.freeze({File:'file',Cache:'cache'});
const Draft = Object.freeze({Numeric:'numeric',Preview:'preview',Invalid:'invalid'});
const [html,output,engine=Engine.Chrome] = process.argv.slice(2);
assert.ok(html && output,'Provide built HTML and a new evidence directory');
assert.ok(Object.values(Engine).includes(engine),'Expected chrome or webkit');
const built = fs.readFileSync(html);
assert.ok(!built.includes('/* GEOMETRY */'),'Use the built editor');
// Claim the directory atomically before writing targets, results or downloads.
try {fs.mkdirSync(output);} catch(error) {
  if(error.code==='EEXIST') throw new Error('Output directory already exists; choose a new directory.',{cause:error});
  throw error;
}
const report = {engine,capturedAt:new Date().toISOString(),
  builtSha256:createHash('sha256').update(built).digest('hex'),
  scenarios:[],failures:[],errors:[],externalRequests:[],cachedReturns:0};
const check = (name,fn) => {try {fn();} catch(error) {report.failures.push({name,error:error.message});}};
const state = page => page.evaluate(() => ({
  instance:window.navigationInstance,events:window.navigationEvents,
  inputs:Object.fromEntries(['pitch','tilt','opening','sweep','pick'].map(id=>[id,document.getElementById(id).value])),
  current,preview,selected,measuring,history:historyStack.length,
  active:[...document.querySelectorAll('polygon.active')].map(node=>Number(node.dataset.panel)),
  rows:[...document.querySelectorAll('#comparison tr')].map(row=>[...row.cells].map(cell=>cell.textContent)),
  handles:['flat-pitch','folded-pitch','folded-tilt'].map(id=>Number(document.getElementById(id).getAttribute('aria-valuenow'))),
  sheet:document.getElementById('sheet').textContent,adjacency:document.getElementById('adjacency').textContent,
  trace:document.querySelector('#folded polyline')?.getAttribute('points') || null,
  undoDisabled:document.getElementById('undo').disabled
}));
const stable = value => {const {instance,events,...rest}=value;return rest;};
const documentFor = value => ({format:'moxi-accordion',version:1,...value.current,
  selectedPanel:value.selected,measuring:value.measuring});
const freshInputs = {pitch:'20',tilt:'30',opening:'120',sweep:'30',pick:'1'};
function fresh(value) {
  assert.deepEqual(value.inputs,freshInputs);
  assert.deepEqual(value.current,{pitch:20,tilt:30});
  assert.equal(value.preview,null);assert.equal(value.selected,1);
  assert.equal(value.measuring,false);assert.equal(value.history,0);assert.equal(value.undoDisabled,true);
}
function shown(value) {
  const config=value.preview || value.current;
  assert.deepEqual(value.active,[value.selected,value.selected]);
  assert.equal(Number(value.inputs.pick),value.selected);
  assert.deepEqual(value.handles,[config.pitch,config.pitch,config.tilt]);
  assert.deepEqual(value.rows[1].slice(0,3),[value.preview?'Preview':'Current',config.pitch+' mm',config.tilt+'°']);
  assert.equal(!!value.trace,value.measuring);
}
async function exportDocument(page,name) {
  const pending=page.waitForEvent('download');
  await page.locator('#export-document').click();
  const file=await pending;
  const target=path.join(output,name+'.json');await file.saveAs(target);
  return JSON.parse(fs.readFileSync(target,'utf8'));
}
async function exercise(browser,transport,origin) {
  const context=await browser.newContext({offline:transport===Transport.File,acceptDownloads:true,
    viewport:{width:1180,height:900}});
  context.setDefaultTimeout(10000);context.setDefaultNavigationTimeout(10000);
  await context.addInitScript(()=>{
    window.navigationInstance=Math.random();window.navigationEvents=[];
    for(const type of ['pageshow','pagehide']) addEventListener(type,event=>navigationEvents.push({type,persisted:event.persisted}));
  });
  try {
    const url=transport===Transport.File?pathToFileURL(path.resolve(html)).href:origin+'/editor';
    const away=transport===Transport.File?pathToFileURL(path.resolve(output,'away.html')).href:origin+'/away';
    for(const draft of Object.values(Draft)) {
      const page=await context.newPage(),name=transport+'-'+draft;
      page.on('pageerror',error=>report.errors.push(String(error)));
      page.on('request',request=>{
        if(/^https?:/.test(request.url())&&!request.url().startsWith(origin+'/')) report.externalRequests.push(request.url());
      });
      await page.goto(url);
      const initial=await state(page);
      check(name+' initial state',()=>{fresh(initial);shown(initial);});
      await page.locator('#pitch').fill('24.5');await page.locator('#tilt').fill('60');
      await page.getByRole('button',{name:'Apply edit',exact:true}).click();
      await page.selectOption('#pick','5');await page.locator('#measure').click();
      await page.locator('#pitch').fill('27.1');await page.locator('#tilt').fill('43');
      if(draft===Draft.Preview) await page.locator('#folded-tilt').press('ArrowUp');
      if(draft===Draft.Invalid) await page.locator('#pitch').fill('');
      const before=await state(page);
      await page.goto(away);
      // Let the outgoing document enter the cache before traversing immediately back.
      await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
      await page.goBack({waitUntil:'commit'});
      await page.waitForFunction(()=>window.navigationEvents?.at(-1)?.type==='pageshow');
      const returned=await state(page),persisted=returned.events.at(-1).persisted;
      const saved=await exportDocument(page,name+'-returned');
      await page.screenshot({path:path.join(output,name+'-returned.png'),fullPage:true});
      if(persisted) {
        report.cachedReturns++;
        check(name+' cache identity',()=>assert.equal(returned.instance,before.instance));
        check(name+' cached draft/history',()=>assert.deepEqual(stable(returned),stable(before)));
      } else check(name+' fresh return',()=>fresh(returned));
      check(name+' displayed model',()=>shown(returned));
      check(name+' committed export',()=>assert.deepEqual(saved,documentFor(returned)));
      await page.locator('#pick').press('ArrowUp');
      const selected=await state(page);
      check(name+' next panel',()=>{
        assert.equal(selected.selected,Math.max(1,returned.selected-1));shown(selected);
      });
      const invalid=persisted&&draft===Draft.Invalid;
      let expected=persisted?{pitch:Number(before.inputs.pitch),tilt:Number(before.inputs.tilt)}:{pitch:20,tilt:30};
      if(invalid) {
        await page.locator('#folded-tilt').press('ArrowUp');
        const rejected=await state(page);
        check(name+' invalid draft unchanged',()=>{
          assert.deepEqual(rejected.current,returned.current);assert.deepEqual(rejected.inputs,selected.inputs);assert.equal(rejected.preview,null);
        });
        await page.locator('#cancel').click();expected=returned.current;
      }
      await page.locator('#folded-tilt').press('ArrowUp');
      const previewed=await state(page),next={pitch:expected.pitch,tilt:expected.tilt+1};
      check(name+' next handle edit',()=>{assert.deepEqual(previewed.preview,next);shown(previewed);});
      await page.getByRole('button',{name:'Apply edit',exact:true}).click();
      const applied=await state(page),appliedExport=await exportDocument(page,name+'-applied');
      check(name+' apply and export',()=>{assert.deepEqual(applied.current,next);assert.deepEqual(appliedExport,documentFor(applied));shown(applied);});
      await page.reload();const reloaded=await state(page);
      check(name+' reload fixture',()=>{fresh(reloaded);shown(reloaded);});
      report.scenarios.push({name,persisted,before,returned,saved,selected,previewed,applied,appliedExport,reloaded});
      await page.close();
    }
  } finally {await context.close();}
}
(async()=>{
  fs.writeFileSync(path.join(output,'away.html'),'<title>Away</title><p>Offline navigation target</p>');
  const server=http.createServer((request,response)=>{
    response.setHeader('Content-Type','text/html');
    response.end(request.url==='/editor'?built:'<title>Away</title><p>Offline navigation target</p>');
  });
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const origin=`http://127.0.0.1:${server.address().port}`;
  let browser;
  try {
    const type=engine===Engine.Chrome?chromium:webkit;
    const launch={headless:true};
    if(engine===Engine.Chrome) Object.assign(launch,{channel:'chrome',args:['--disable-background-networking','--disable-component-update','--disable-sync','--no-first-run','--no-default-browser-check']});
    if(process.env.PLAYWRIGHT_EXECUTABLE_PATH) launch.executablePath=process.env.PLAYWRIGHT_EXECUTABLE_PATH;
    browser=await type.launch(launch);report.browser=browser.version();
    await exercise(browser,Transport.File,origin);await browser.close();browser=null;
    browser=await type.launch({...launch,ignoreDefaultArgs:['--disable-back-forward-cache']});
    await exercise(browser,Transport.Cache,origin);
    if(engine===Engine.Chrome) check('genuine cache return observed',()=>assert.ok(report.cachedReturns>0));
    else if(!report.cachedReturns) report.cacheLimit='WebKit did not produce pageshow.persisted=true; only fresh returns were verified.';
    check('no page errors',()=>assert.deepEqual(report.errors,[]));
    check('no external requests',()=>assert.deepEqual(report.externalRequests,[]));
  } catch(error) {report.failures.push({name:'harness',error:error.stack});}
  finally {
    if(browser)await browser.close();await new Promise(resolve=>server.close(resolve));
    fs.writeFileSync(path.join(output,'results.json'),JSON.stringify(report,null,2)+'\n');
  }
  console.log(JSON.stringify({engine,scenarios:report.scenarios.length,cachedReturns:report.cachedReturns,failures:report.failures,cacheLimit:report.cacheLimit}));
  process.exitCode=report.failures.length?1:0;
})();
