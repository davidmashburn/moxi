"""Exercise episode replacement and recovery with Playwright and local Chrome."""
import json
import threading
from http.server import ThreadingHTTPServer

from playwright.sync_api import expect, sync_playwright

from app import Handler


def check_browser(page, url):
    status = page.locator("#status")
    panel = page.locator("#panel")
    cursor = page.locator("#cursor")

    def reopen(body):
        page.locator("#file").set_input_files(
            {"name": "stored.json", "mimeType": "application/json", "buffer": body}
        )

    def download():
        with page.expect_download() as event:
            page.locator("#save").click()
        return event.value.path().read_bytes()

    page.goto(url)
    reopen(b"{}")
    expect(status).to_contain_text("Episode rejected")
    expect(panel).to_be_hidden()
    page.locator("#capture").click()
    expect(status).to_contain_text("Captured")
    expect(page.locator("#result")).to_contain_text("returned 84")
    stored = json.loads(download())
    stored["samples"] = [[12, 99], [14, 1]]
    del stored["result"]
    stored["run"] = 9007199254740993
    stored["note"] = ""
    stored["note"] = "x" * (8192 - len(json.dumps(stored).encode()))
    raw = json.dumps(stored).encode()
    assert len(raw) == 8192

    pending = []
    page.route("**/open", pending.append, times=1)
    with page.expect_request("**/open"):
        reopen(raw)
    expect(panel).to_be_hidden()
    expect(page.locator("#capture")).to_be_disabled()
    route = pending.pop()
    route.fulfill(response=route.fetch())
    expect(status).to_contain_text("Reopened")
    expect(page.locator("#reading")).to_have_text("Tick 12 · reading 99")
    expect(page.locator("#result")).to_contain_text("has no recorded result")
    expect(page.locator("#limit")).to_contain_text("Missing ticks inside the window: 13, 15")
    cursor.press("ArrowRight")
    # Save retains the original bytes, including any shadowed metadata.
    for value in (b"1e999", b'NaN,"run":1', b'Infinity,"run":1', b'-1e999,"run":1'):
        with page.expect_response("**/open") as rejected:
            reopen(raw.replace(b"9007199254740993", value))
        assert rejected.value.status == 400
        expect(status).to_contain_text("previous episode")
        expect(panel).to_be_visible()
        expect(page.locator("#reading")).to_have_text("Tick 14 · reading 1")
    saved = download()
    assert saved == raw
    page.reload()
    reopen(saved)
    expect(status).to_contain_text("Reopened")
    expect(page.locator("#reading")).to_have_text("Tick 12 · reading 99")


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, sync_playwright() as pw:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        browser = pw.chromium.launch(channel="chrome")
        try:
            check_browser(browser.new_page(), f"http://127.0.0.1:{server.server_port}/")
        finally:
            browser.close()
            server.shutdown()
            thread.join()
