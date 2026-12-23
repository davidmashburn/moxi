// Run the desk's actual Play handler with a native, speaker-free Web Audio graph.
const inputTrace = process.argv[2] === '--input-trace';
const {chromium} = inputTrace ? {} : require('playwright-core');
const assert = require('node:assert/strict');

const url = 'http://127.0.0.1:'+(process.env.PORT || 8182)+'/';
const Operation = Object.freeze({ACCENT:'accent', LENGTH:'length'});
const Route = Object.freeze({POINTER:'pointer', KEYBOARD:'keyboard'});
// Accent %, length %. Steps 1 and 3 have the same pitch in the CSV fixture.
const phrase = [[25,80],[50,40],[100,80],[0,100],[75,0],[100,1],[100,2],[75,100]];

async function perform(page, route) {
  const el = id => page.locator('#'+id);
  await page.goto(url);
  await page.getByText('Phrase controls · extract into your panel',{exact:true}).click();
  await el('extract-length').click();
  await el('mode-next').selectOption(Operation.ACCENT);
  await el('operation').selectOption(Operation.ACCENT);
  await el('mode-next').selectOption(Operation.LENGTH);
  await el('step-action').selectOption('keep');
  await el('save').click();
  await el('mode-length').waitFor();
  // Set identical slider inputs, then perform Apply and Next through each route.
  for (const value of phrase.flat()) {
    await el('input').fill(String(value));
    if (route === Route.KEYBOARD) {
      await el('pad').press('Space');
      await page.keyboard.press('ArrowRight');
    } else {
      await el('stamp').click();
      await el('next').click();
    }
  }
  for (const [i,[accent,length]] of phrase.entries())
    assert.match(await page.locator('.note').nth(i).getAttribute('aria-label'),
      new RegExp('accent '+accent+'%, length '+length+'%$'));
  if (route === Route.KEYBOARD) await el('listen').press('Enter');
  else await el('listen').click();
}

async function render(browser, rate, route) {
  const page = await browser.newPage();
  try {
    await page.addInitScript(rate => {
      window.AudioContext = class extends OfflineAudioContext {
        constructor() {
          super(1,Math.ceil(2.05*rate),rate);
          window.offline = this;
        }
        // Offline audio starts only when startRendering is called.
        async resume() {}
      };
    },rate);
    await perform(page,route);
    return await page.evaluate(async () => {
      const buffer = await window.offline.startRendering();
      const pcm = buffer.getChannelData(0), rate = buffer.sampleRate;
      if (!pcm.every(Number.isFinite)) throw new Error('Invalid PCM');
      const start = Math.round(rate*0.02), step = rate/4;
      const notes = Array.from({length:8},(_,i) => {
        const samples = pcm.subarray(start+i*step,start+(i+1)*step);
        const peak = samples.reduce((p,x) => Math.max(p,Math.abs(x)),0);
        const first = samples.findIndex(x => x !== 0);
        const end = samples.findLastIndex(x => x !== 0)+1;
        return {peak,first,end,last:Math.abs(samples[end-1] ?? 0)};
      });
      const digest = await crypto.subtle.digest('SHA-256',pcm);
      return {rate,notes,hash:new Uint8Array(digest).toHex(),
        silentEdges:pcm.subarray(0,start).every(x => x === 0) && pcm.subarray(start+8*step).every(x => x === 0)};
    });
  } finally { await page.close(); }
}

async function check() {
  const browser = await chromium.launch({channel:'chrome',args:['--mute-audio']});
  try {
    console.log('Chrome '+browser.version());
    for (const rate of [44100,48000]) {
      const pointer = await render(browser,rate,Route.POINTER);
      const keyboard = await render(browser,rate,Route.KEYBOARD);
      assert.deepEqual(keyboard,pointer,'Keyboard and pointer PCM must match');
      console.log(JSON.stringify(pointer));
      assert.equal(pointer.rate,rate);
      assert.ok(pointer.silentEdges);
      for (const [i,[accent,length]] of phrase.entries()) {
        const {peak,first,end,last} = pointer.notes[i];
        if (!accent || !length) {
          assert.equal(peak,0);
          continue;
        }
        assert.ok(first >= 0 && first <= 2,'Late onset at step '+(i+1));
        assert.ok(Math.abs(end-rate*length/400) <= 1,'Wrong duration at step '+(i+1));
        const gain = accent*0.0015;
        // At 2.5 ms the lowest short note spans less than one sine cycle.
        // Its crest can fall well before the envelope peak.
        assert.ok(peak <= gain+1e-6 && peak >= gain*(length < 3 ? 0.6 : 0.98),'Wrong peak at step '+(i+1));
        assert.ok(last < gain*0.03,'Abrupt cutoff at step '+(i+1));
      }
    }
    console.log('PASS — offline phrase PCM, both performance routes and sample rates');
  } finally { await browser.close(); }
}
if (inputTrace) require('./performance-trace-check.cjs');
else check().catch(error => { console.error(error); process.exitCode = 1; });
