// Offline browser exercise. Requires locally installed puppeteer-core and Chrome.
const assert = require('node:assert/strict');
const {spawn} = require('node:child_process');
const fs = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');
const net = require('node:net');
const {once} = require('node:events');
const puppeteer = require('puppeteer-core');

async function main() {
  const out = process.argv[2];
  if (out) await fs.mkdir(out,{recursive:true});
  const server = spawn(process.env.PYTHON || 'python3',['app.py','--port','0'], {
    cwd:__dirname, env:{...process.env,PYTHONPATH:path.resolve(__dirname,'../../python')},
    stdio:['ignore','pipe','inherit']
  });
  let browser, downloads;
  try {
    const [banner] = await Promise.race([once(server.stdout,'data'),
      once(server,'exit').then(([code]) => { throw new Error('Instrument server exited before startup: ' + code); })]);
    const url = banner.toString().match(/http:\/\/127\.0\.0\.1:\d+/)[0];
    const endpoint = new URL(url);
    const idle = net.createConnection(Number(endpoint.port), endpoint.hostname);
    try {
      await once(idle, 'connect');
      const view = await fetch(url + '/view', {signal: AbortSignal.timeout(5000)});
      assert.equal(view.status, 200);
      await view.json();
    } finally {
      idle.destroy();
    }
    browser = await puppeteer.launch({executablePath:process.env.CHROME, channel:process.env.CHROME?undefined:'chrome',
      args:['--disable-background-networking','--disable-component-update']});
    const downloadSession = await browser.target().createCDPSession();
    downloads = await fs.mkdtemp(path.join(os.tmpdir(),'pulse-recording-'));
    const page = await browser.newPage();
    const errors=[];
    page.on('pageerror', e=>errors.push(e.message));
    await page.setViewport({width:1160,height:890});
    await page.goto(url,{waitUntil:'networkidle0'});
    const text = selector=>page.$eval(selector,e=>e.textContent);
    const snapshot = async name=>{if(out) await page.screenshot({path:path.join(out,name+'.png')})};
    async function command(trigger,expected,ok=true){
      const done = page.waitForResponse(r=>r.url()===url+'/view');
      await trigger();
      await done;
      await page.waitForFunction(()=>!busy);
      assert.ok((await text('#status')).includes(expected),await text('#status')+'; expected '+expected);
      assert.equal(await page.$eval('#status',e=>e.classList.contains('error')),!ok);
    }
    const click=(action,msg,ok)=>command(()=>page.click('[data-action='+action+']'),msg,ok);
    const key=(k,msg)=>command(()=>page.keyboard.press(k),msg);
    const read=async(route)=> (await fetch(url+route)).json();
    const script=async(action)=>fetch(url+'/script',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify({action,alpha:.25,rate:44100})});
    async function downloadRecording(stage) {
      const downloadPath = path.join(downloads,stage);
      await fs.mkdir(downloadPath);
      await downloadSession.send('Browser.setDownloadBehavior', {
        behavior:'allow', downloadPath, eventsEnabled:true,
      });
      await page.focus('#tick');
      await page.keyboard.press('Tab');
      assert.equal(await page.evaluate(()=>document.activeElement.id),'save',`${stage} save link focus`);
      let settle;
      const completed = new Promise(resolve=>{settle=resolve});
      const onProgress = ({state})=>{if (state !== 'inProgress') settle(state)};
      downloadSession.on('Browser.downloadProgress',onProgress);
      const timeout = setTimeout(()=>settle('timed out'),5000);
      try {
        await page.keyboard.press('Enter');
        assert.equal(await completed,'completed',`${stage} download completion`);
      } finally {
        clearTimeout(timeout);
        downloadSession.off('Browser.downloadProgress',onProgress);
      }
      const files = await fs.readdir(downloadPath);
      assert.deepEqual(files,['pulse-recording.json'],`${stage} download filename`);
      const contents = await fs.readFile(path.join(downloadPath,files[0]));
      const response = await fetch(url+'/recording.json',{signal:AbortSignal.timeout(5000)});
      assert.equal(response.status,200);
      const endpoint = Buffer.from(await response.arrayBuffer());
      assert.ok(contents.equals(endpoint),`${stage} download bytes differ from /recording.json`);
      return contents;
    }
    await snapshot('01-empty');
    // Construct all edges using standard focus traversal, native selects and Enter.
    await page.keyboard.press('Tab');
    for(const [from,to] of [['WAV source','Low-pass'],['Low-pass','Block RMS'],
        ['Block RMS','Trace'],['Block RMS','Recorder']]){
      for(const name of [from,to]){
        await page.keyboard.press(name[0].toLowerCase());
        await page.keyboard.press('Tab');
      }
      await key('Enter','Connected '+from+' to '+to);
      await page.keyboard.down('Shift');
      for(let i=0;i<2;i++) await page.keyboard.press('Tab');
      await page.keyboard.up('Shift');
    }
    const wires=(await read('/view')).wires;
    await click('record','Recorded 32 blocks');
    const savedFile=await downloadRecording('recorded');
    const saved=JSON.parse(savedFile.toString('utf8'));
    assert.equal(saved.alpha,.25);
    assert.equal(saved.rows.length,32);
    assert.deepEqual(saved.wires,wires);
    assert.ok(Math.abs(saved.rows[1].filter_memory+0.00499935608684285)<1e-12);
    await page.select('#probe','Low-pass');
    await page.focus('#tick');
    await page.keyboard.press('End');
    assert.match(await text('#probeText'),/block 31.*23.220 ms.*filter_memory/);
    await snapshot('02-recorded');
    await click('preview','Preview complete');
    const clicked=(await read('/view')).rows;
    await key('p','Preview complete');
    assert.deepEqual((await read('/view')).rows,clicked);
    assert.equal((await script('preview')).status,200);
    assert.deepEqual((await read('/view')).rows,clicked);
    assert.equal((await script('record')).status,400);
    await page.$eval('#alpha',e=>e.value=.04);
    await key('p','Preview complete');
    assert.equal(await page.$$eval('#trace polyline',p=>p.length),2);
    assert.notDeepEqual((await read('/view')).rows,saved.rows);
    await snapshot('03-preview');
    // A trusted touch may start before the first view and click the newly
    // rendered Record on release. Delay that view without replacing its data.
    const record='[data-action=record]';
    const point=await page.$eval(record,b=>{
      const r=b.getBoundingClientRect();
      return {x:r.x+r.width/2,y:r.y+r.height/2};
    });
    const previewRows=(await read('/view')).rows;
    const touch=await page.createCDPSession();
    await touch.send('Emulation.setTouchEmulationEnabled',{enabled:true});
    await page.setRequestInterception(true);
    let held;
    const posts=[];
    const intercept=req=>{
      if(req.url()===url+'/panel')posts.push(req.postData());
      if(req.url()===url+'/view'&&!held)held=req;
      else req.continue();
    };
    page.on('request',intercept);
    const pending=page.waitForRequest(url+'/view');
    await page.reload({waitUntil:'domcontentloaded'});
    await pending;
    await touch.send('Input.dispatchTouchEvent',{type:'touchStart',touchPoints:[point]});
    await held.continue();
    await page.waitForFunction(()=>!busy);
    await touch.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
    await page.waitForNetworkIdle();
    assert.equal(posts.length,0,'touch begun during startup submitted a panel action');
    assert.deepEqual(await read('/recording.json'),saved);
    assert.equal((await read('/view')).preview,true);
    await command(()=>page.tap(record),'Recorded 32 blocks');
    assert.equal(posts.length,1);
    assert.deepEqual((await read('/recording.json')).rows,previewRows);
    page.off('request',intercept);
    await page.setRequestInterception(false);
    await touch.send('Emulation.setTouchEmulationEnabled',{enabled:false});
    await touch.detach();
    await click('undo','Restored previous recording');
    assert.deepEqual(await read('/recording.json'),saved);
    await page.$eval('#alpha',e=>e.value=.04);
    // WebKit synthesizes a mouse click with a new ID after a touch.
    await command(()=>page.$eval('[data-action=preview] kbd',target=>{
      const touch={bubbles:true,isPrimary:true,pointerType:'touch',pointerId:0};
      target.dispatchEvent(new PointerEvent('pointerdown',touch));
      target.dispatchEvent(new PointerEvent('pointerup',touch));
      target.dispatchEvent(new PointerEvent('click',{bubbles:true,detail:1,pointerType:'mouse',pointerId:1}));
    }),'Preview complete');
    await key('Escape','Preview cancelled');
    assert.equal(await page.$eval('#alpha',e=>e.value),'0.25');
    assert.deepEqual((await read('/view')).rows,saved.rows);
    await page.select('#rate','22050');
    await click('record','Rate mismatch',false);
    await snapshot('04-rate');
    await page.select('#rate','44100');
    await page.select('#src','WAV source');
    await page.select('#dst','Recorder');
    await click('wire','Invalid wire',false);
    assert.deepEqual((await read('/view')).wires,wires);
    await snapshot('05-invalid');
    await page.click('#fault');
    await click('record','failed at block 7',false);
    assert.deepEqual(await read('/recording.json'),saved);
    await snapshot('06-failed');
    await page.click('#fault');
    await page.$eval('#alpha',e=>e.value=.04);
    await click('record','Recorded 32 blocks');
    await snapshot('07-recovered');
    const edited=JSON.parse((await downloadRecording('edited')).toString('utf8'));
    assert.equal(edited.alpha,.04);
    assert.notDeepEqual(edited.rows,saved.rows);
    await click('undo','Restored previous recording');
    assert.ok((await downloadRecording('undone')).equals(savedFile),'undo did not restore the original file');
    await page.reload({waitUntil:'networkidle0'});
    assert.ok((await downloadRecording('reloaded')).equals(savedFile),'reload did not preserve the original file');
    assert.equal(await page.$$eval('#trace polyline',p=>p.length),1);
    await page.setViewport({width:390,height:844});
    assert.ok(await page.evaluate(()=>document.body.scrollWidth<=innerWidth));
    await page.select('#src','WAV source');
    await page.select('#dst','Block RMS');
    await click('wire','Connected WAV source to Block RMS');
    await click('preview','Preview complete');
    assert.notDeepEqual((await read('/view')).rows,saved.rows);
    await click('patch','Connected the five-node pipeline');
    assert.deepEqual((await read('/view')).wires,wires);
    assert.deepEqual(errors,[]);
    // Bounded recorded mono PCM sources use the same completed-run consumer.
    function wavFixture(blocks, extraSamples = 0) {
      const samples = Array.from({length: blocks * 32 + extraSamples}, (_, i) => ((i * 7919) % 60001) - 30000);
      const wav = Buffer.alloc(44 + samples.length * 2);
      wav.write('RIFF', 0); wav.writeUInt32LE(wav.length - 8, 4); wav.write('WAVEfmt ', 8);
      wav.writeUInt32LE(16, 16); wav.writeUInt16LE(1, 20); wav.writeUInt16LE(1, 22);
      wav.writeUInt32LE(44100, 24); wav.writeUInt32LE(88200, 28);
      wav.writeUInt16LE(2, 32); wav.writeUInt16LE(16, 34); wav.write('data', 36);
      wav.writeUInt32LE(samples.length * 2, 40);
      samples.forEach((n, i) => wav.writeInt16LE(n, 44 + i * 2));
      return {wav, samples};
    }
    const upload = wav => fetch(url + '/source.wav', {method: 'POST', headers: {'Content-Type': 'audio/wav'}, body: wav});
    const api = async (action, args = {}) => {
      const response = await fetch(url + '/panel', {method: 'POST', headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({action, alpha: .25, rate: 44100, ...args})});
      assert.equal(response.status, 200, await response.text());
    };
    let lastRows;
    for (const blocks of [1, 7, 32, 65]) {
      const {wav, samples} = wavFixture(blocks);
      const preceding = await read('/recording.json');
      assert.equal((await upload(wav)).status, 200);
      assert.deepEqual(await read('/recording.json'), preceding, 'source load changed completed recording');
      await api('preview');
      const rows = (await read('/view')).rows;
      assert.equal(rows.length, blocks);
      // Independent continuous reference, with no resets at block boundaries.
      let memory = 0, sum = 0;
      for (let i = 0; i < samples.length; i++) {
        const sample = samples[i] / 32768;
        memory += .25 * (sample - memory); sum += memory * memory;
        if ((i + 1) % 32 === 0) {
          const row = rows[(i + 1) / 32 - 1];
          assert.equal(row.source_last, sample);
          assert.ok(Math.abs(row.filter_memory - memory) < 1e-14);
          assert.ok(Math.abs(row.rms - Math.sqrt(sum / 32)) < 1e-14);
          assert.equal(row.end_ms, 1000 * (i + 1) / 44100);
          sum = 0;
        }
      }
      await page.evaluate(() => refresh());
      assert.equal(await page.$eval('#tick', e => Number(e.max)), blocks - 1);
      await page.focus('#tick'); await page.keyboard.press('End');
      assert.ok((await text('#probeText')).includes('block ' + (blocks - 1)));
      await api('record');
      const run = await read('/recording.json');
      assert.equal(run.source, 'recorded.wav'); assert.equal(run.rate_hz, 44100);
      assert.equal(run.block_samples, 32); assert.deepEqual(run.rows, rows);
      lastRows = rows;
    }
    const good = wavFixture(65).wav;
    const stereo = Buffer.from(good); stereo.writeUInt16LE(2, 22);
    const wrongRate = Buffer.from(good); wrongRate.writeUInt32LE(22050, 24);
    const hugeChunk = Buffer.from(good); hugeChunk.writeUInt32LE(0x7ffffffe, 40);
    const partialSample = Buffer.concat([good, Buffer.from([0, 0])]);
    partialSample.writeUInt32LE(partialSample.length - 8, 4); partialSample.writeUInt32LE(good.length - 44 + 1, 40);
    const duplicates = Buffer.concat([good, good.subarray(36)]); duplicates.writeUInt32LE(duplicates.length - 8, 4);
    const invalidFormats = [[34, 12], [34, 15], [32, 1], [28, 44100]].map(([offset, value]) => {
      const wav = Buffer.from(good);
      if (offset === 28) wav.writeUInt32LE(value, offset); else wav.writeUInt16LE(value, offset);
      return wav;
    });
    const preceding = await read('/recording.json');
    for (const invalid of [...invalidFormats, good.subarray(0, good.length - 1), stereo, wrongRate, hugeChunk,
        partialSample, duplicates, wavFixture(1, 1).wav, wavFixture(0).wav, wavFixture(4097).wav]) {
      assert.ok([400, 413].includes((await upload(invalid)).status));
      assert.deepEqual(await read('/recording.json'), preceding, 'invalid source replaced recording');
    }
    const oversized = await new Promise((resolve, reject) => {
      const request = require('node:http').request(url + '/source.wav', {method: 'POST',
        headers: {'Content-Type': 'audio/wav', 'Content-Length': 1024 * 1024 + 1}}, response => {
          response.resume(); resolve(response.statusCode);
        });
      request.on('error', reject); request.end();
    });
    assert.equal(oversized, 413, 'oversized declaration must be rejected before reading the body');
    assert.deepEqual(await read('/recording.json'), preceding);
    await api('preview');
    assert.deepEqual((await read('/view')).rows, lastRows, 'invalid source replaced previous source');
    const failed = await fetch(url + '/panel', {method: 'POST', headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({action: 'record', alpha: .25, rate: 44100, fault: true})});
    assert.equal(failed.status, 400); assert.deepEqual(await read('/recording.json'), preceding);
    await api('undo');
    const undoneSource = await read('/recording.json');
    assert.equal(undoneSource.rows.length, 32);
    await api('preview');
    assert.deepEqual((await read('/view')).rows, undoneSource.rows, 'undo did not restore the recorded source');
    assert.deepEqual(errors, []);
    console.log('PASS: recorded PCM counts 1/7/32/65, continuous filter/RMS, sample clock, imported-source scrub, bounded and atomic input failures.');
    console.log('PASS: keyboard patch and downloads, probe, caller equivalence and policy, preview/cancel, atomic failures, retry, undo/reload, alternate wire, mobile width.',await browser.version());
  } finally {
    try {
      if (browser) await browser.close();
    } finally {
      server.kill();
      if (downloads) await fs.rm(downloads,{recursive:true,force:true});
    }
  }
}
main().catch(e=>{console.error(e);process.exitCode=1});
