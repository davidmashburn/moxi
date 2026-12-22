"""Replay gestures against the live linked notebook and the interactive Altair SVG."""
import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
from importlib.metadata import version
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
from urllib.request import urlopen

import vl_convert
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

from compare_altair import reference_chart, sample_rows


HERE = Path(__file__).resolve().parent
WIDGET = '[data-linked-life="live"]'


@contextmanager
def notebook(directory, binary):
    shutil.copy(HERE / "linked.ipynb", directory)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    base = f"http://127.0.0.1:{port}"
    token = secrets.token_hex(16)
    env = dict(os.environ, PYTHONPATH=str(HERE), MOXI_LINKED_BINARY=str(binary))
    # Use the capture environment even if the user's default kernel differs.
    kernel = directory / "jupyter/kernels/python3"
    kernel.mkdir(parents=True)
    (kernel / "kernel.json").write_text(json.dumps(dict(
        argv=[sys.executable, "-m", "ipykernel_launcher", "-f", "{connection_file}"],
        display_name="Python 3", language="python")))
    env["JUPYTER_PATH"] = str(directory / "jupyter")
    env["JUPYTERLAB_SETTINGS_DIR"] = str(directory / "settings")
    env["JUPYTERLAB_WORKSPACES_DIR"] = str(directory / "workspaces")
    with (directory / "server.log").open("w") as log:
        server = subprocess.Popen([
            sys.executable, "-m", "jupyterlab", "--no-browser", "--ip=127.0.0.1",
            f"--port={port}", "--ServerApp.port_retries=0", f"--IdentityProvider.token={token}",
            "--LabApp.expose_app_in_browser=True",
        ], cwd=directory, env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 30
            while time.monotonic() < deadline and server.poll() is None:
                try:
                    with urlopen(f"{base}/api?token={token}", timeout=1):
                        break
                except OSError:
                    time.sleep(0.2)
            else:
                raise RuntimeError("Local JupyterLab did not start")
            yield f"{base}/lab/tree/linked.ipynb?token={token}"
        finally:
            server.terminate()
            server.wait(timeout=30)


def replay(page, chart, marks, output, name, reference=None):
    # Replay native browser events. Coordinates come from rendered marks so the
    # same code also works at a different browser scale or responsive width.
    def center(i):
        box = marks.nth(i).bounding_box()
        return box["x"] + box["width"] / 2, box["y"] + box["height"] / 2

    a, b, c = (center(i) for i in (3, 4, 7))
    box = chart.bounding_box()
    blank = (box["x"] + 400, box["y"] + 240)
    outside = (box["x"] + box["width"] + 5, blank[1])
    chart.evaluate("""svg => {
        window.replayPointerTrace=[];
        for (const type of ['pointerdown','pointerup','pointercancel','dragstart','dragend','click']) svg.addEventListener(type,event=>{
            const box=svg.getBoundingClientRect(), target=event.target;
            window.replayPointerTrace.push([type,event.clientX,event.clientY,box.x,box.y,
                target.tagName,target.dataset.key??null]);
        },true);
    }""")
    mouse, keyboard = page.mouse, page.keyboard
    results = {}
    positions = {}

    def check(label, expected=None):
        # Vega commits its signals on the animation frame.
        page.evaluate("() => new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))")
        keys = marks.evaluate_all("""nodes=>nodes.flatMap((n,i)=>
            getComputedStyle(n).fill==='rgb(228, 87, 86)' ? [i] : [])""")
        if expected is None and reference is not None:
            expected = reference[label]["keys"]
        if expected is not None and keys != expected:
            (output / f"{name}-{label}-failure.json").write_text(json.dumps(
                page.evaluate("window.replayPointerTrace.slice(-15)"), indent=2))
            chart.screenshot(path=output / f"{name}-{label}-failure.png")
            raise AssertionError((name, label, keys, expected, box, chart.bounding_box()))

        if name == "moxi":
            view = page.locator(WIDGET).first
            page.wait_for_function("""([s,keys])=>{
                const w=document.querySelector(s)?.linked;
                return w && !w.channel.pending && !w.channel.flight &&
                    JSON.stringify(w.frame.selectedKeys)===JSON.stringify(keys);
            }""", arg=[WIDGET, expected])
            rows = view.locator('tbody [aria-pressed=true]').evaluate_all("ns=>ns.map(n=>+n.dataset.key)")
            assert rows == keys, (label, rows, keys)
        positions[label] = chart.bounding_box()
        chart.screenshot(path=output / f"{name}-{label}.png")
        results[label] = dict(keys=keys, highlightedText=page.evaluate("String(getSelection()).trim()"))

    def shift_click(point):
        keyboard.down("Shift")
        try:
            mouse.click(*point)
        finally:
            keyboard.up("Shift")

    def drag(start, end):
        mouse.move(*start)
        mouse.down()
        mouse.move(*end, steps=5)
        mouse.up()

    check("initial", [])
    mouse.move(*a)
    check("hover", [])
    mouse.down()
    check("held", [])
    mouse.up()
    check("release", [3])
    mouse.click(*a)
    check("repeat", [3])
    mouse.click(a[0]+5, a[1])
    check("enlarged-hit", [3])
    shift_click(b)
    check("shift-add", [3, 4])
    shift_click(blank)
    check("shift-background", [3, 4])
    shift_click(a)
    check("shift-remove", [4])
    mouse.click(*c)
    check("replace", [7])
    drag(a, b)
    check("drag-between", [7])
    drag(a, outside)
    check("release-outside", [7])
    mouse.click(*b, button="right")
    check("right-click", [7])
    keyboard.press("Escape")
    check("escape", [7])
    mouse.move(*c)
    mouse.wheel(0, -50)
    # Playwright sends wheel input asynchronously. Wait for its scroll event
    # and then allow nested notebook scroll containers to settle.
    chart.evaluate("""async svg=>{
        let stable=0, last=null;
        for(let i=0;i<90 && stable<8;i++){
            await new Promise(requestAnimationFrame);
            const r=svg.getBoundingClientRect(), position=r.x+','+r.y;
            stable=position===last ? stable+1 : 0;last=position;
        }
    }""")
    check("wheel", [7])
    # Wheel input can move the surrounding notebook asynchronously. Resolve
    # the mark and background at their current viewport positions before the
    # next gesture.
    a, b, c = (center(i) for i in (3, 4, 7))
    box = chart.bounding_box()
    blank = (box["x"] + 400, box["y"] + 240)
    drag(a, blank)
    check("drag-to-background", [])
    mouse.click(*b)
    drag(blank, a)
    check("drag-from-background", [])
    mouse.click(*a)
    mouse.click(b[0]+5, b[1])
    check("near-miss", [])
    mouse.click(*a)
    mouse.click(*blank)
    check("background", [])
    mouse.click(*a)
    mouse.dblclick(*b)
    check("double-click", [])
    shift_click(a)
    check("shift-from-empty", [3])
    shift_click(a)
    check("shift-last", [])
    page.touchscreen.tap(*b)
    # Capture the settled tap after Chrome removes its transient tap highlight.
    page.wait_for_timeout(400)
    check("touch-tap", [4])
    mouse.click(box["x"]+box["width"]/2, box["y"]+10)
    check("title-click", [4])
    mouse.click(box["x"]+12, box["y"]+155)
    check("axis-click", [4])
    mouse.dblclick(box["x"]+box["width"]/2, box["y"]+10)
    check("title-double-click", [])
    # Reverse the order of accumulation and cross the same mark boundary
    # twice while pressed. Chrome delivers the click to the release target.
    mouse.click(*c)
    shift_click(a)
    check("reverse-add", [3, 7])
    shift_click(c)
    check("reverse-remove", [3])
    mouse.move(*b)
    mouse.down()
    mouse.move(*blank, steps=5)
    mouse.move(*b, steps=5)
    mouse.up()
    check("drag-return", [4])
    keyboard.down("Alt")
    try:
        mouse.click(*a)
    finally:
        keyboard.up("Alt")
    check("alt-replace", [3])
    keyboard.down("Shift")
    try:
        drag(a, blank)
    finally:
        keyboard.up("Shift")
    check("shift-drag-background", [3])
    # Vega's plot starts at the zero intercept on each scale. Resolve it
    # from the two actual mark locations so the probe survives layout changes.
    def horizontal_bounds(first, second):
        rows = sample_rows()
        spacing = (second[0] - first[0]) / (rows[4]["x"] - rows[3]["x"])
        left_edge = first[0] - spacing * rows[3]["x"]
        return left_edge, left_edge + 100 * spacing

    def probe_edges(prefix, first, second, click_y):
        left_edge, right_edge = horizontal_bounds(first, second)
        for label, x in (("left", left_edge), ("right", right_edge)):
            for offset in (-1, 0, 1):
                mouse.click(*first)
                mouse.click(round(x) + offset, click_y)
                check(f"{prefix}frame-{label}-{offset:+d}")

    left, _ = horizontal_bounds(a, b)
    mouse.click(left - 2, blank[1])
    check("frame-outside-left", [3])
    mouse.click(left + 2, blank[1])
    check("frame-inside-left", [])
    probe_edges("", a, b, blank[1])
    gutter = (round(left) - 3, blank[1])
    for label, start, end in (("enter", gutter, blank), ("exit", blank, gutter)):
        mouse.click(*a)
        drag(start, end)
        check(f"drag-frame-{label}")
    mouse.click(*blank)
    check("reset-after-frame", [])
    # Reproduce the AppKit comparison's return drag with and without an
    # existing axis text range. On macOS a held press can start a native
    # text drag instead of delivering a click to the original circle.
    middle = (box["x"] + box["width"]/2, box["y"] + box["height"]/2)
    mouse.click(*b)
    check("select-before-range", [4])
    drag(a, middle)
    check("axis-range", [])
    assert results["axis-range"]["highlightedText"]
    for prefix in ("range", "clean"):
        if prefix == "clean":
            mouse.click(*middle)
            check("clean-start", [])
            assert not results["clean-start"]["highlightedText"]
        start = page.evaluate("window.replayPointerTrace.length")
        mouse.move(*b)
        mouse.down()
        check(f"{prefix}-press", [])
        page.wait_for_timeout(400)
        mouse.move(*middle)
        check(f"{prefix}-away", [])
        mouse.move(*b)
        mouse.up()
        label = f"{prefix}-return"
        check(label)
        results[label]["events"] = page.evaluate(
            "start=>window.replayPointerTrace.slice(start).map(e=>e[0])", start)
    # A fractional scale puts hits on opposite sides of a CSS pixel. Use
    # viewport coordinates after the resize and let Chrome hit-test both SVGs.
    host = chart.locator("xpath=ancestor::*[contains(@class,'surface')][1]")
    original_width = host.evaluate("e=>e.style.width")
    host.evaluate("e=>e.style.width='487px'")
    try:
        small_a, small_b = center(3), center(4)
        mouse.click(*small_a)
        check("scaled-mark", [3])
        shift_click(small_b)
        check("scaled-shift-add", [3, 4])
        mouse.click(small_b[0] + 3, small_b[1])
        check("scaled-selected-edge")
        mouse.click(small_b[0] + 6, small_b[1])
        check("scaled-miss", [])
        probe_edges("scaled-", small_a, small_b, small_a[1])
        left_edge, right_edge = horizontal_bounds(small_a, small_b)
        for side, edge in (("left", left_edge), ("right", right_edge)):
            for offset in (-0.25, 0.25, 0.75):
                mouse.click(*small_a)
                mouse.click(edge + offset, small_a[1])
                check(f"scaled-subpixel-{side}-{offset:+.2f}")
        # Probe the far stroke edges of the pinned 720x360 assay in the
        # same surface coordinates, independent of either mark's position.
        scaled = chart.bounding_box()
        for side, x, y in (("right", 715, 156), ("bottom", 420, 338.99)):
            mouse.click(*small_a)
            mouse.click(scaled["x"] + x * scaled["width"] / 720,
                        scaled["y"] + y * scaled["height"] / 360)
            check(f"scaled-stroke-{side}")
    finally:
        host.evaluate("(e,w)=>e.style.width=w", original_width)
    mouse.click(*blank)
    check("reset-after-resize", [])
    (output / f"{name}-positions.json").write_text(json.dumps(positions, indent=2) + "\n")
    return results


def check_linked_widget(page, output):
    widget = page.locator("[data-linked-life]").first
    marks = widget.locator("path[data-key]")
    buttons = widget.locator("tbody button")

    def settled(keys):
        page.wait_for_function("""keys=>{
            const {life,channel,frame}=document.querySelector('[data-linked-life]').linked;
            return life==='live' && !channel.flight && !channel.pending &&
                JSON.stringify(frame.selectedKeys)===JSON.stringify(keys);
        }""", arg=keys)
        assert buttons.evaluate_all("ns=>ns.filter(n=>n.ariaPressed==='true').map(n=>+n.dataset.key)") == keys

    def kernel(code):
        page.evaluate("""async code=>{
            const k=window.jupyterapp.shell.currentWidget.sessionContext.session.kernel;
            const reply=await k.requestExecute({code,store_history:false}).done;
            if(reply.content.status!=='ok')throw Error(reply.content.evalue);
        }""", code)

    settled([])
    # Hold one outbound state message so we can inspect the painted marks
    # before the real kernel receives anything. Then drain the normal channel.
    widget.evaluate("""e=>{
        const model=e.linked.channel.model, send=model.send;
        model.send=function(message){
            if(message.kind!=='state')return send.call(this,message);
            this.send=send;
            window.deliverSelection=()=>send.call(this,message);
        };
    }""")
    marks.nth(3).click()
    marks.nth(7).click(modifiers=["Shift"])
    page.wait_for_function("typeof window.deliverSelection==='function'")
    painted = marks.evaluate_all("ns=>ns.flatMap(n=>getComputedStyle(n).fill==='rgb(228, 87, 86)'?[+n.dataset.key]:[])")
    assert painted == [3, 7] and widget.evaluate("e=>e.linked.frame.selectedKeys") == []
    page.evaluate("window.deliverSelection()")
    settled([3, 7])
    assert "Sample 04, Sample 08" in widget.locator(".details").inner_text()
    assert page.locator("[data-linked-life]").nth(1).evaluate("e=>e.linked.frame.selectedKeys") == []
    widget.locator(".surface").evaluate("s=>s.removeAttribute('style')")
    widget.screenshot(path=output / "notebook-multiple.png")

    # A table button selects one record. Resume plot toggling from that
    # committed row, then traverse the table and check focus after a reply.
    buttons.nth(4).click(modifiers=["Shift"])
    settled([4])
    marks.nth(7).click(modifiers=["Shift"])
    settled([4, 7])
    buttons.nth(4).focus()
    page.keyboard.press("End")
    page.keyboard.press("Space")
    settled([11])
    assert buttons.nth(11).evaluate("b=>b===document.activeElement")
    page.keyboard.press("ArrowUp")
    page.keyboard.press("Enter")
    settled([10])
    marks.nth(3).click()
    marks.nth(7).click(modifiers=["Shift"])
    settled([3, 7])

    widget.locator("select").select_option("70")
    settled([7])
    buttons.first.focus()
    page.keyboard.press("Escape")
    settled([])
    page.keyboard.press("Enter")
    settled([5])
    kernel("original_binary = a.binary; a.binary = a.binary.with_name('absent-executable')")
    buttons.nth(1).click()
    page.wait_for_function("document.querySelector('[data-linked-life]').linked.life==='failed'")
    assert marks.evaluate_all("ns=>ns.filter(n=>getComputedStyle(n).fill==='rgb(228, 87, 86)').map(n=>+n.dataset.key)") == [5]
    kernel("a.binary = original_binary")
    widget.locator(".retry").click()
    settled([5])
    page.set_viewport_size({"width": 620, "height": 1100})
    widget.locator("select").select_option("0")
    settled([5])
    widget.locator('path[data-key="3"]').click()
    settled([3])
    point = widget.locator('path[data-key="1"]').bounding_box()
    x, y = point["x"] + point["width"]/2, point["y"] + point["height"]/2
    for event in ("lostpointercapture", "pointercancel"):
        page.mouse.move(x, y)
        page.mouse.down()
        if event == "lostpointercapture":
            widget.evaluate("e=>e.querySelector('.surface').setPointerCapture(e.linked.active)")
            page.mouse.move(x+1, y)
            widget.evaluate("e=>e.querySelector('.surface').releasePointerCapture(e.linked.active)")
            page.mouse.move(x+2, y)
        else:
            widget.evaluate("""e=>e.querySelector('.surface').dispatchEvent(
                new PointerEvent('pointercancel',{pointerId:e.linked.active,bubbles:true}))""")
        assert widget.evaluate("e=>e.linked.active===null")
        page.mouse.up()
        settled([3])
    return ["capture loss and synthetic pointer cancellation", "paint before kernel reply", "coalesced Shift-clicks", "independent second output",
            "table-to-plot modifiers", "keyboard reversal following kernel redraw",
            "filtered multi-selection", "table Escape and Enter", "failed render rollback and retry",
            "responsive hit testing at 620 CSS pixels"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        directory = Path(tmp)
        with notebook(directory, args.binary.resolve()) as url:
            browser = pw.chromium.launch(channel="chrome")
            context = browser.new_context(viewport={"width": 1600, "height": 1100}, device_scale_factor=2, has_touch=True)
            page = context.new_page()
            page.goto(url)
            page.wait_for_function("window.jupyterapp?.shell.currentWidget?.context?.path==='linked.ipynb'")
            page.wait_for_function("window.jupyterapp.shell.currentWidget.sessionContext.session?.kernel")
            page.evaluate("""()=>window.jupyterapp.commands.execute('notebook:run-all-cells')""")
            widget = page.locator(WIDGET).first
            widget.wait_for()
            for label in ("No", "Ignore all updates"):
                button = page.get_by_role("button", name=label, exact=True)
                if button.is_visible():
                    button.click()
            surface = widget.locator(".surface").last
            surface.scroll_into_view_if_needed()
            # Standardize only the outer capture box and align its origin to a
            # CSS pixel. The chart, event targets and live comm stay in Lab.
            surface.evaluate("""s=>{s.style.width='720px';const r=s.getBoundingClientRect();
                s.style.left=(Math.round(r.x)-r.x)+'px';s.style.top=(Math.round(r.y)-r.y)+'px';}""")
            # Render Altair in the same notebook cell and at the same origin.
            # Native browser text selection can extend into neighboring elements.
            page.add_script_tag(content=vl_convert.javascript_bundle())
            surface.evaluate("""async(s,spec)=>{
                const ref=document.createElement('div');
                ref.id="altair-reference";ref.style.cssText=s.style.cssText;
                // Match the host's keyboard focus behavior. It affects how
                // Chrome paints the chart after a click and resize.
                ref.tabIndex=s.tabIndex;
                ref.className='surface';s.before(ref);s.hidden=true;
                await vegaEmbed(ref,spec,{renderer:'svg',actions:false});
            }""", reference_chart(sample_rows()).to_dict())
            ref_chart = page.locator("#altair-reference svg")
            expected = replay(page, ref_chart, ref_chart.locator('path[aria-roledescription=circle]'),
                              args.output, "altair")
            page.locator("#altair-reference").evaluate("r=>{r.nextElementSibling.hidden=false;r.remove()}")
            chart = surface.locator("svg")
            observed = replay(page, chart, chart.locator("path[data-key]"), args.output, "moxi", expected)
            for step in expected:
                assert observed[step] == expected[step], (step, observed[step], expected[step])
            report = dict(notebook=url.split("?")[0], browser=browser.version, viewport=[1600, 1100], dpr=2,
                          gestures=observed, differentPixels={}, maxChannelDifference={},
                          linkedChecks=check_linked_widget(page, args.output),
                          captured=datetime.now(timezone.utc).isoformat(),
                          versions={p: version(p) for p in ("altair", "jupyterlab", "vl-convert-python")})
            for state in expected:
                with Image.open(args.output / f"altair-{state}.png") as a, Image.open(args.output / f"moxi-{state}.png") as b:
                    assert a.size == b.size, (state, a.size, b.size)
                    diff = ImageChops.difference(a.convert("RGB"), b.convert("RGB"))
                    colors = diff.getcolors(diff.width * diff.height)
                    report["differentPixels"][state] = sum(n for n, rgb in colors if any(rgb))
                    report["maxChannelDifference"][state] = max(max(rgb) for _, rgb in colors)
            (args.output / "results.json").write_text(json.dumps(report, indent=2) + "\n")
            print(f"{len(observed)} gesture states matched; differing pixels: {report['differentPixels']}")
            for state, count in report["differentPixels"].items():
                # Text highlight edges can vary slightly between Chrome paints.
                # Unhighlighted states must match every pixel.
                budget = 10 if observed[state]["highlightedText"] else 0
                assert count <= budget and report["maxChannelDifference"][state] <= 8, state
            browser.close()


if __name__ == "__main__":
    main()
