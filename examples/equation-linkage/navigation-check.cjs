// History restoration replay with a synthetic projection; no product build.
// NODE_PATH may point to an existing Playwright installation.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const {chromium, webkit} = require('playwright');

const [destination, ...requestedEngines] = process.argv.slice(2);
if (!destination) throw new Error('usage: navigation-check.cjs OUTPUT_DIRECTORY [chrome|chrome-no-cache|webkit ...]');
const output = path.resolve(destination);
fs.mkdirSync(output, {recursive: true});
const supported = ['chrome', 'chrome-no-cache', 'webkit'];
for (const engine of requestedEngines) assert.ok(supported.includes(engine), 'unsupported engine ' + engine);
const engines = requestedEngines.length ? requestedEngines : supported;
const initial = 'L = 100.00 mm\nθ = 30.0 deg\nx = L * cos(θ)\ny = L * sin(θ)\n';
const equations = (length, angle) => initial.replace('100.00', length).replace('30.0', angle);
const projection = {
  origin: [35, 320], maximum: [355, 30],
  trace: Array.from({length: 91}, (_, angle) => [
    35 + 320 * Math.cos(angle * Math.PI / 180),
    320 - 290 * Math.sin(angle * Math.PI / 180),
  ]),
};
const read = file => fs.readFileSync(path.join(__dirname, file), 'utf8');
// The probe observes the real model without changing application behavior.
const probe = `
window.__navigationModel = () => ({
  source: model.source, draft: model.draft, display: model.display,
  parsed: model.parsed, dirty: model.dirty, past: [...model.past],
  future: [...model.future], mode,
});`;
const lifecycle = `<script>
window.__navigationInstance = Math.random();
window.__navigationEvents = [];
for (const type of ['pageshow', 'pagehide']) addEventListener(type, event =>
  __navigationEvents.push({type, persisted: event.persisted}));
</script>`;
const html = read('editor.html')
  .replace('/* PROJECTION */null', JSON.stringify(projection))
  .replace('/* APP */', () => read('model.mjs') + '\n' + read('app.mjs').replace(/^import .*\n/m, '') + probe)
  .replace('<main>', lifecycle + '<main>');
const results = [];
let checks = 0;
const equal = (actual, expected, message) => {
  assert.deepEqual(actual, expected, message);
  checks++;
};
async function snapshot(page, label) {
  return page.evaluate(label => {
    const element = id => document.getElementById(id);
    return {
      label, instance: window.__navigationInstance,
      events: window.__navigationEvents, model: window.__navigationModel(),
      controls: Object.fromEntries(['equation-text', 'layout-length', 'layout-angle', 'pose']
        .map(id => [id, element(id)?.value])),
      disabled: Object.fromEntries(['apply', 'cancel', 'undo', 'redo', 'pose']
        .map(id => [id, element(id).disabled])),
      coordinates: element('coordinates').textContent,
      tip: ['cx', 'cy'].map(key => element('tip').getAttribute(key)),
      ariaAngle: element('mechanism').getAttribute('aria-valuenow'),
      phase: element('phase').textContent, diagnostic: element('diagnostic').textContent,
    };
  }, label);
}
function consistent(state) {
  const {model, controls, disabled, label} = state;
  const shown = model.display, radians = shown.angle * Math.PI / 180;
  equal(controls['equation-text'], model.draft, label + ': exact text matches model');
  equal(Number(controls.pose), shown.angle, label + ': slider matches model angle');
  equal(Number(state.ariaAngle), shown.angle, label + ': arm ARIA matches model');
  const tip = [35 + shown.length * Math.cos(radians) / 140 * 320,
    320 - shown.length * Math.sin(radians) / 140 * 290];
  state.tip.forEach((value, index) => {
    assert.ok(Math.abs(Number(value) - tip[index]) < 1e-9, label + ': SVG tip matches model');
    checks++;
  });
  equal(state.coordinates, `L ${shown.length} mm · θ ${shown.angle}° · x ${(shown.length * Math.cos(radians)).toFixed(3)} mm · y ${(shown.length * Math.sin(radians)).toFixed(3)} mm`, label + ': coordinates match model');
  equal(disabled.apply, !model.dirty || model.parsed.kind !== 'ready', label + ': Apply availability');
  equal(disabled.cancel, !model.dirty, label + ': Cancel availability');
  equal(disabled.undo, model.past.length === 0, label + ': Undo availability');
  equal(disabled.redo, model.future.length === 0, label + ': Redo availability');
  if (model.mode === 'layout' && model.parsed.kind === 'ready') {
    for (const field of ['length', 'angle'])
      equal(controls['layout-' + field], model.parsed.leaves[field].raw, label + ': visible layout ' + field);
  }
}

