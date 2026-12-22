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


RETURN_HOLD_MS = 400
CONTROL = "release-control"


def native_capture(fixtures, output, paired):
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
            "pairedReturns": paired, "additionalReturnHoldMs": RETURN_HOLD_MS if paired else 0,
            "architecture": platform.machine(), "backend": "AppKit PlotView",
            "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip(),
            "workingSourceSha256": {str(f.relative_to(root)): hashlib.sha256(f.read_bytes()).hexdigest() for f in sources},
            "nativeBinarySha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "packages": {k: version(k) for k in ("altair", "vl-convert-python", "playwright", "pillow")},
        }
        (output / "capture.json").write_text(json.dumps(manifest, indent=2) + "\n")
        replays = {}
        for fixture, (rows, layout) in fixtures.items():
            coords = [str(row[field]) for row in rows for field in ("x", "y")]
            command = [binary, fixture, str(layout.width), str(layout.height), str(layout.label_size), *coords]
            destination = output / fixture
            primary = replay(command, destination, cancel=paired)
            control = replay(command, destination / CONTROL, cancel=False) if paired else []
            if paired and [r[:7] for r in primary] != [r[:7] for r in control]:
                raise ValueError(f"{fixture}: control pointer inputs differ")
            replays[fixture] = primary, control
    return replays


def replay(command, destination, *, cancel):
    destination.mkdir(parents=True, exist_ok=True)
    run = subprocess.run(command, check=True, text=True, stdout=subprocess.PIPE, env={
        **os.environ, "MOXI_COHORT_CAPTURE": str(destination), "MOXI_CANCEL_RETURN": str(int(cancel)),
    })
    steps = [line.split() for line in run.stdout.splitlines()]
    # Preserve the eight-column replay file consumed by other probes.
    (destination / "inputs.json").write_text(json.dumps([r[:8] for r in steps], indent=2) + "\n")
    return steps


def srgb_pixels(path):
    with Image.open(path) as image:
        pixels = image.convert("RGB")
        if profile := image.info.get("icc_profile"):
            pixels = ImageCms.profileToProfile(pixels, io.BytesIO(profile), ImageCms.createProfile("sRGB"))
        return np.array(pixels, dtype=np.int16)


def native_result(directory, record, reference_pixels):
    name = record[0]
    diff = np.abs(reference_pixels - srgb_pixels(directory / f"moxi-{name}.png"))
    return {
        "native": sorted(json.loads(record[7])),
        "nativeEvents": record[8:],
        "meanAbsoluteChannelError": round(float(diff.mean()), 6),
        "differentPixels": int(np.any(diff, axis=2).sum()),
        "pixels": int(diff.shape[0] * diff.shape[1]),
    }


