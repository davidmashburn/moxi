"""Exercise live copy scheduling and publication failures in a private browser profile."""
import argparse
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

from vector_workflows import FILES, PLAIN, SVG, paths


def exercise(page, args):
    page.add_init_script("""
        // Observe actual producer calls, accepted writes and transaction completion.
        const MORE = 1;
        const instantiate = WebAssembly.instantiate;
        let stats;
        WebAssembly.instantiate = async (module,imports) => {
            const write = imports?.env?.moxi_host_drawing_write;
            if (!write) return instantiate(module,imports);
            imports.env.moxi_host_drawing_write = (...args) => {
                const ok = write(...args);
                if (stats && ok) stats.records++;
                return ok;
            };
            const clock = imports.env.clock_gettime_nsec_np;
            let tick = null;
            imports.env.clock_gettime_nsec_np = (...args) => {
                if (tick === null) return clock(...args);
                tick += stats.calls ? 0n : 2000000n;
                return tick;
            };
            const instance = await instantiate(module,imports);
            const api = {...instance.exports};
            for (const name of ['moxi_app_drawing_copy','moxi_app_drawing_copy_slice']) {
                const copy = api[name];
                if (!copy) continue;
                api[name] = (context,first) => {
                    const start = performance.now();
                    if (first) stats = {name,start,calls:0,records:0,peak:0,frames:0};
                    const before = stats.records;
                    // End the first turn immediately after a validation-only
                    // step, then give the next turn a frozen clock.
                    if (window.inject === 'throw' && stats.calls < 2) tick = 0n;
                    const result = copy(context,first);
                    if (tick !== null) {
                        tick = null;
                        (window.probe ??= []).push([result,stats.records-before]);
                    }
                    stats.calls++;
                    stats.peak = Math.max(stats.peak,stats.records-before);
                    stats.producer = performance.now()-stats.start;
                    // Register before the host requests the next turn.
                    const turn = stats.calls, run = stats;
                    if (result === MORE) requestAnimationFrame(() => {
                        if (run.calls === turn) run.frames++;
                    });
                    return result;
                };
            }
            return {exports:api};
        };
        const add = IDBObjectStore.prototype.add;
        IDBObjectStore.prototype.add = function(value,key) {
            if (stats && this.name === 'names') {
                const run = stats;
                this.transaction.addEventListener('complete', () => {
                    run.published = performance.now()-run.start;
                    sessionStorage.copyStats = JSON.stringify(run);
                });
            }
            if (stats && this.name === 'records' && key[1] === 2 && window.inject) {
                const mode = window.inject;
                window.inject = null;
                if (mode === 'throw') throw Error('Injected copy failure');
                if (mode === 'duplicate') return add.call(this,value,[key[0],0]);
            }
            return add.call(this,value,key);
        };
    """)

    def button(label):
        return page.get_by_title(label, exact=True)

    def snapshot():
        return page.evaluate("""async () => {
            const key = 'moxi-vector-editor';
            const read = r => new Promise((resolve,reject) => {
                r.onsuccess = () => resolve(r.result);
                r.onerror = () => reject(r.error);
            });
            const db = await read(indexedDB.open(key));
            const tx = db.transaction(['names','records']);
            const names = read(tx.objectStore('names').getAllKeys());
            const count = read(tx.objectStore('records').count());
            db.close();
            return [sessionStorage[key],localStorage[key],await names,await count];
        }""")

    def export():
        button(FILES).click()
        with page.expect_download() as download:
            button(PLAIN).click()
        return download.value.path().read_bytes()

    def copy():
        button(FILES).click()
        button("Save a copy without history").click()

    page.goto(args.page.resolve().as_uri())
    total = 2049  # One more than a validation step can scan.
    art = SVG + b''.join(
        f'<path fill="#1C8875" d="M {20+10*(i%64)} {20+10*(i//64)} h 5 v 5 h -5 Z"/>'.encode()
        for i in range(total)) + b'</svg>'
    button(FILES).click()
    with page.expect_file_chooser() as chooser:
        button("Open SVG / PNG").click()
    with page.expect_navigation():
        chooser.value.set_files(dict(name="Grid.svg", mimeType="image/svg+xml", buffer=art))
    expect(button("Edit")).to_be_enabled()
    reference = export()
    assert len(paths(reference)) == total
    before = snapshot()
    for mode in ("throw", "duplicate"):
        page.evaluate("mode => { document.querySelector('#notice').hidden=true; window.inject=mode; }", mode)
        copy()
        expect(page.locator("#notice")).to_be_visible(timeout=60000)
        expect(page.locator("dialog")).to_be_hidden()
        assert page.evaluate("window.inject === null")
        if mode == "throw":
            assert page.evaluate("window.probe") == [[1, 0], [1, 32]]
        assert snapshot() == before
        assert export() == reference
    with page.expect_navigation(timeout=90000):
        copy()
    expect(button("Edit")).to_be_enabled()
    stats = page.evaluate("JSON.parse(sessionStorage.copyStats)")
    print("Copy", stats)
    assert stats["frames"] == stats["calls"] - 1
    assert stats["records"] == total + 2
    assert 1 < stats["calls"] < stats["records"] and 1 < stats["peak"] <= 32
    after = snapshot()
    assert after[0] == after[1] and after[0] != before[0]
    assert sorted(before[2] + [after[0]]) == after[2] and after[3] == before[3] + stats["records"]
    expect(button("Undo")).to_be_disabled()
    assert export() == reference
    page.reload()
    expect(button("Edit")).to_be_enabled()
    assert export() == reference and snapshot() == after
    print("Passed bounded copy, synchronous and asynchronous abort, retry and reopen")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", choices=("chrome", "chromium", "webkit"), default="chrome")
    parser.add_argument("--page", type=Path, default=Path("output/vector/web/index.html"))
    args = parser.parse_args()
    with sync_playwright() as pw:
        browser = (pw.chromium.launch(channel="chrome") if args.engine == "chrome"
                   else getattr(pw,args.engine).launch())
        print(args.engine,browser.version)
        exercise(browser.new_page(viewport=dict(width=1024,height=768)), args)
        browser.close()
