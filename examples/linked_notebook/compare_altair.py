"""Capture the same assay chart from the Mojo binary and an Altair reference."""
import argparse
import json
import subprocess
from dataclasses import dataclass
from pathlib import Path

import altair as alt
import numpy as np
from PIL import Image
from playwright.sync_api import sync_playwright
import vl_convert

from moxi_linked_notebook.widget import render, sample_rows


@dataclass(frozen=True)
class ChartLayout:
    width: int = 720
    height: int = 360
    title: str = "Assay response by dose"
    label_size: int = 10


def reference_chart(rows, selected=-1, domains=((0, 100), (0, 100)), mark="#4c78a8", layout=ChartLayout()):
    values = [dict(Dose=row["x"], Response=row["y"], Sample=i) for i, row in enumerate(rows)]
    initial = {"value": [{"Sample": selected}]} if selected >= 0 else {}
    pick = alt.selection_point(name="sample_pick", fields=["Sample"], empty=False, **initial)
    chart = alt.Chart(alt.Data(values=values))
    if layout.title:
        chart = chart.properties(title=layout.title)
    return chart.mark_circle().encode(
        x=alt.X("Dose:Q", scale=alt.Scale(domain=domains[0]), title=None),
        y=alt.Y("Response:Q", scale=alt.Scale(domain=domains[1]), title=None),
        color=alt.condition(pick, alt.value("#e45756"), alt.value(mark)),
        size=alt.condition(pick, alt.value(160), alt.value(30)),
    ).add_params(pick).properties(
        width=layout.width, height=layout.height, autosize=alt.AutoSizeParams(type="fit", contains="padding"),
    ).configure_axis(labelFontSize=layout.label_size)


def capture(page, destination, surface="svg"):
    page.locator(surface).screenshot(path=destination)
    with Image.open(destination) as grab:
        return np.array(grab.convert("RGB"))