async function run() {
  const server = http.createServer((request, response) => {
    response.setHeader('Content-Type', 'text/html; charset=utf-8');
    response.end(request.url.startsWith('/away') ? '<html><title>Away</title><p>Away</p></html>' : html);
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  try {
    for (const engine of engines) {
      const browser = engine.startsWith('chrome')
        ? await chromium.launch({channel: 'chrome', headless: true,
          ignoreDefaultArgs: engine === 'chrome' ? ['--disable-back-forward-cache'] : []})
        : await webkit.launch({headless: true,
          ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? {executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH} : {})});
      try {
        const context = await browser.newContext({viewport: {width: 1280, height: 900}});
        const page = await context.newPage();
        page.setDefaultTimeout(5000);
        const errors = [], requests = [];
        page.on('pageerror', error => errors.push(error.message));
        page.on('request', request => requests.push(request.url()));
        for (const draft of ['valid', 'invalid', 'layout-invalid', 'pose-preview']) {
          for (const navigation of ['reload', 'back']) {
            await page.goto(base + '/linkage?' + draft + navigation);
            await page.waitForFunction(() => window.__navigationModel);
            await page.locator('#show-text').click();
            await page.locator('#equation-text').fill(equations('120.50', '45.0'));
            await page.locator('#apply').click();
            if (draft === 'valid') await page.locator('#equation-text').fill(equations('130.50', '60.0'));
            if (draft === 'invalid') await page.locator('#equation-text').fill('L = banana\nθ = 88\n');
            if (draft === 'layout-invalid') {
              await page.locator('#show-layout').click();
              await page.locator('#layout-length').fill('');
            }
            if (draft === 'pose-preview') {
              await page.locator('#mechanism').focus();
              await page.keyboard.press('ArrowUp');
            }
            await page.locator('h1').click();
            const before = await snapshot(page, 'before');
            if (navigation === 'reload') await page.reload();
            else {
              await page.goto(base + '/away');
              // Cached returns do not produce another load event.
              await page.goBack({waitUntil: 'commit'});
            }
            await page.waitForFunction(() => window.__navigationModel);
            // Allow browser persisted-form restoration to complete.
            await page.waitForTimeout(100);
            const after = await snapshot(page, 'after');
            const cached = before.instance === after.instance;
            const result = {engine, browser: browser.version(), draft, navigation, cached, before, after};
            results.push(result);
            fs.writeFileSync(path.join(output, 'last-navigation.json'), JSON.stringify(result, null, 2));
            await page.screenshot({path: path.join(output, engine + '-' + draft + '-' + navigation + '.png'), fullPage: true});
            consistent(before); consistent(after);
            equal(after.model.source, cached ? before.model.source : initial, 'retained/fresh applied source');
            equal(after.model.draft, cached ? before.model.draft : initial, 'retained/fresh draft');
            equal(after.model.past, cached ? before.model.past : [], 'retained/fresh session history');
            if (engine === 'chrome' && navigation === 'back') {
              assert.ok(after.events.some(event => event.type === 'pageshow' && event.persisted), 'genuine Chrome cached return');
              checks++;
            }
            // Continue directly from retained drafts, including the invalid leaf.
            if (cached && draft === 'layout-invalid') await page.locator('#layout-length').fill('110.25');
            else if (cached && draft === 'pose-preview') {
              await page.locator('#mechanism').focus(); await page.keyboard.press('ArrowUp');
            } else if (!(cached && draft === 'valid')) {
              await page.locator('#show-text').click();
              await page.locator('#equation-text').fill(equations('110.25', '70.0'));
            }
            await page.locator('#apply').click();
            result.applied = await snapshot(page, 'next-apply'); consistent(result.applied);
            await page.locator('#undo').click();
            result.undo = await snapshot(page, 'next-undo'); consistent(result.undo);
            equal(result.undo.model.source, after.model.source, 'Undo restores pre-edit applied source');
            await page.locator('#show-layout').click();
            await page.locator('#layout-length').fill('125.75');
            result.leafDraft = await snapshot(page, 'next-scalar-edit'); consistent(result.leafDraft);
            equal(result.leafDraft.model.display.angle, result.undo.model.display.angle, 'scalar edit retains restored angle');
            await page.locator('#apply').click();
            result.leafApplied = await snapshot(page, 'next-scalar-apply'); consistent(result.leafApplied);
            await page.locator('#undo').click();
            result.leafUndo = await snapshot(page, 'next-scalar-undo'); consistent(result.leafUndo);
            equal(result.leafUndo.model.source, result.undo.model.source, 'scalar Undo restores exact source');
            await page.locator('#redo').click();
            result.leafRedo = await snapshot(page, 'next-scalar-redo'); consistent(result.leafRedo);
            equal(result.leafRedo.model.source, result.leafApplied.model.source, 'scalar Redo restores exact source');
          }
        }
        equal(errors, [], 'no browser errors');
        assert.ok(requests.every(url => url.startsWith(base + '/')), 'only loopback document requests'); checks++;
        await context.close();
      } finally { await browser.close(); }
    }
  } finally {
    await new Promise(resolve => server.close(resolve));
    fs.writeFileSync(path.join(output, 'observations.json'), JSON.stringify({checks, results}, null, 2));
  }
  console.log(`PASS ${checks} assertions; ${results.length} navigation and next-action scenarios`);
  console.log(JSON.stringify(results.map(({engine, browser, draft, navigation, cached}) => ({engine, browser, draft, navigation, cached})), null, 2));
}
run().catch(error => { console.error(error); process.exitCode = 1; });
