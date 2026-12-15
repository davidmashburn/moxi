"""Compare the AppKit PlotView and a live Altair SVG with the same pointer replay."""
import argparse
from datetime import datetime, timezone
import hashlib
from importlib.metadata import version
import io
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

import numpy as np
from PIL import Image, ImageCms
from playwright.sync_api import sync_playwright
import vl_convert

from compare_altair import ChartLayout, reference_chart
from compare_overlap import fixture as overlap_rows
from moxi_linked_notebook.widget import sample_rows


def native_capture(fixtures, output):
    here = Path(__file__).resolve().parent
    root = here.parents[1]
    with tempfile.TemporaryDirectory() as temp:
        host = Path(temp) / "host.o"
        binary = Path(temp) / "assay"
        subprocess.run([
            "clang", "-O2", "-fobjc-arc", "-fmodules", "-c",
            root / "native/tests/macos_window_replay.m", "-o", host,
        ], check=True)
        environment = [] if shutil.which("mojo") else ["pixi", "run"]
        subprocess.run([
            *environment, "bash", "scripts/build_native_demo.sh", "-I", "src",
            "-Xlinker", host, "-Xlinker", "-framework", "-Xlinker", "Cocoa",
            here / "capture_appkit.mojo", "-o", binary,
        ], cwd=root, check=True)
        sources = [
            Path(__file__).resolve(), here / "compare_altair.py", here / "capture_appkit.mojo",
            here / "linked.mojo", root / "native/tests/macos_window_replay.m",
            root / "native/macos_window.m", root / "native/macos_window_state.h",
            root / "src/moxi/event.mojo", root / "src/moxi/native_window.mojo",
            *sorted((root / "src/moxi_plot").glob("*.mojo")),
        ]
        manifest = {
            "capturedAt": datetime.now(timezone.utc).isoformat(), "macOS": platform.mac_ver()[0],
            "architecture": platform.machine(), "backend": "AppKit PlotView",
            "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip(),
            "workingSourceSha256": {str(f.relative_to(root)): hashlib.sha256(f.read_bytes()).hexdigest() for f in sources},
            "nativeBinarySha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "packages": {k: version(k) for k in ("altair", "vl-convert-python", "playwright", "pillow")},
        }
        (output / "capture.json").write_text(json.dumps(manifest, indent=2) + "\n")
        replays = {}
        for fixture, (rows, layout) in fixtures.items():
            destination = output / fixture
            destination.mkdir(parents=True, exist_ok=True)
            coords = [str(row[field]) for row in rows for field in ("x", "y")]
            run = subprocess.run([binary, fixture, str(layout.width), str(layout.height), str(layout.label_size), *coords], check=True, text=True, stdout=subprocess.PIPE,
                                 env={**os.environ, "MOXI_COHORT_CAPTURE": str(destination)})
            replays[fixture] = [line.split() for line in run.stdout.splitlines()]
            (destination / "inputs.json").write_text(json.dumps(replays[fixture], indent=2) + "\n")
    return replays


def srgb_pixels(path):
    with Image.open(path) as image:
        pixels = image.convert("RGB")
        if profile := image.info.get("icc_profile"):
            pixels = ImageCms.profileToProfile(pixels, io.BytesIO(profile), ImageCms.createProfile("sRGB"))
        return np.array(pixels, dtype=np.int16)


def compare(rows, layout, output, steps):
    results = {}
    # Measure both platforms in CSS points, then evaluate RGB in the same color space.
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="chrome")
        with Image.open(output / "moxi-initial.png") as first:
            scale = first.width / layout.width
        page = browser.new_page(viewport={"width": 980, "height": 540}, device_scale_factor=scale)
        page.set_content('<style>*{margin:0}svg{display:block}</style><div id="chart"></div>')
        page.add_script_tag(content=vl_convert.javascript_bundle())
        page.evaluate("""async spec => {
            window.chart = await vegaEmbed('#chart', spec, {renderer:'svg', actions:false});
        }""", reference_chart(rows, layout=layout).to_dict())
        page.evaluate("""() => {
            window.inputTrace = [];
            for (const type of ['mousedown','mouseup','click','dblclick','dragstart','dragend']) {
                document.addEventListener(type, e => window.inputTrace.push({
                    type, target: e.target.tagName, label: e.target.getAttribute('aria-label'),
                    detail: e.detail, shift: e.shiftKey
                }), true);
            }
        }""")
        svg = page.locator("svg")
        box = svg.bounding_box()
        info = {"browser": browser.version, "renderer": "Vega SVG", "width": layout.width,
                "height": layout.height, "labelSize": layout.label_size, "deviceScale": scale}
        (output / "layout.json").write_text(json.dumps(info, indent=2) + "\n")
        for step, x, y, down, up, shift, count, selected in steps:
            if int(shift):
                page.keyboard.down("Shift")
            page.mouse.move(box["x"] + float(x), box["y"] + float(y))
            if int(down):
                page.mouse.down(click_count=int(count))
            if int(up):
                page.mouse.up(click_count=int(count))
            if int(shift):
                page.keyboard.up("Shift")
            reference = page.evaluate("""async () => {
                await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                await window.chart.view.runAsync();
                return window.chart.view.data('sample_pick_store').flatMap(row => row.values);
            }""")
            svg.screenshot(path=output / f"altair-{step}.png")
            a = srgb_pixels(output / f"altair-{step}.png")
            b = srgb_pixels(output / f"moxi-{step}.png")
            diff = np.abs(a - b)
            native = sorted(json.loads(selected))
            results[step] = {
                "cursor": [float(x), float(y)], "native": native, "altair": sorted(reference),
                "referenceEvents": page.evaluate("inputTrace.splice(0)"),
                "referenceTextSelection": page.evaluate("getSelection().toString()"),
                "meanAbsoluteChannelError": round(float(diff.mean()), 6),
                "differentPixels": int(np.any(diff, axis=2).sum()),
                "pixels": int(diff.shape[0] * diff.shape[1]),
            }
        browser.close()
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    output = parser.parse_args().output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    fixtures = {
        "assay": (sample_rows(), ChartLayout()),
        "overlap": (overlap_rows(), ChartLayout()),
        "compact": (sample_rows(), ChartLayout(width=416, height=238, label_size=14)),
    }
    replays = native_capture(fixtures, output)
    results = {
        name: compare(rows, layout, output / name, replays[name])
        for name, (rows, layout) in fixtures.items()
    }
    (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    for fixture, steps in results.items():
        for name, r in steps.items():
            print(fixture, name, r["native"], r["altair"], r["meanAbsoluteChannelError"])
    if any(r["native"] != r["altair"] for steps in results.values() for r in steps.values()):
        raise SystemExit("Selection differs between AppKit and Altair")


if __name__ == "__main__":
    main()