def compare_canvas(reference, output, spec, signed_geometry, signed_click):
    """Compare the canvas scenegraph and pixels with the signed SVG fixture."""
    report = {}
    reference.evaluate("""async spec => {
        window.current.finalize();
        window.current = await vegaEmbed('#chart', spec, {renderer:'canvas', actions:false});
    }""", spec)
    symbols = reference.evaluate("""() => {
        function symbols(item) {
            if (item.marktype === 'symbol') return item.items;
            for (const child of item.items || []) {
                const found = symbols(child);
                if (found) return found;
            }
        }
        return symbols(window.current.view.scenegraph().root).map(
            item => ({key:item.datum.Sample, x:item.x, y:item.y, size:item.size, fill:item.fill}));
    }""")
    origin = reference.evaluate("window.current.view.origin()")
    padding = reference.evaluate("window.current.view.padding()")
    report["canvasGeometry"] = []
    for symbol, point in zip(symbols, signed_geometry, strict=True):
        x = symbol["x"] + origin[0] + padding["left"]
        y = symbol["y"] + origin[1] + padding["top"]
        report["canvasGeometry"].append({
            "key": symbol["key"], "centerErrorCssPx": float(np.hypot(x-point["x"], y-point["y"])),
            "diameterErrorCssPx": float(abs(np.sqrt(symbol["size"])-point["diameter"])),
            "canvasFill": symbol["fill"], "moxiFill": point["fill"]})
    assert max(p["centerErrorCssPx"] for p in report["canvasGeometry"]) < 0.001
    assert max(p["diameterErrorCssPx"] for p in report["canvasGeometry"]) < 0.001
    for state in ("initial", "selected"):
        if state == "selected":
            # Reuse the viewport coordinate from the corresponding SVG.
            reference.mouse.click(*signed_click)
            reference.wait_for_function("""() => window.current.view.data('sample_pick_store').some(
                tuple => tuple.values[0] === 3)""")
        a = capture(reference, output / f"altair-canvas-{state}.png", "canvas")
        with Image.open(output / f"moxi-signed-{state}.png") as candidate:
            b = np.asarray(candidate.convert("RGB"))
        diff = np.abs(a.astype(int) - b.astype(int))
        different = np.any(diff, axis=2)
        ys, xs = np.where(different)
        report[f"canvas-{state}"] = {
            "differentPixels": int(different.sum()), "maxChannelDifference": int(diff.max()),
            "differenceBoundsDevicePx": [int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())]
            if xs.size else None,
            "meanAbsoluteChannelDifference": float(diff.mean()),
        }
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--domain-binary", type=Path, help="compiled compare_domain.mojo for additional fixtures")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    rows = sample_rows()
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="chrome")
        page = browser.new_page(viewport={"width": 980, "height": 540}, device_scale_factor=2)
        reference = browser.new_page(viewport={"width": 980, "height": 540}, device_scale_factor=2)
        reference.set_content('<style>*{margin:0}svg{display:block}</style><div id="chart"></div>')
        reference.add_script_tag(content=vl_convert.javascript_bundle())
        fixtures = [("", rows, ((0, 100), (0, 100)), "#4c78a8")]
        if args.domain_binary:
            domains = ((-0.03, 0.03), (25, 35))
            points = [dict(x=x, y=y) for x, y in
                      [(-0.025, 26), (-0.0125, 31), (0, 30), (0.0175, 34), (0.0275, 28)]]
            fixtures.extend([("signed-", points, domains, "#4c78a8"),
                             ("green-", points, domains, "#54a24b"),
                             ("transposed-", [dict(x=p["y"], y=p["x"]) for p in points],
                              domains[::-1], "#4c78a8")])
            fixtures.extend([("compact-", points, domains, "#4c78a8"),
                             ("large-type-", points, domains, "#4c78a8")])
            fixtures.extend([
                ("small-", [dict(x=x*1e-8, y=y) for x, y in
                            [(1.5, 15960), (2.5, 16030), (3.5, 15980), (5.5, 16020), (6.5, 16000)]],
                 ((1e-8, 7e-8), (15950, 16050)), "#4c78a8"),
                ("large-offset-", [dict(x=1_000_000_000+x, y=y*1e-8) for x, y in
                                   [(-192, -2.5), (-64, 1.0), (64, -1.5), (192, 2), (320, 0.5)]],
                 ((999_999_744, 1_000_000_384), (-3e-8, 3e-8)), "#4c78a8"),
                ("exponent-", [dict(x=x*1e21, y=y) for x, y in
                               [(1.1, 10), (1.25, 70), (1.5, 25), (1.75, 80), (1.9, 45)]],
                 ((1e21, 2e21), (0, 100)), "#4c78a8"),
                ("edge-", [dict(x=x, y=y) for x, y in
                           [(0, 25), (-0.35, 48), (50, 60), (100, 78), (100.35, 36)]],
                 ((0, 100), (0, 100)), "#4c78a8"),
                ("precision-cap-", [dict(x=x*1e-22, y=y) for x, y in
                                    [(-2.5, 10), (-1.25, 70), (0, 25), (1.75, 80), (2.75, 45)]],
                 ((-3e-22, 3e-22), (0, 100)), "#4c78a8"),
            ])
        layouts = {"compact-": ChartLayout(416, 238, ""),
                   "large-type-": ChartLayout(834, 427, label_size=14)}
        report = {}
        wrong_selection = []
        for prefix, data, domains, mark in fixtures:
            layout = layouts.get(prefix, ChartLayout())
            spec = reference_chart(data, domains=domains, mark=mark, layout=layout).to_dict()
            reference.evaluate("""async spec => {
                if (window.current) window.current.finalize();
                window.current = await vegaEmbed('#chart', spec, {renderer:'svg', actions:false});
            }""", spec)
            states = [("initial", -1), ("selected", 3)]
            if prefix == "edge-":
                states.append(("preselected", 3))
            for state, key in states:
                name = prefix + state
                selected = str(key)
                if state == "preselected":
                    initial_spec = reference_chart(data, selected=key, domains=domains, mark=mark, layout=layout)
                    reference.evaluate("""async spec => {
                        window.current.finalize();
                        window.current = await vegaEmbed('#chart', spec, {renderer:'svg', actions:false});
                    }""", initial_spec.to_dict())
                elif key >= 0:
                    target = reference.locator(".mark-symbol path").nth(key)
                    box = target.bounding_box()
                    x, y = round(box["x"] + box["width"] / 2), round(box["y"] + box["height"] / 2)
                    if prefix == "signed-":
                        signed_click = (x, y)
                    reference.mouse.click(x, y)
                    reference.wait_for_function("""key => document.querySelectorAll('.mark-symbol path')[key]
                        .getAttribute('fill') === '#e45756'""", arg=key)
                    if prefix:
                        page.locator("svg").evaluate("""svg => svg.addEventListener('click', event => {
                            window.fixtureClick = [event.clientX, event.clientY];
                        }, {once:true})""")
                        page.mouse.click(x, y)
                        sx, sy = page.evaluate("window.fixtureClick")
                        selected = f"@{sx},{sy}"
                a = capture(reference, args.output / f"altair-{name}.png")
                if prefix:
                    coords = [str(row[k]) for row in data for k in ("x", "y")]
                    palette = "green" if mark == "#54a24b" else "default"
                    svg = subprocess.check_output([args.domain_binary.resolve(),
                        *map(str, (*domains[0], *domains[1], selected)), palette, str(layout.width), str(layout.height),
                        str(layout.label_size), layout.title, *coords], text=True)
                else:
                    svg = render(args.binary.resolve(), data, selected=key)["svg"]
                page.set_content('<style>*{margin:0}svg{display:block}</style>' + svg)
                if key >= 0 and prefix:
                    marks = page.locator("svg g[clip-path] path")
                    if marks.nth(key).evaluate("m => getComputedStyle(m).fill") != "rgb(228, 87, 86)":
                        wrong_selection.append(name)
                if name == "signed-initial":
                    signed_spec = spec
                    signed_geometry = page.locator("svg g[clip-path] path").evaluate_all("""marks =>
                        marks.map(m => {const b=m.getBBox(), t=m.getCTM(); return {
                            x:t.e, y:t.f, diameter:b.width, fill:getComputedStyle(m).fill};})""")
                b = capture(page, args.output / f"moxi-{name}.png")
                equal = np.all(a == b, axis=2)
                ink = (a.min(axis=2) < 250) | (b.min(axis=2) < 250)
                report[name] = {"differentPixels": int(np.count_nonzero(~equal)),
                                "pixels": equal.size, "inkMatch": float(equal[ink].mean())}
                print(name, report[name])
        if args.domain_binary:
            report.update(compare_canvas(reference, args.output, signed_spec, signed_geometry, signed_click))
        (args.output / "comparison.json").write_text(json.dumps(report, indent=2) + "\n")
        browser.close()
        if wrong_selection:
            raise AssertionError(f"Moxi click missed the selected reference mark in {wrong_selection}")


if __name__ == "__main__":
    main()
