"""Exercise the built catalog on file://. Ink has its own vector_web.py suite."""
import argparse
from pathlib import Path
import subprocess
from xml.etree import ElementTree

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
IDS = subprocess.check_output(
    ["bash", "-c", "source scripts/ios_app_registry.sh && ios_app_all_ids"],
    cwd=ROOT, text=True,
).split()


def check(page, demo):
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto((ROOT / "output/hosted" / demo / "web/index.html").as_uri())
    page.wait_for_function("""() => !document.querySelector('#notice').hidden ||
        document.querySelector('#overlay').childElementCount > 0""")
    expect(page.locator("#notice")).to_be_hidden()
    painted = page.locator("canvas").evaluate("""canvas => {
        const {width, height} = canvas;
        const pixels = new Uint32Array(canvas.getContext('2d').getImageData(0,0,width,height).data.buffer);
        return pixels.some(p => p !== pixels[0]);
    }""")
    assert painted, "Blank canvas"
    if demo in {"authoring-counter", "counter"}:
        page.get_by_role("button", name="Increment", exact=True).click()
        expect(page.get_by_text("Count: 1", exact=True)).to_be_attached()
    elif demo == "form":
        name = "Zoë 東京 🖊"
        page.get_by_role("textbox", name="Name").fill(name)
        page.get_by_role("button", name="Submit").click()
        expect(page.get_by_text(f"Submitted: {name} (1)", exact=True)).to_be_attached()
    elif demo == "formula-editor":
        source = page.get_by_role("textbox", name="X axis notation")
        source.fill("bad(")
        expect(page.get_by_text("Check X axis notation", exact=True)).to_be_attached()
        expect(page.locator("#notice")).to_be_hidden()
        value = "scripts(a, b, ?, ?, ?)"
        source.fill(value)
        page.get_by_role("textbox", name="Y axis notation").focus()
        expect(source).to_have_value(value)
        expect(page.get_by_text("X axis", exact=True)).to_be_attached()
        expect(page.get_by_text("Check X axis notation", exact=True)).to_have_count(0)
    elif demo == "plot-svg":
        with page.expect_download() as download:
            page.get_by_role("button", name="Export SVG").click()
        svg = ElementTree.parse(download.value.path()).getroot()
        assert svg.tag.endswith("svg") and len(svg)
    expect(page.locator("#notice")).to_be_hidden()
    assert not errors, errors


def run(engine):
    failures = []
    with sync_playwright() as pw:
        browser = (pw.chromium.launch(channel="chrome") if engine == "chrome"
                   else getattr(pw, engine).launch())
        for demo in IDS:
            if demo == "vector-editor":
                continue
            page = browser.new_page(viewport={"width": 610, "height": 720})
            page.set_default_timeout(5000)
            try:
                check(page, demo)
                print("PASS", engine, demo)
            except Exception as exc:
                print("FAIL", engine, demo, str(exc)[:400])
                failures.append(demo)
            finally:
                page.close()
        browser.close()
    if failures:
        raise SystemExit("Failed: " + ", ".join(failures))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", choices=("chrome", "chromium", "webkit", "firefox"), default="chromium")
    run(parser.parse_args().engine)
