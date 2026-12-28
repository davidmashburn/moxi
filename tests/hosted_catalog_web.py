"""Exercise the built catalog on file://. Ink has its own vector_web.py suite."""
import argparse
from pathlib import Path
import re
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
    def button(label):
        return page.get_by_role("button", name=label, exact=True)

    def field(label):
        return page.get_by_role("textbox", name=label, exact=True)

    def label(text):
        return page.get_by_text(text, exact=True)

    if demo == "hello-window":
        expect(label("610 × 720 pt")).to_be_attached()
        page.set_viewport_size({"width": 390, "height": 540})
        expect(label("390 × 540 pt")).to_be_attached()
    elif demo == "hello-component":
        for name in ("Ada", "Lin"):
            expect(label(f"Hello, {name}!")).to_have_count(1)
    elif demo == "editors":
        drafts = field("Draft")
        expect(button("Move pin above")).to_be_disabled()
        button("Pin first draft").click()
        expect(drafts).to_have_count(3)
        button("Reverse").click()
        def expect_order(values):
            page.wait_for_function("""values => [...document.querySelectorAll('input[aria-label="Draft"]')]
                .sort((a, b) => a.getBoundingClientRect().y - b.getBoundingClientRect().y)
                .map(el => el.value).join('|') === values""", arg=values)

        expect_order("Second|First|First")
        button("Move pin above").click()
        expect(button("Move pin below")).to_be_attached()
        # The moved pin presents the original first model at a second location.
        # DOM order can differ from layout order when a host retains controls.
        expect_order("First|Second|First")
        pin = min(drafts.all(), key=lambda item: item.bounding_box()["y"])
        pin.fill("Revised")
        expect_order("Revised|Second|Revised")
        button("New drafts").click()
        expect_order("New first|New second")
        expect(label("Pinned draft")).to_have_count(0)
        expect(button("Move pin below")).to_be_disabled()
        button("New drafts").click()
        expect(drafts).to_have_count(2)
        assert sorted(item.input_value() for item in drafts.all()) == ["New first", "New second"]
        expect(button("Move pin below")).to_be_disabled()
    elif demo in {"authoring-counter", "counter", "composed"}:
        page.get_by_role("button", name="Increment", exact=True).click()
        expect(label("Count: 1")).to_be_attached()
        if demo == "counter":
            button("Reset").click()
            expect(label("Count: 0")).to_be_attached()
    elif demo == "form":
        name = "Zoë 東京 🖊"
        page.get_by_role("textbox", name="Name").fill(name)
        page.get_by_role("button", name="Submit").click()
        expect(page.get_by_text(f"Submitted: {name} (1)", exact=True)).to_be_attached()
        field("Name").fill("")
        expect(label(f"Submitted: {name} (1)")).to_be_attached()
        button("Submit").click()
        expect(label("Submissions: 2")).to_be_attached()
    elif demo == "shared":
        drafts = field("Local draft")
        drafts.first.fill("New title")
        button("Apply").first.click()
        expect(label("Saved: New title | Status: Dirty")).to_have_count(1)
        expect(drafts.last).to_have_value("Shared title")
        button("Revert").last.click()
        expect(drafts.last).to_have_value("New title")
        expect(label("Saved: New title | Status: Clean")).to_have_count(2)
    elif demo == "workspace":
        drafts = field("Local draft")
        drafts.first.fill("Keep this")
        button("Reverse groups").click()
        expect(label("Beta")).to_be_in_viewport()
        assert label("Beta").bounding_box()["y"] < label("Alpha").bounding_box()["y"]
        # Remove the now-first group. The surviving group's edit travels with it.
        button("Close first group").click()
        expect(label("Beta")).to_have_count(0)
        expect(drafts).to_have_count(2)
        expect(drafts.first).to_have_value("Keep this")
        button("Reset drafts").click()
        expect(drafts).to_have_count(1)
        expect(drafts).to_have_value("Alpha reset draft")
    elif demo == "nested":
        field("Nested name").fill("枫")
        button("Two").click()
        expect(button("Selected")).to_have_count(1)
        expect(button("One")).to_have_count(1)
        expect(field("Nested name")).to_have_value("枫")
    elif demo == "wx-style":
        expect(label("Backend: Web Canvas")).to_be_attached()
        expect(label("Text layout: host canvas + native fields")).to_be_attached()
        approval = button("Approve reset")
        for width in (390, 320):
            page.set_viewport_size({"width": width, "height": 700})
            expect(approval).to_be_in_viewport(ratio=1)
            for caption in ("OK", "Cancel", "Reset", "Agent reset"):
                expect(button(caption)).to_be_in_viewport(ratio=1)
        expect(approval).to_be_disabled()
        field("Name").fill("Ada")
        button("Agent reset").click()
        expect(approval).to_be_enabled()
        expect(field("Name")).to_have_value("Ada")
        approval.click()
        expect(approval).to_be_disabled()
        expect(field("Name")).to_have_value("")
    elif demo == "theme":
        field("Theme sample input").fill("Keep this 茶")
        button("Emerald Teal").click()
        expect(label("Switched to Emerald Teal palette.")).to_be_attached()
        expect(field("Theme sample input")).to_have_value("Keep this 茶")
    elif demo == "interaction":
        button("Select next").click()
        focused = page.get_by_text(re.compile(r"^Focused stable key [0-9]+ at index"))
        expect(focused).to_be_attached()
        key = focused.inner_text().split()[3]
        button("Move selected").click()
        expect(page.get_by_text(f"Reordered stable key {key} ")).to_be_attached()
        button("Sort Name").click()
        expect(page.get_by_text(re.compile("^Name sort "))).to_be_attached()
        button("Reset lab").click()
        expect(page.get_by_text(re.compile("^Ready · select rows"))).to_be_attached()
    elif demo == "editable-showcase":
        expect(page.get_by_text("Change the line count in editable_lesson.mojo")).to_be_attached()
        expect(button("Run")).to_have_count(0)
    elif demo == "capability-walkthrough":
        approval = button("Approve reset")
        expect(approval).to_be_disabled()
        button("Next").click()
        expect(page.get_by_text(re.compile("^2 · "))).to_be_attached()
        button("Request agent reset").click()
        expect(approval).to_be_enabled()
        expect(page.get_by_text(re.compile("^2 · "))).to_be_attached()
        approval.click()
        expect(approval).to_be_disabled()
        expect(page.get_by_text(re.compile("^1 · "))).to_be_attached()
    elif demo == "not-implemented":
        replace = button("Use implemented counter")
        replace.click()
        button("Increment").click()
        expect(label("Count: 1")).to_be_attached()
        button("Restore unfinished counter").click()
        expect(button("Increment")).to_have_count(0)
        expect(label("Report export")).to_be_attached()
        replace.click()
        expect(label("Count: 1")).to_be_attached()
    elif demo == "row":
        page.set_viewport_size({"width": 320, "height": 540})
        expect(button("Next")).to_be_in_viewport(ratio=1)
        button("Next").press("Enter")
        expect(button("Selected")).to_be_attached()
        expect(button("Previous")).to_be_attached()
        button("Previous").press("Space")
        expect(button("Next")).to_be_attached()
    elif demo == "alignment":
        selected = button("Selected")
        middle = selected.bounding_box()
        button("Start").click()
        expect(button("Center")).to_be_attached()
        left = selected.bounding_box()
        button("End").click()
        expect(button("Start")).to_be_attached()
        right = selected.bounding_box()
        assert left["x"] < middle["x"] < right["x"]
        assert button("Start").bounding_box()["y"] == left["y"]
    elif demo == "wrapped":
        body = page.get_by_text("Moxi uses a deterministic estimate")
        expect(body).to_have_count(1)
        before = body.bounding_box()["height"]
        page.set_viewport_size({"width": 320, "height": 540})
        page.wait_for_function("([el,h]) => el.getBoundingClientRect().height > h",
                               arg=[body.element_handle(), before])
        # A correctly sized overlay can still hide a single compressed canvas line.
        coverage = body.evaluate("""el => {
            const canvas = document.querySelector('canvas');
            const {x,y,width,height} = el.getBoundingClientRect();
            const scale = canvas.width/canvas.clientWidth;
            const image = canvas.getContext('2d').getImageData(x*scale,y*scale,width*scale,height*scale);
            const pixels = new Uint32Array(image.data.buffer);
            let inkRows = 0;
            for (let i=0;i<pixels.length;i+=image.width) {
                if (pixels.subarray(i,i+image.width).some(p => p !== pixels[i])) inkRows++;
            }
            return inkRows/image.height;
        }""")
        assert coverage > 1/3, f"Paragraph painted on too few rows ({coverage:.2%})"
    elif demo == "animation":
        status = page.get_by_text(re.compile("^Animation value: "))
        page.wait_for_function("el => /rebuilt frames: [1-9]/.test(el.textContent)",
                               arg=status.element_handle())
        button("Restart animation").click()
    elif demo == "plot-scene":
        canvas = page.locator("canvas")
        fixture = canvas.evaluate("el => el.toDataURL()")
        page.mouse.click(300, 300)
        page.evaluate("() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
        assert canvas.evaluate("el => el.toDataURL()") == fixture
        page.set_viewport_size({"width": 390, "height": 540})
        page.wait_for_function("url => document.querySelector('canvas').toDataURL() !== url", arg=fixture)
    elif demo == "ripple":
        # Check the basin itself, excluding changes to the button's focus ring.
        sample = """() => {
            const c = document.querySelector('canvas');
            const pixels = c.getContext('2d').getImageData(c.width/2 - 70, c.height/2 - 70, 140, 140);
            return new Uint32Array(pixels.data.buffer).join();
        }"""
        still = page.evaluate(sample)
        button("Drop in center").click()
        page.wait_for_function(f"before => ({sample})() !== before", arg=still)
    elif demo == "plot-gallery":
        button("Prev").click()
        expect(label("Regression")).to_be_attached()
        button("Next").click()
        expect(page.get_by_text("Telemetry gallery")).to_be_attached()
        button("Next").click()
        expect(page.get_by_text("Linked scatter")).to_be_attached()
    elif demo == "fractal":
        button("+").click()
        expect(field("Depth")).to_have_value("6")
        field("Depth").fill("3")
        expect(page.get_by_text("Complete · rendered 64", exact=True)).to_be_attached()
    elif demo in {"coretext", "harfbuzz"}:
        engine = "CoreText" if demo == "coretext" else "HarfBuzz"
        expect(label(f"Host: {engine} unavailable · portable estimate")).to_be_attached()
    elif demo == "metal-scene":
        expect(label("Metal unavailable (vector fallback)")).to_be_attached()
    elif demo == "spring":
        damping = page.get_by_role("slider", name="Damping")
        damping.fill("0.7")
        expect(damping).to_have_value(re.compile("^0[.](6999|70*$|7000)"))
        button("Reset").click()
        expect(damping).to_have_value(re.compile("^0[.]28"))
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
        expect(button("Export SVG")).to_be_in_viewport(ratio=1)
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
