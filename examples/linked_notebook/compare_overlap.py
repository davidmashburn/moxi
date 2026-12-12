"""Probe native SVG hit testing of overlapping assay marks in Moxi and Altair."""

import argparse
from datetime import datetime, timezone
from enum import StrEnum
from hashlib import file_digest
from importlib.metadata import version
import json
from math import hypot
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

import vl_convert
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

from compare_interactions import HERE, WIDGET, notebook, reference_chart, sample_rows


VIEWPORT = {"width": 1600, "height": 1100}
DPR = 2
CHART_WIDTH = 720
MOXI_MARK = "path[data-key]"
ALTAIR_MARK = 'path[aria-roledescription="circle"]'
SELECTED_FILL = "rgb(228, 87, 86)"
DUPLICATE = (3, 4)
PARTIAL = (7, 8)
EDGE_OFFSET = 2.7


class Browser(StrEnum):
    CHROME = "chrome"
    FIREFOX = "firefox"
    WEBKIT = "webkit"

    def launch(self, playwright):
        if self is Browser.CHROME:
            return playwright.chromium.launch(channel=self.value)
        return getattr(playwright, self.value).launch()


def fixture():
    rows = sample_rows()
    for lower, upper in (DUPLICATE, PARTIAL):
        rows[upper].update(x=rows[lower]["x"], y=rows[lower]["y"])
    rows[PARTIAL[1]]["x"] += 0.75
    rows[0].update(x=0, y=25)
    rows[-1].update(x=100, y=78)
    return rows


def run_notebook(page, url, rows):
    page.goto(url)
    page.wait_for_function(
        "window.jupyterapp?.shell.currentWidget?.context?.path==='linked.ipynb'"
    )
    page.wait_for_function("window.jupyterapp.shell.currentWidget.sessionContext.session?.kernel")
    await_kernel = """async rows => {
        const app = window.jupyterapp;
        const session = app.shell.currentWidget.sessionContext;
        await session.ready;
        await app.commands.execute('notebook:run-all-cells');
        const code = 'a.update(' + JSON.stringify(rows) + ')';
        const reply = await session.session.kernel.requestExecute({code, store_history: false}).done;
        if (reply.content.status !== 'ok') throw Error(reply.content.evalue);
    }"""
    page.evaluate(await_kernel, rows)
    widget = page.locator(WIDGET).first
    page.wait_for_function(
        """([selector, rows]) => {
            const linked = document.querySelector(selector)?.linked;
            return linked?.frame.dataVersion > 1 &&
                linked.frame.rows.every(({key, x, y}) => x === rows[key].x && y === rows[key].y) &&
                linked.frame.rows.length === rows.length && !linked.channel.pending && !linked.channel.flight;
        }""",
        arg=[WIDGET, rows],
    )
    for label in ("No", "Ignore all updates"):
        button = page.get_by_role("button", name=label, exact=True)
        if button.is_visible():
            button.click()
    surface = widget.locator(".surface")
    # Start both replays with the output cell active. Activating it on the
    # first press can scroll WebKit between pointerdown and pointerup.
    surface.evaluate("""s => {
        const notebook = window.jupyterapp.shell.currentWidget.content;
        notebook.activeCellIndex = notebook.widgets.findIndex(cell => cell.node.contains(s));
    }""")
    surface.scroll_into_view_if_needed()
    surface.evaluate(
        """(surface, width) => {
            surface.style.width = width + 'px';
            const r = surface.getBoundingClientRect();
            surface.style.left = (Math.round(r.x) - r.x) + 'px';
            surface.style.top = (Math.round(r.y) - r.y) + 'px';
        }""",
        CHART_WIDTH,
    )
    return widget, surface


def mark_geometry(chart, selector):
    return chart.evaluate(
        """(chart, selector) => {
            const origin = chart.getBoundingClientRect();
            return Array.from(chart.querySelectorAll(selector), mark => {
                const box = mark.getBoundingClientRect();
                return {
                    key: Number(mark.dataset.key ?? mark.__data__?.datum?.Sample),
                    center: [box.x + box.width / 2 - origin.x, box.y + box.height / 2 - origin.y],
                    width: box.width,
                };
            });
        }""",
        selector,
    )


