"""Headless offline regression for the shared/separate apex comparison."""
import argparse
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import expect, sync_playwright
from build import build

# Exercise playback cancellation without constructing a live audio destination.
SILENT_CLOCK = """
window.AudioContext = class extends EventTarget {
  constructor() { super(); this.state = 'running'; this.currentTime = 0; }
  resume() { return Promise.resolve(); }
  createGain() { return {gain: {cancelScheduledValues(){}, setValueAtTime(){},
    linearRampToValueAtTime(){}}, connect(){return this}, disconnect(){}}; }
  createOscillator() { return {frequency:{value:0}, connect(){return this},
    disconnect(){}, start(){}, stop(){}}; }
};
"""


def exercise(browser, url, output, control=None):
    page = browser.new_page(viewport={"width": 1000, "height": 900})
    errors = []
    page.on("pageerror", lambda exc: errors.append(str(exc)))
    page.add_init_script(SILENT_CLOCK)
    page.route("**/*", lambda route: route.abort() if route.request.url.startswith(("http:", "https:")) else route.continue_())
    baseline = None
    baseline_markers = None
    if control:
        page.goto(control.resolve().as_uri() + "#measure")
        page.wait_for_function("!!window.measureGesture")
        baseline = page.evaluate("measureGesture(48000)")
        baseline_markers = page.locator("circle").evaluate_all("nodes => nodes.map(n => [n.getAttribute('cx'), n.getAttribute('cy')])")
    page.goto(url)
    page.wait_for_function("!!window.measureGesture")
    initial = page.evaluate("measureGesture(48000)")
    if baseline is not None:
        assert initial == baseline, "initial PCM changed"
        assert page.locator("circle").evaluate_all("nodes => nodes.map(n => [n.getAttribute('cx'), n.getAttribute('cy')])") == baseline_markers, "initial markers changed"
    def set_slider(name, value):
        page.locator(name).evaluate("(el, value) => {el.value=value; el.dispatchEvent(new Event('input', {bubbles:true}))}", value)
    def peaks():
        pcm = page.evaluate("measureGesture(48000)")
        gain_ms = (max(range(len(pcm)), key=pcm.__getitem__) - 6000) / 48
        motion = page.evaluate("""() => {
          const heights = [];
          const seek = document.querySelector('#seek');
          for (let t=0;t<=2000;t+=10) {
            seek.value=t; seek.dispatchEvent(new Event('input', {bubbles:true}));
            heights.push(+document.querySelector('#path circle').getAttribute('cy'));
          }
          return heights.indexOf(Math.min(...heights))*10;
        }""")
        return {"motion_ms": motion, "gain_ms": gain_ms, "offset_ms": gain_ms-motion}
    shared_initial = peaks()
    page.get_by_label("Apex timing", exact=True).select_option("split")
    set_slider("#beat", 1800)  # Requested +800 ms motion edit from the 1000 ms control.
    specified_split = peaks()
    assert specified_split == {"motion_ms":1800, "gain_ms":1000, "offset_ms":-800}, specified_split
    page.get_by_label("Apex timing", exact=True).select_option("shared")
    specified_shared = peaks()
    assert specified_shared == {"motion_ms":1800, "gain_ms":1800, "offset_ms":0}, specified_shared
    page.locator("#discard").click()
    page.get_by_label("Apex timing", exact=True).select_option("split")
    set_slider("#beat", 800)
    split = peaks()
    assert split == {"motion_ms":800, "gain_ms":1000, "offset_ms":200}, split
    set_slider("#seek", 800)
    page.locator("#commit").click()
    page.locator("#save").click()
    set_slider("#gain-beat", 1300)
    page.locator("#gain-beat").focus()
    page.keyboard.press("Escape")
    expect(page.locator("#gain-beat")).to_have_value("1000")
    # Pointer cancellation suppresses a native input delivered after cancellation.
    page.locator("#gain-beat").dispatch_event("pointerdown")
    set_slider("#gain-beat", 1200)
    page.locator("#gain-beat").dispatch_event("pointercancel")
    set_slider("#gain-beat", 1400)
    expect(page.locator("#gain-beat")).to_have_value("1000")
    page.mouse.up()
    page.locator("#play").click()
    expect(page.locator("#message")).to_contain_text("Playing")
    page.locator("#cancel").click()
    expect(page.locator("#seek")).to_have_value("800")
    page.get_by_label("Apex timing", exact=True).select_option("shared")
    shared = peaks()
    assert shared == {"motion_ms":800, "gain_ms":800, "offset_ms":0}, shared
    expect(page.locator("#gain-beat")).to_be_disabled()
    page.locator("#commit").click()
    page.locator("#restore").click()
    expect(page.locator("#apex-mode")).to_have_value("split")
    expect(page.locator("#beat")).to_have_value("800")
    expect(page.locator("#gain-beat")).to_have_value("1000")
    expect(page.locator("#seek")).to_have_value("800")
    assert peaks() == split
    if output:
        page.set_viewport_size({"width":390,"height":844})
        set_slider("#seek",800)
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        page.screenshot(path=str(output / "split-recovered.png"),full_page=True)
    page.get_by_label("Apex timing", exact=True).select_option("shared")
    page.locator("#commit").click()
    page.locator("#save").click()
    page.locator("#play").click()
    expect(page.locator("#message")).to_contain_text("Playing")
    page.keyboard.press("Escape")
    expect(page.locator("#beat")).to_be_enabled()
    page.get_by_label("Apex timing", exact=True).select_option("split")
    set_slider("#beat",600)
    page.locator("#commit").click()
    page.locator("#restore").click()
    expect(page.locator("#apex-mode")).to_have_value("shared")
    assert peaks() == shared
    assert errors == [], errors
    result = dict(initial_pcm_equal=None if baseline is None else initial == baseline,
        initial_markers_equal=None if baseline_markers is None else True,
        initial_pcm_sha256=hashlib.sha256(json.dumps(initial).encode()).hexdigest(),
        initial=shared_initial, motion_edit_by_800ms=specified_split, coupled_edit_by_800ms=specified_shared, split=split, shared_edit=shared,
        recovery="mode, both apices and inspection restored", playback="silent clock cancellation; no live audio")
    page.close()
    return result


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--control",type=Path)
    parser.add_argument("--output",type=Path)
    args=parser.parse_args()
    with TemporaryDirectory() as temp, sync_playwright() as pw:
        target=Path(temp)/"editor.html"
        build(target)
        browser=pw.chromium.launch(channel="chrome",headless=True,args=["--mute-audio"])
        result=exercise(browser,target.as_uri()+"#measure",args.output,args.control)
        browser.close()
    print(json.dumps(result,indent=2))