def compare(rows, layout, output, steps, control):
    results = {}
    # Measure both platforms in CSS points, then evaluate RGB in the same color space.
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="chrome", headless=True)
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
            for (const type of ['pointerdown','pointerup','pointercancel','mousedown','mouseup',
                                'click','dblclick','dragstart','dragend']) {
                document.addEventListener(type, e => window.inputTrace.push({
                    type, target: e.target.tagName, label: e.target.getAttribute('aria-label'),
                    detail: e.detail, shift: e.shiftKey, trusted: e.isTrusted,
                    pointerId: e.pointerId, x: e.clientX, y: e.clientY, time: e.timeStamp
                }), true);
            }
        }""")
        svg = page.locator("svg")
        box = svg.bounding_box()
        info = {"browser": browser.version, "renderer": "Vega SVG", "width": layout.width,
                "height": layout.height, "labelSize": layout.label_size, "deviceScale": scale}
        (output / "layout.json").write_text(json.dumps(info, indent=2) + "\n")
        for i, record in enumerate(steps):
            step, x, y, down, up, shift, count = record[:7]
            if control and step in ("return-away", "clean-return-away"):
                page.wait_for_timeout(RETURN_HOLD_MS)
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
            pixels = srgb_pixels(output / f"altair-{step}.png")
            results[step] = {
                "cursor": [float(x), float(y)], "altair": sorted(reference),
                "referenceEvents": page.evaluate("inputTrace.splice(0)"),
                "referenceTextSelection": page.evaluate("getSelection().toString()"),
                **native_result(output, record, pixels),
            }
            if control:
                results[step][CONTROL] = native_result(output / CONTROL, control[i], pixels)
        browser.close()
    return results


def check_returns(fixture, steps):
    """Require both observed branches independently of agreement on selected keys."""
    def require(condition, message):
        if not condition:
            raise ValueError(f"{fixture}: {message}")

    marked = steps["to-blank-release"]["referenceTextSelection"]
    cleared = steps["clear-before-clean-return"]
    require(marked and not cleared["referenceTextSelection"] and
            [e["type"] for e in cleared["referenceEvents"]] ==
            ["pointerdown", "mousedown", "pointerup", "mouseup", "click"],
            "expected a selected axis range and a background click to clear it")
    for prefix, cancelled in (("return", True), ("clean-return", False)):
        press, away, release = [steps[f"{prefix}-{phase}"] for phase in ("press", "away", "release")]
        text = press["referenceTextSelection"]
        require(text == (marked if cancelled else "") and release["referenceTextSelection"] == text
                and (not cancelled or away["referenceTextSelection"] == text),
                f"{prefix}: unexpected text range")
        events = [r["referenceEvents"] for r in (press, away, release)]
        expected = [
            ["pointerdown", "mousedown"],
            ["dragstart", "pointercancel"] if cancelled else [],
            ["dragend"] if cancelled else ["pointerup", "mouseup", "click"],
        ]
        require([[e["type"] for e in group] for group in events] == expected,
                f"{prefix}: unexpected Chrome delivery")
        down = events[0][0]
        stream = [e for group in events for e in group]
        require(all(e["trusted"] for e in stream), f"{prefix}: untrusted event")
        # MouseEvent and DragEvent have no pointerId.
        pointers = [e for e in stream if e["type"].startswith("pointer") or e["type"] == "click"]
        require(down["pointerId"] is not None and all(e["pointerId"] == down["pointerId"] for e in pointers),
                f"{prefix}: mixed pointer stream")
        require(down["target"] == "path" and down["label"] and
                down["label"] == stream[-1]["label"] == steps["return-press"]["referenceEvents"][0]["label"],
                f"{prefix}: wrong mark target")
        dropped = [["down"], ["begin", "drag"], ["drag", "drop"]]
        native = [["down"], ["begin", "drag", "cancel"], []] if cancelled else dropped
        trial = (press, away, release)
        require([r["nativeEvents"] for r in trial] == native and
                [r[CONTROL]["nativeEvents"] for r in trial] == dropped, f"{prefix}: unexpected AppKit delivery")
        require([r["altair"] for r in trial] == [[], [], [] if cancelled else [4]] and
                [r[CONTROL]["native"] for r in trial] == [[], [], [4]], f"{prefix}: unexpected selection")

    # The dropped return selects key 4 and carries it until the next plain reset.
    differences = {name for name, r in steps.items() if r[CONTROL]["native"] != r["altair"]}
    require(differences == {"return-release", "shift-drag-press", "shift-drag-blank", "from-blank-press"},
            f"unexpected release-control differences {sorted(differences)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--paired-returns", action="store_true",
                        help="hold both returns and check cancellation against a plain release control")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    fixtures = {
        "assay": (sample_rows(), ChartLayout()),
        "overlap": (overlap_rows(), ChartLayout()),
        "compact": (sample_rows(), ChartLayout(width=416, height=238, label_size=14)),
    }
    replays = native_capture(fixtures, output, args.paired_returns)
    results = {
        name: compare(rows, layout, output / name, *replays[name])
        for name, (rows, layout) in fixtures.items()
    }
    (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    for fixture, steps in results.items():
        for name, r in steps.items():
            print(fixture, name, r["native"], r["altair"], r["meanAbsoluteChannelError"])
        if args.paired_returns:
            check_returns(fixture, steps)
    if any(r["native"] != r["altair"] for steps in results.values() for r in steps.values()):
        raise SystemExit("Selection differs between AppKit and Altair")


if __name__ == "__main__":
    main()