def gesture_points(geometry):
    marks = {mark["key"]: mark for mark in geometry}
    lower_duplicate, upper_duplicate = (marks[key]["center"] for key in DUPLICATE)
    lower_partial, upper_partial = (marks[key]["center"] for key in PARTIAL)
    dx, dy = (upper - lower for lower, upper in zip(lower_partial, upper_partial))
    distance = hypot(dx, dy)
    radius = marks[PARTIAL[0]]["width"] / 2
    if hypot(*(upper - lower for lower, upper in zip(lower_duplicate, upper_duplicate))) > 0.01:
        raise RuntimeError("Exact duplicate marks do not share a rendered center")
    if not radius < distance < radius * 2 or not EDGE_OFFSET < radius:
        raise RuntimeError(f"Partial pair is unsuitable for an edge/overlap probe: {distance=}, {radius=}")
    offset = [EDGE_OFFSET * d / distance for d in (dx, dy)]
    return {
        "left-overflow": [marks[0]["center"][0] - 1.75, marks[0]["center"][1]],
        "right-overflow": [marks[max(marks)]["center"][0] + 1.75, marks[max(marks)]["center"][1]],
        "duplicate-center": lower_duplicate,
        "partial-shared": [(a + b) / 2 for a, b in zip(lower_partial, upper_partial)],
        "partial-lower-edge": [x - d for x, d in zip(lower_partial, offset)],
        "partial-upper-edge": [x + d for x, d in zip(upper_partial, offset)],
    }


def hit_stack(chart, selector, point):
    return chart.evaluate(
        """(chart, [selector, point]) => {
            const marks = new Set(chart.querySelectorAll(selector));
            return document.elementsFromPoint(...point).flatMap(mark => {
                return marks.has(mark) ? [Number(mark.dataset.key ?? mark.__data__.datum.Sample)] : [];
            });
        }""",
        [selector, point],
    )


