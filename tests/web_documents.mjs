// Run like web_reload.mjs. Each case uses a new, isolated browser profile.
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";

const {chromium} = await import(process.env.MOXI_PLAYWRIGHT_MODULE || "playwright");
const source = await readFile("native/hosts/web-canvas/documents.js", "utf8");
const browser = await chromium.launch({executablePath: process.env.MOXI_CHROME});
const origin = "https://documents.test/";
const key = "moxi-test";
const ready = 0, readOnly = -2;

async function fixture() {
  const page = await browser.newPage();
  await page.route(origin,route => route.fulfill({
    contentType: "text/html", body: '<dialog></dialog><input type="file">',
  }));
  await page.addInitScript({content: `
    const appName = "test", report = e => { throw Error(e); };
    ${source}
    window.start = async (restore,create) => {
      const host = window.host = await createDocuments({}, {range: () => new Uint8Array([80,75,0,255])}, {}, () => {});
      host.open_library(4096n, restore, create);
      let status;
      while ((status = host.recovery_next()) === -1)
        await new Promise(resolve => setTimeout(resolve, 5));
      return [status,host.recovery_admit(1,0)];
    };
    window.names = () => new Promise((resolve,reject) => {
      const open = indexedDB.open("${key}");
      open.onsuccess = () => {
        const req = open.result.transaction("names").objectStore("names").getAll();
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
      };
    });
  `});
  await page.goto(origin);
  return page;
}

try {
  for (const restore of [0,1]) for (const create of [0,1]) {
    const page = await fixture();
    const start = () => page.evaluate(flags => start(...flags), [restore,create]);
    assert.deepEqual(await start(),create ? [ready,1] : [readOnly,-4]);
    assert.deepEqual(await page.evaluate(() => names()),create ? ["Drawing 1"] : []);
    if (!create) await page.evaluate(() => start(0,1));
    await page.reload();
    assert.deepEqual(await start(),restore ? [ready,1] : [readOnly,-4]);
    assert.deepEqual(await page.evaluate(() => names()),["Drawing 1"]);
    if (!restore) {
      await page.evaluate(() => host.drawings(0));
      await Promise.all([page.waitForEvent("load"),page.getByText("Drawing 1").click()]);
      assert.deepEqual(await start(),[ready,1]);
      await page.reload();
      assert.deepEqual(await start(),[readOnly,-4]);
    }
    await page.context().close();
  }
  const page = await fixture();
  assert.deepEqual(await page.evaluate(() => Promise.all([start(1,1),start(1,1)])),
    [[ready,1],[ready,1]]);
  assert.deepEqual(await page.evaluate(() => names()),["Drawing 1"]);
  await page.evaluate(k => { sessionStorage[k] = "gone"; },key);
  await page.reload();
  assert.deepEqual(await page.evaluate(() => start(1,0)),[ready,1]);
  assert.equal(await page.evaluate(k => sessionStorage[k],key),"default");
  for (const editable of [0,1]) {
    const download = page.waitForEvent("download");
    await page.evaluate(flag => { host.svg_begin(flag); host.svg_finish(2); host.ack_file_export(); },editable);
    assert.equal((await download).suggestedFilename(),editable ? "Drawing.ink.svg" : "Drawing.svg");
  }
  const download = page.waitForEvent("download");
  assert.deepEqual(await page.evaluate(() => {
    const results = [host.document_begin(99), host.document_begin(2), host.svg_begin(0)];
    host.svg_finish(3);
    host.ack_file_export();
    results.push(host.document_begin(2));
    host.svg_write(0,0,4);
    host.svg_finish(2);
    return results;
  }),[0,1,0,1]);
  const file = await download;
  assert.equal(file.suggestedFilename(),"Drawing.ora");
  assert.deepEqual([...await readFile(await file.path())],[80,75,0,255]);
  console.log("Web library flags, explicit selection, concurrent opens and SVG / ORA downloads passed");
} finally {
  await browser.close();
}
