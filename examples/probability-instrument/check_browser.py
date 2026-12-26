"""Exercise the running example with Chrome or WebKit. Run with PYTHONPATH=python."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from threading import Thread
from http.server import ThreadingHTTPServer
from playwright.sync_api import expect, sync_playwright
from instrument import Handler, INITIAL, chart, reachability, redistribute


def expect_plot(page, values):
    # Use the stack boundary, since even a zero-height mark gets a 1px hit area.
    masses = page.locator("#chart svg").evaluate("""svg => {
        const axis = svg.querySelectorAll('line')[1];
        const {y: top, height} = axis.getBBox();
        return [...svg.querySelectorAll('rect[data-mark]')].filter((_, i) => i % 2 === 0)
            .map(bar => (top + height - bar.y.baseVal.value) / height);
    }""")
    assert len(masses) == 3
    assert all(abs(m - float(v)) < 1e-6 for m, v in zip(masses, values)), (masses, values)


def keyboard_recovery(page, browser):
    # macOS WebKit uses Option-Tab to include buttons in keyboard navigation.
    tab = "Alt+Tab" if browser == "webkit" and sys.platform == "darwin" else "Tab"
    key = page.keyboard
    target, apply = page.locator("#target"), page.locator("#apply")
    saved, draft = page.locator("#saved td"), page.locator("#draft td")
    committed = ["0.2", "0.4", "0.4", "1.2"]

    def edit(value):
        expect(target).to_be_focused()
        expect(target).to_be_in_viewport(ratio=1)
        key.press("ControlOrMeta+a")
        key.type(value)

    for _ in range(3):
        key.press(tab)
    edit(".4")
    expect(draft).to_have_text(committed)
    key.press(tab)
    expect(apply).to_be_focused()
    key.press("Enter")
    expect(saved).to_have_text(committed)
    edit(".1")
    expect(draft).to_have_text(["0.3", "0.6", "0.1", "0.8"])
    key.press(tab)
    key.press(tab)
    expect(page.locator("#cancel")).to_be_focused()
    key.press("Enter")
    expect(draft).to_have_text(["—"] * 4)
    expect_plot(page, committed)

    page.route("**/preview", lambda route: route.abort(), times=1)
    edit("1")
    expect(page.get_by_role("status")).to_contain_text("retry")
    expect(page.get_by_role("status")).to_be_in_viewport(ratio=0.99)
    expect(target).to_be_in_viewport(ratio=1)
    expect(apply).to_be_disabled()
    expect(draft).to_have_text(["—"] * 4)
    expect_plot(page, committed)
    expect(target).to_be_focused()
    key.down("Enter")
    recovered = ["0", "0", "1", "2"]
    expect(draft).to_have_text(recovered)
    expect_plot(page, recovered)
    key.down("Enter")  # Auto-repeat while the retry key is still held.
    key.up("Enter")
    expect(saved).to_have_text(committed)
    expect(apply).to_be_enabled()
    key.press("Enter")
    expect(saved).to_have_text(recovered)
    expect(target).to_be_in_viewport(ratio=1)


def short_viewport_retry(page):
    page.set_viewport_size({"width": 390, "height": 200})
    page.goto(page.url)
    page.locator("#pin").check()
    target = page.locator("#target")
    bar = page.locator("rect[data-mark]").nth(4)
    bar.scroll_into_view_if_needed()
    bounds = bar.bounding_box()
    page.mouse.move(bounds["x"] + bounds["width"] / 2, bounds["y"] - bounds["height"] / 4)
    # Cancel while the preview is still in flight, before typing can scroll the field.
    pending = []
    page.route("**/preview", lambda route: pending.append(route), times=1)
    with page.expect_request("**/preview"):
        page.mouse.down()
    page.keyboard.press("Escape")
    page.mouse.move(bounds["x"] + bounds["width"] / 2, bounds["y"] - bounds["height"])
    page.mouse.up()
    pending[0].abort()
    box = target.bounding_box()
    assert 0 <= box["y"] <= page.viewport_size["height"] - box["height"], box
    expect(target).to_be_focused()
    expect(target).to_be_in_viewport(ratio=1)
    expect(page.get_by_role("status")).to_have_text("Preview discarded.")
    expect(page.locator("#draft td")).to_have_text(["—"] * 4)

    page.route("**/preview", lambda route: route.fulfill(
        status=200, content_type="application/json", body='{"mass":'), times=1)
    target.fill(".4")
    status = page.get_by_role("status")
    expect(status).to_contain_text("retry")
    expect(status).to_be_in_viewport(ratio=0.99)
    expected = ["0.4", "0.2", "0.4", "1"]
    for row in ("draft", "saved"):
        expect(target).to_be_focused()
        expect(target).to_be_in_viewport(ratio=1)
        page.keyboard.press("Enter")
        expect(page.locator(f"#{row} td")).to_have_text(expected)
    expect(target).to_be_focused()
    expect(target).to_be_in_viewport(ratio=1)
    page.keyboard.press("ControlOrMeta+a")
    page.keyboard.type(".3")
    expect(page.locator("#draft td")).to_have_text(["0.3", "0.4", "0.3", "1"])
    expect(target).to_be_in_viewport(ratio=1)


def exercise(page):
    saved = page.locator("#saved td")
    draft = page.locator("#draft td")
    target = page.get_by_label("Requested P(x)")
    apply = page.get_by_role("button", name="Apply preview")
    pin = page.get_by_label("Fix the committed mean")
    initial = ["0.25", "0.5", "0.25", "1"]
    expect(saved).to_have_text(initial)
    pin.check()

    bar = page.locator("rect[data-mark]").nth(4).bounding_box()
    x = bar["x"] + bar["width"] / 2
    y = bar["y"] + bar["height"]
    page.mouse.move(x, bar["y"])
    page.mouse.down()
    page.mouse.move(x, y - 1.6 * bar["height"])
    expect(apply).to_be_enabled()
    page.keyboard.press("Escape")
    page.mouse.move(x, y - 1.4 * bar["height"])
    page.mouse.up()
    expect(page.get_by_role("status")).to_have_text("Preview discarded.")
    expect(draft).to_have_text(["—"] * 4)
    expect(saved).to_have_text(initial)
    expect_plot(page, initial)
    expect(target).to_be_focused()
    expect(apply).to_be_disabled()

    page.mouse.move(x, bar["y"])
    page.mouse.down()
    page.mouse.move(x, y - 1.6 * bar["height"], steps=5)
    page.mouse.up()
    expect(apply).to_be_enabled()
    tail = float(target.input_value())
    assert abs(tail - 0.4) < .012, (tail, bar, page.viewport_size)
    expect(saved).to_have_text(initial)
    pointer_result = draft.all_text_contents()
    page.keyboard.press("Escape")
    expect(apply).to_be_disabled()
    target.fill(str(tail))
    expect(draft).to_have_text(pointer_result)
    target.press("Enter")
    expect(saved).to_have_text(pointer_result)
    target.fill("0.8")
    expect(page.get_by_role("status")).to_contain_text("possible mean is 1.6 to 1.8")
    expect(apply).to_be_disabled()
    expect(saved).to_have_text(pointer_result)
    page.get_by_role("button", name="Discard").click()
    pin.uncheck()
    target.fill("1")
    expect(draft).to_have_text(["0", "0", "1", "2"])
    apply.click()
    target.fill(".2")
    expect(draft).to_have_text(["0.4", "0.4", "0.2", "0.8"])
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")


def attachment_check(page, capture):
    page.reload()
    select = page.locator("#attachment")
    outcome = page.locator("#outcome")
    target = page.get_by_label("Requested P(x)")
    pin = page.get_by_label("Fix the committed mean")
    apply = page.get_by_role("button", name="Apply preview")
    probe = page.locator("#probe")
    pin.check()
    outcome.select_option("1")
    target.fill(".2")
    expect(apply).to_be_enabled()
    reading = "P(1) = 0.2 probability · committed reference 0.5 · change -0.3"
    expect(probe).to_have_text(reading)
    capture("plot")
    select.select_option("geometry")
    expect(probe).to_have_text(reading)
    expect(pin).to_be_checked()
    expect(outcome).to_have_value("1")
    expect(target).to_have_value(".2")
    expect(page.locator("#draft td")).to_have_text(["0.4", "0.2", "0.4", "1"])
    dot = page.locator("#triangle circle")
    expect(dot).to_have_attribute("cx", "266")
    expect(dot).to_have_attribute("cy", "121")
    capture("triangle")
    target.press("Enter")
    expect(probe).to_contain_text("committed reference 0.2 · change 0")
    outcome.select_option("2")

    # WebKit rounds pointer coordinates down to whole pixels. Stay on the
    # feasible side of P(2) = 0.5, then enter the exact boundary numerically.
    triangle = page.locator("#triangle")
    pt = triangle.evaluate("""svg => {
        const p = new DOMPoint(300,105).matrixTransform(svg.getScreenCTM());
        return [p.x,Math.ceil(p.y)];
    }""")
    page.mouse.move(*pt)
    page.mouse.down()
    expect(apply).to_be_enabled()
    assert .488 <= float(target.input_value()) <= .5
    page.keyboard.press("Escape")
    page.mouse.move(pt[0], pt[1] - 5)
    page.mouse.up()
    expect(apply).to_be_disabled()
    expect(page.locator("#draft td")).to_have_text(["—"] * 4)
    page.mouse.click(*pt)
    expect(apply).to_be_enabled()
    tail = float(target.input_value())
    assert .488 <= tail <= .5
    target.press("Enter")
    expect(page.locator("#saved td")).to_have_text([f"{tail:g}", f"{1 - 2 * tail:g}", f"{tail:g}", "1"])
    target.fill("0.5")
    expect(page.locator("#draft td")).to_have_text(["0.5", "0", "0.5", "1"])
    target.press("Enter")
    expect(page.locator("#saved td")).to_have_text(["0.5", "0", "0.5", "1"])
    target.fill(".8")
    expect(page.get_by_role("status")).to_contain_text("possible mean is 1.6 to 1.8")
    expect(apply).to_be_disabled()
    expect(probe).to_contain_text("P(2) = 0.5")
    capture("rejected")
    select.select_option("plot")
    expect(target).to_have_value(".8")
    expect(apply).to_be_disabled()
    expect(probe).to_contain_text("committed reference 0.5")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.reload()
    expect(page.locator("#saved td")).to_have_text(["0.25", "0.5", "0.25", "1"])
    expect(select).to_have_value("plot")

    # Unit triangle coordinates (P1=.3, P2=.2) map to (266,153).
    # A single pointer position measures three distinct basis coefficients.
    select.select_option("geometry")
    for k, expected in enumerate((.5, .3, .2)):
        outcome.select_option(str(k))
        xy = triangle.evaluate("""svg => {
            const p = new DOMPoint(266,153).matrixTransform(svg.getScreenCTM());
            return [p.x,p.y];
        }""")
        page.mouse.click(*xy)
        expect(apply).to_be_enabled()
        assert abs(float(target.input_value()) - expected) < .01
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        expect(page.locator("#saved td")).to_have_text(["0.25", "0.5", "0.25", "1"])


def delayed_previews(page, capture):
    page.reload()
    target = page.locator("#target")
    pin = page.locator("#pin")
    apply = page.locator("#apply")
    attachment = page.locator("#attachment")
    draft = page.locator("#draft td")
    status = page.get_by_role("status")

    # Hold real server replies at JSON delivery. Each release runs the waiting
    # preview continuation before the next browser task, including stale ones.
    page.evaluate("""() => {
        const json = Response.prototype.json;
        window.replies = [];
        Response.prototype.json = async function() {
            const data = await json.call(this);
            if (new URL(this.url).pathname !== '/preview') return data;
            return new Promise(resolve => replies.push(() => resolve(data)));
        };
    }""")

    def request(value):
        count = page.evaluate("replies.length")
        target.fill(value)
        page.wait_for_function("n => replies.length > n", arg=count)
        expect(apply).to_be_disabled()
        return count

    def release(index):
        page.evaluate("""i => new Promise(done => {
            replies[i]();
            setTimeout(done, 0);
        })""", index)

    def unchanged():
        expect(apply).to_be_disabled()
        expect(draft).to_have_text(["—"] * 4)
        expect(page.locator("#saved td")).to_have_text(["0.25", "0.5", "0.25", "1"])

    first = request(".3")
    second = request(".4")
    page.keyboard.press("Escape")
    for reply in (second, first):
        release(reply)
        unchanged()
        expect(status).to_have_text("Preview discarded.")
    capture("delayed-escape")

    free = request(".8")
    attachment.select_option("geometry")
    transferred = request(".7")
    pin.check()
    release(transferred)
    unchanged()
    expect(status).to_have_text("Current mean pinned.")
    rejected = request(".8")
    release(rejected)
    expect(status).to_contain_text("possible mean is 1.6 to 1.8")
    release(free)
    unchanged()
    expect(status).to_contain_text("possible mean is 1.6 to 1.8")
    capture("delayed-pin")

    stale_error = request(".9")
    pinned = request(".4")
    pin.uncheck()
    release(pinned)
    unchanged()
    expect(status).to_have_text("Mean released.")

    # A transfer preserves the current request. Release stale successes
    # before and after it, then a stale rejection from the pinned edit.
    oldest = request(".3")
    superseded = request(".6")
    current = request(".4")
    attachment.select_option("plot")
    release(superseded)
    unchanged()
    release(current)
    expect(apply).to_be_enabled()
    release(oldest)
    release(stale_error)
    expect(status).to_contain_text("Preview shown.")
    expect(draft).to_have_text(["0.2", "0.4", "0.4", "1.2"])
    capture("delayed-transfer")
    apply.click()
    expect(page.locator("#saved td")).to_have_text(["0.2", "0.4", "0.4", "1.2"])


def reachability_check(page, capture):
    page.reload()
    guidance = page.locator("#reachability")
    pin, outcome, target = (page.locator("#" + name) for name in ("pin", "outcome", "target"))
    apply = page.locator("#apply")
    requests = []
    page.on("request", lambda request: requests.append(request.url)
            if request.method == "POST" else None)
    expect(guidance).to_contain_text("Reachable P(2): 0 to 1 with the mean free")
    pin.check()
    expect(guidance).to_contain_text("Reachable P(2): 0 to 0.5 at committed mean 1")
    outcome.select_option("1")
    expect(guidance).to_contain_text("Reachable P(1): 0 to 1 at committed mean 1")
    outcome.select_option("0")
    expect(guidance).to_contain_text("Reachable P(0): 0 to 0.5 at committed mean 1")
    outcome.select_option("2")
    page.locator("#attachment").select_option("geometry")
    assert not requests, "Guidance must be available before any edit request"
    segment = page.locator("#fixed-mean")
    for name, value in {"x1": "470", "y1": "185", "x2": "215", "y2": "105"}.items():
        expect(segment).to_have_attribute(name, value)
    capture("reachable-before-edit")
    original = guidance.text_content()
    target.fill(".8")
    expect(page.get_by_role("status")).to_contain_text("possible mean is 1.6 to 1.8")
    expect(guidance).to_have_text(original)
    expect(apply).to_be_disabled()
    expect(page.locator("#saved td")).to_have_text(["0.25", "0.5", "0.25", "1"])
    capture("reachable-rejected")
    # Both interval endpoints and its interior remain ordinary solver edits.
    for value, expected in (("0", ["0", "1", "0", "1"]),
                            (".25", ["0.25", "0.5", "0.25", "1"]),
                            (".5", ["0.5", "0", "0.5", "1"])):
        target.fill(value)
        expect(page.locator("#draft td")).to_have_text(expected)
        expect(guidance).to_have_text(original)
    page.keyboard.press("Escape")
    pin.uncheck()
    target.fill(".8")
    expect(apply).to_be_enabled()
    expect(guidance).to_contain_text("0 to 1 with the mean free")
    apply.click()
    pin.check()
    expect(guidance).to_contain_text("0.7333333333333334 to 0.8666666666666667 at committed mean 1.733333")
    # Displayed bounds must round-trip through the actual numeric editor.
    bounds = guidance.text_content().split(": ", 1)[1].split(" at ", 1)[0].split(" to ")
    for boundary in bounds:
        target.fill(boundary)
        expect(apply).to_be_enabled()
    capture("reachable-new-commit")
    pin.uncheck()
    target.fill("1")
    expect(apply).to_be_enabled()
    apply.click()
    pin.check()
    expect(guidance).to_contain_text("Reachable P(2): 1 to 1 at committed mean 2")
    outcome.select_option("0")
    expect(guidance).to_contain_text("Reachable P(0): 0 to 0 at committed mean 2")
    target.fill(".01")
    expect(page.get_by_role("status")).to_contain_text("possible mean")
    expect(apply).to_be_disabled()
    capture("reachable-collapsed")


def fractional_layout(page, capture):
    page.reload()
    values = ["0.2222222", "0.4444444", "0.3333333", "1.111111"]
    page.locator("#outcome").select_option("2")
    page.get_by_label("Requested P(x)").fill(".3333333333333333")
    expect(page.locator("#draft td")).to_have_text(values)
    capture("fractional-plot")
    page.locator("#attachment").select_option("geometry")
    expect(page.locator("#draft td")).to_have_text(values)
    expect(page.get_by_label("Requested P(x)")).to_have_value(".3333333333333333")
    expect(page.get_by_label("Fix the committed mean")).not_to_be_checked()
    capture("fractional-triangle")
    page.get_by_role("button", name="Apply preview").click()
    expect(page.locator("#saved td")).to_have_text(values)
    capture("fractional-committed")


def history_return(page):
    """Fresh Back may restore controls after the document's inline script."""
    page.reload()
    page.locator("#outcome").select_option("1")
    page.locator("#target").fill(".4")
    expect(page.locator("#apply")).to_be_enabled()
    page.locator("#apply").click()
    page.locator("#attachment").select_option("geometry")
    page.locator("#pin").check()
    url = page.url
    page.evaluate("window.historyDocument = true")
    page.route("**/history-away", lambda route: route.fulfill(
        status=200, content_type="text/html", body="<!doctype html><title>Away</title>"))
    try:
        page.goto(url + "history-away")
        page.go_back(wait_until="commit")
        expect(page.locator("#saved td")).to_have_count(4)
        cached = page.evaluate("window.historyDocument === true")
        expected = ["0.3", "0.4", "0.3", "1"] if cached else ["0.25", "0.5", "0.25", "1"]
        expect(page.locator("#saved td")).to_have_text(expected)
        expect(page.locator("#draft td")).to_have_text(["—"] * 4)
        k = int(page.locator("#outcome").input_value())
        expect(page.locator("#target")).to_have_value(expected[k])
        expect(page.locator("#probe")).to_contain_text(f"P({k}) = {expected[k]} probability")
        geometry = page.locator("#attachment").input_value() == "geometry"
        assert page.locator("#chart").is_hidden() == geometry
        assert page.locator("#triangle").is_hidden() != geometry
        pinned = page.locator("#pin").is_checked()
        assert page.locator("#fixed-mean").is_hidden() != pinned
        expect(page.locator("#reachability")).to_contain_text(
            "at committed mean" if pinned else "with the mean free")
        expect(page.locator("#apply")).to_be_disabled()
        page.locator("#target").fill(".2")
        # All three restored selectors must govern the next transaction.
        base = [float(v) for v in expected[:3]]
        values = redistribute(base, k, .2, pinned)
        wanted = [format(v, ".7g") for v in [*values, values[1] + 2 * values[2]]]
        expect(page.locator("#draft td")).to_have_text(wanted)
        page.locator("#apply").click()
        expect(page.locator("#saved td")).to_have_text(wanted)
        page.locator("#attachment").select_option("plot")
        expect_plot(page, values)
    finally:
        page.unroute("**/history-away")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--browser", choices=("chrome", "webkit"), default="chrome")
    parser.add_argument("--capture", type=Path)
    parser.add_argument("--capture-state", action="append", help="Retain only this width-state PNG; repeat as needed.")
    args = parser.parse_args()
    here = Path(__file__).resolve().parent
    record = {"startedAt": datetime.now(timezone.utc).isoformat(),
              "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
              "sourceSha256": {name: hashlib.sha256((here / name).read_bytes()).hexdigest()
                               for name in ("instrument.py", "instrument.html", "triangle.json", "triangle.mojo", "check_browser.py")},
              "runs": []}
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, sync_playwright() as pw:
        Thread(target=server.serve_forever, daemon=True).start()
        browser = pw.webkit.launch() if args.browser == "webkit" else pw.chromium.launch(channel="chrome")
        record["browser"] = ("WebKit " if args.browser == "webkit" else "Chrome ") + browser.version
        try:
            for width, height in ((1280, 800), (390, 844)):
                page = browser.new_page(viewport={"width": width, "height": height})
                errors = []
                page.on("pageerror", lambda error: errors.append(str(error)))
                response = page.goto(f"http://127.0.0.1:{server.server_port}/")
                expected_html = ((here / "instrument.html").read_text()
                                 .replace("<!--chart-->", chart(INITIAL))
                                 .replace("/*basis*/", (here / "triangle.json").read_text())
                                 .replace("/*reachability*/", json.dumps(reachability(INITIAL)))
                                 .encode())
                assert response.body() == expected_html, "Running server must serve this checkout's HTML and geometry"
                run = {"viewport": page.viewport_size, "url": page.url, "servedHtmlSha256": hashlib.sha256(response.body()).hexdigest(),
                       "observations": [], "pageErrors": errors}
                record["runs"].append(run)
                def capture(state):
                    observation = {"state": state, "capturedAt": datetime.now(timezone.utc).isoformat(),
                                   "observed": page.evaluate("""() => ({
                        attachment: document.querySelector('#attachment').value,
                        outcome: document.querySelector('#outcome').value,
                        requested: document.querySelector('#target').value,
                        pinned: document.querySelector('input[type=checkbox]').checked,
                        committed: [...document.querySelectorAll('#saved td')].map(e => e.textContent),
                        preview: [...document.querySelectorAll('#draft td')].map(e => e.textContent),
                        probe: document.querySelector('#probe').textContent,
                        status: document.querySelector('#status').textContent,
                        applyDisabled: document.querySelector('#apply').disabled,
                        scrollWidth: document.documentElement.scrollWidth, innerWidth
                    })""")}
                    name = f"{width}-{state}"
                    if args.capture and (not args.capture_state or name in args.capture_state):
                        args.capture.mkdir(parents=True, exist_ok=True)
                        page.screenshot(path=args.capture / f"{name}.png", full_page=True)
                        observation["image"] = name + ".png"
                    run["observations"].append(observation)
                    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
                capture("initial")
                exercise(page)
                attachment_check(page, capture)
                fractional_layout(page, capture)
                delayed_previews(page, capture)
                reachability_check(page, capture)
                page.goto(page.url)
                keyboard_recovery(page, args.browser)
                if width == 390:
                    short_viewport_retry(page)
                history_return(page)
                assert not errors, errors
                run["outcome"] = "PASS"
                print(f"PASS {record['browser']}, {width} × {height}")
                page.close()
        finally:
            record["completedAt"] = datetime.now(timezone.utc).isoformat()
            if args.capture:
                args.capture.mkdir(parents=True, exist_ok=True)
                (args.capture / "results.json").write_text(json.dumps(record, indent=2) + "\n")
            browser.close()
            server.shutdown()