def replay(page, chart, selector, points, output, name, *, widget=None, selection_store=None):
    gestures = (
        ("baseline", None, None),
        ("duplicate-click", "duplicate-center", "click"),
        ("duplicate-shift-toggle", "duplicate-center", "shift"),
        ("duplicate-double-click", "duplicate-center", "double"),
        ("partial-shared-click", "partial-shared", "click"),
        ("partial-add-lower-edge", "partial-lower-edge", "shift"),
        ("partial-remove-upper-edge", "partial-upper-edge", "shift"),
        ("partial-reclick-shared", "partial-shared", "click"),
        ("left-overflow-click", "left-overflow", "click"),
        ("right-overflow-add", "right-overflow", "shift"),
        ("left-overflow-remove", "left-overflow", "shift"),
    )
    results = {}
    for label, location, action in gestures:
        box = chart.bounding_box()
        targets = {
            key: [box[axis] + value for axis, value in zip(("x", "y"), point)]
            for key, point in points.items()
        }
        hits = {key: hit_stack(chart, selector, point) for key, point in targets.items()}
        if action == "double":
            page.mouse.dblclick(*targets[location])
        elif action:
            if action == "shift":
                page.keyboard.down("Shift")
            try:
                page.mouse.click(*targets[location])
            finally:
                if action == "shift":
                    page.keyboard.up("Shift")
        page.evaluate("() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
        painted = chart.locator(selector).evaluate_all(
            """(marks, fill) => marks.flatMap(mark => getComputedStyle(mark).fill === fill ?
                [Number(mark.dataset.key ?? mark.__data__.datum.Sample)] : []).sort((a,b) => a-b)""",
            SELECTED_FILL,
        )
        state = dict(action=action, point=location, hitStacksBefore=hits, painted=painted)
        if widget is not None:
            page.wait_for_function(
                """selector => {
                    const linked = document.querySelector(selector)?.linked;
                    return linked && !linked.channel.pending && !linked.channel.flight;
                }""",
                arg=WIDGET,
            )
            state.update(widget.evaluate(
                """widget => ({
                    committed: widget.linked.frame.selectedKeys,
                    table: Array.from(widget.querySelectorAll('tbody [aria-pressed=true]'),
                        button => Number(button.dataset.key)),
                    status: widget.querySelector('.status').textContent,
                })"""
            ))
        else:
            state["committed"] = page.evaluate(
                "name => window.overlapVega.data(name).flatMap(tuple => tuple.values).sort((a,b) => a-b)",
                selection_store,
            )
        screenshot = f"{name}-{label}.png"
        chart.screenshot(path=output / screenshot, animations="disabled")
        state["screenshot"] = screenshot
        results[label] = state
    return results


def differences(output, altair, moxi):
    comparison = {}
    for label, expected in altair.items():
        observed = moxi[label]
        with (
            Image.open(output / expected["screenshot"]) as left,
            Image.open(output / observed["screenshot"]) as right,
        ):
            if left.size == right.size:
                diff = ImageChops.difference(left.convert("RGB"), right.convert("RGB"))
                pixels = sum(count for count, rgb in diff.getcolors(diff.width * diff.height) if any(rgb))
            else:
                pixels = None
        comparison[label] = {
            "selectionMatches": expected["painted"] == expected["committed"] ==
                observed["painted"] == observed["committed"] == observed["table"],
            "hitStackMatches": expected["hitStacksBefore"] == observed["hitStacksBefore"],
            "differentPixels": pixels,
            "imageSizes": [left.size, right.size],
        }
    return comparison


def sha256(path):
    with path.open("rb") as file:
        return file_digest(file, "sha256").hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--browser", type=Browser, choices=list(Browser), default=Browser.CHROME)
    args = parser.parse_args()
    binary = args.binary.resolve()
    if not binary.is_file():
        parser.error(f"Missing linked notebook binary: {binary}")
    args.output.mkdir(parents=True, exist_ok=True)
    rows = fixture()
    with TemporaryDirectory() as tmp, sync_playwright() as pw, notebook(Path(tmp), binary) as url:
        browser = args.browser.launch(pw)
        page = browser.new_page(viewport=VIEWPORT, device_scale_factor=DPR)
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error).replace(url, url.split("?")[0])))
        widget, surface = run_notebook(page, url, rows)
        moxi_chart = surface.locator("svg")
        moxi_geometry = mark_geometry(moxi_chart, MOXI_MARK)
        gesture_points(moxi_geometry)
        page.add_script_tag(content=vl_convert.javascript_bundle())
        spec = reference_chart(rows).to_dict()
        surface.evaluate(
            """async (surface, spec) => {
                const reference = document.createElement('div');
                reference.id = 'altair-reference';
                reference.tabIndex = surface.tabIndex;
                reference.style.cssText = surface.style.cssText;
                reference.className = 'surface';
                surface.before(reference);
                surface.hidden = true;
                const {view} = await vegaEmbed(reference, spec, {renderer: 'svg', actions: false});
                window.overlapVega = view;
            }""",
            spec,
        )
        altair_chart = page.locator("#altair-reference svg")
        altair_geometry = mark_geometry(altair_chart, ALTAIR_MARK)
        points = gesture_points(altair_geometry)
        altair = replay(page, altair_chart, ALTAIR_MARK, points, args.output, "altair",
                        selection_store=spec["params"][0]["name"] + "_store")
        page.locator("#altair-reference").evaluate(
            """reference => {
                window.overlapVega.finalize();
                reference.nextElementSibling.hidden = false;
                reference.remove();
            }"""
        )
        moxi = replay(page, moxi_chart, MOXI_MARK, points, args.output, "moxi", widget=widget)
        widget.screenshot(path=args.output / "moxi-linked-final.png")
        browser_version = browser.version
        browser.close()

    comparison = differences(args.output, altair, moxi)
    paths = (Path(__file__), HERE / "compare_interactions.py", HERE / "compare_altair.py",
             HERE / "linked.ipynb", HERE / "linked.mojo",
             HERE / "moxi_linked_notebook/widget.mjs", HERE / "moxi_linked_notebook/widget.py")
    report = dict(
        captured=datetime.now(timezone.utc).isoformat(),
        notebook=url.split("?")[0],
        engine=args.browser.value,
        browser=browser_version,
        viewport=VIEWPORT,
        dpr=DPR,
        versions={package: version(package) for package in
                  ("altair", "jupyterlab", "playwright", "vl-convert-python")},
        revision=subprocess.check_output(
            ["git", "-C", str(HERE), "rev-parse", "HEAD"], text=True
        ).strip(),
        sourceSha256={str(path.resolve().relative_to(HERE)): sha256(path) for path in paths},
        binarySha256=sha256(binary),
        rows=rows,
        points=points,
        geometry={"altair": altair_geometry, "moxi": moxi_geometry},
        altair=altair,
        moxi=moxi,
        comparison=comparison,
        browserErrors=errors,
    )
    (args.output / "results.json").write_text(json.dumps(report, indent=2) + "\n")
    for label, state in comparison.items():
        print(f"{label:27} Altair {str(altair[label]['committed']):8} "
              f"Moxi {str(moxi[label]['committed']):8} {state['differentPixels']} differing pixels")

    failed = [label for label, state in comparison.items()
              if not state["selectionMatches"] or not state["hitStackMatches"] or state["differentPixels"] != 0]
    if failed or errors:
        raise SystemExit(f"Failed checkpoints: {failed}. Browser errors: {errors}")


if __name__ == "__main__":
    main()
