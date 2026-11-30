// From the repository root, run with an installed Playwright and the web-build toolchain.
import assert from "node:assert/strict";
import {spawn} from "node:child_process";
import {once} from "node:events";
import {mkdtemp, readFile, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import path from "node:path";
import {createInterface} from "node:readline";

const {chromium} = await import(process.env.MOXI_PLAYWRIGHT_MODULE || "playwright");
const browser = await chromium.launch({executablePath: process.env.MOXI_CHROME, headless: true});
const source = await readFile("examples/web-starter/app.mojo", "utf8");
const template = await readFile("native/hosts/web-page/index.html", "utf8");
const changed = source.replace('"Count: "', '"Total: "');
const modes = Object.freeze({live: "live", hot: "hot"});

async function exercise(mode) {
  const app = await mkdtemp(path.join(tmpdir(), "moxi-reload-"));
  const edit = code => writeFile(path.join(app, "app.mojo"), code);
  await edit(source);
  const server = spawn("pixi", ["run", "web-" + mode + "-reload", app, "--port", "0"], {
    detached: true, stdio: ["ignore", "pipe", "inherit"],
  });
  const exit = once(server, "exit");
  const lines = createInterface({input: server.stdout});
  const url = new Promise((resolve, reject) => {
    lines.on("line", line => {
      const address = line.match(/http:\/\/127\.0\.0\.1:\d+\//);
      if (address) resolve(address[0]);
    });
    server.once("exit", () => reject(new Error("Server exited before startup")));
  });
  const page = await browser.newPage();
  page.setDefaultTimeout(45000);
  const button = text => page.getByRole("button", {name: text, exact: true});
  try {
    const address = await url;
    await page.goto(address);
    await button("Count: 0").click();
    await page.evaluate(() => { window.originalButton = document.activeElement; });
    const failure = new Promise(resolve => {
      const listener = line => {
        if (line.includes("Build failed.")) { lines.off("line", listener); resolve(); }
      };
      lines.on("line", listener);
    });
    await edit(source + "\ninvalid Mojo syntax!\n");
    await Promise.race([failure, exit.then(() => { throw new Error("Server exited during build"); }),
      new Promise((_, reject) => setTimeout(() => reject(new Error("Expected failed build")), 45000).unref())]);
    await button("Count: 1").click();
    const hot = mode === modes.hot;
    if (hot) {
      await page.route("**/page.wasm", route => route.abort(), {times: 1});
    }
    await edit(changed);
    await button(hot ? "Total: 2" : "Total: 0").waitFor();
    assert.equal(await page.evaluate(() => window.originalButton === document.activeElement), hot);
    const stale = await page.request.get(new URL("page.wasm", address).href, {
      headers: {"If-Match": '"stale-build"'},
    });
    assert.equal(stale.status(), 412);
    if (hot) {
      const refusal = page.waitForEvent("console", msg => msg.text().includes("could not restore"));
      await edit(changed.replace("self.count = Int(state)", "if state == \"2\":\n                return False\n            self.count = Int(state)"));
      await refusal;
      await button("Total: 2").click();
      await edit(changed.replace('"Total: "', '"Fixed: "'));
      await button("Fixed: 3").waitFor();
      await writeFile(path.join(app, "page.html"), template.replace("Moxi app", "Custom shell"));
      await button("Fixed: 0").waitFor();
      assert.equal(await page.title(), "Custom shell");

      // A Page without state hooks still swaps modules in the same document.
      const plain = source.replace("from moxi.web_reload import WebReloadState\n", "")
        .replace("Component, WebReloadState", "Component")
        .replace(/    def save_reload_state[\s\S]*?(?=    def build)/, "");
      const missingHooks = page.waitForEvent("console", msg => msg.text().includes("could not restore"));
      await edit(plain);
      await missingHooks;
      await page.reload();
      await button("Count: 0").click();
      await page.evaluate(() => { window.originalButton = document.activeElement; });
      await edit(plain.replace('"Count: "', '"Fresh: "'));
      await button("Fresh: 0").waitFor();
      assert(await page.evaluate(() => window.originalButton === document.activeElement));
    }
    console.log(mode + " reload passed");
  } finally {
    await page.close();
    if (server.exitCode === null && !server.signalCode) process.kill(-server.pid, "SIGINT");
    await exit;
    await rm(app, {recursive: true, force: true});
  }
}

try {
  for (const mode of Object.values(modes)) await exercise(mode);
} finally {
  await browser.close();
}
