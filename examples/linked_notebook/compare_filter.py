"""Compare live filtering, overlap order, and data replacement with Altair."""

import argparse
import ast
from datetime import datetime, timezone
import json
from pathlib import Path
from tempfile import TemporaryDirectory

import altair as alt
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
import vl_convert

from compare_interactions import notebook, reference_chart
from compare_overlap import Browser, run_notebook, sha256

rows = [
    dict(label=f"Threshold {y}", x=x, y=y) for x, y in [(18, 39), (40, 40), (79.55, 69.75), (80, 70)]
]
steps = [
    ("changed-four", None, None, [0, 1, 2, 3], []),
    ("select-below", "click", 0, [0, 1, 2, 3], [0]),
    ("add-equality", "shift", 1, [0, 1, 2, 3], [0, 1]),
    ("add-high", "shift", 3, [0, 1, 2, 3], [0, 1, 3]),
    ("filter-forty", "filter", 40, [1, 2, 3], [1, 3]),
    ("filter-seventy-single", "filter", 70, [3], [3]),
    ("filter-reopen", "filter", 0, [0, 1, 2, 3], [3]),
    ("reselect-returned", "shift", 1, [0, 1, 2, 3], [1, 3]),
    ("filter-empty", "filter", 100, [], []),
    ("reopen-single", "filter", 70, [3], []),
    ("select-only", "click", 3, [3], [3]),
    ("reopen-all", "filter", 0, [0, 1, 2, 3], [3]),
    ("shared-click-after-reopen", "shared", None, [0, 1, 2, 3], [2]),
    ("replace-selected-data", "replace", None, [0, 1, 2, 3], []),
    ("shared-click-after-replace", "shared", None, [0, 1, 2, 3], [3]),
]


def snapshot(mark, candidate):
    return mark.evaluate_all(
        """(marks, candidate) => {
        const key = m => candidate ? +m.dataset.key : m.__data__.datum.Sample;
        return {visible:marks.map(key), selected:marks.filter(m=>getComputedStyle(m).fill==='rgb(228, 87, 86)').map(key)};
    }""",
        candidate,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--browser", type=Browser, choices=list(Browser), default=Browser.CHROME)
    args = parser.parse_args()
    out = args.output
    out.mkdir(parents=True, exist_ok=True)
    binary = args.binary.resolve()
    with TemporaryDirectory() as tmp, sync_playwright() as pw, notebook(Path(tmp), binary) as url:
        browser = args.browser.launch(pw)
        page = browser.new_page(viewport={"width": 1600, "height": 1100}, device_scale_factor=2)
        widget, surface = run_notebook(page, url, rows)
        page.add_script_tag(content=vl_convert.javascript_bundle())
        threshold = alt.param(name="minimum_response", value=0)
        replacement = [*rows[:2], dict(rows[3], label="New high"), dict(rows[2], label="New low")]
        spec = (
            reference_chart(rows)
            .add_params(threshold)
            .transform_filter(alt.datum.Response >= threshold)
            .to_dict()
        )
        page.evaluate(
            """async spec => {
            const surface=document.querySelector('[data-linked-life] .surface');
            const ref=document.createElement('div');ref.id='filter-reference';
            ref.className='surface';ref.style.cssText=surface.style.cssText;ref.tabIndex=surface.tabIndex;
            surface.before(ref);surface.hidden=true;
            window.filterView=(await vegaEmbed(ref,spec,{renderer:'svg',actions:false})).view;
        }""",
            spec,
        )
        report = {
            "captured": datetime.now(timezone.utc).isoformat(),
            "binarySha256": sha256(binary),
            "engine": args.browser.value,
            "browser": browser.version,
            "viewport": [1600, 1100],
            "dpr": 2,
            "replacement": replacement,
            "notebook": url.split("?")[0],
            "rows": rows,
            "steps": {},
        }
        for side in ("altair", "moxi"):
            candidate = side == "moxi"
            if candidate:
                page.evaluate("""()=>{window.filterView.finalize();const r=document.querySelector('#filter-reference');
                    r.nextElementSibling.hidden=false;r.remove()}""")
            chart = surface.locator("svg") if candidate else page.locator("#filter-reference svg")
            marks = chart.locator(
                "path[data-key]" if candidate else 'path[aria-roledescription="circle"]'
            )
            for label, action, value, visible, selected in steps:
                rec = report["steps"].setdefault(label, {"action": action, "value": value})
                if action in ("shift", "click"):
                    index = snapshot(marks, candidate)["visible"].index(value)
                    marks.nth(index).click(modifiers=["Shift"] if action == "shift" else [])
                elif action == "replace":
                    if candidate:
                        page.evaluate(
                            """async rows=>{
                            const kernel=window.jupyterapp.shell.currentWidget.sessionContext.session.kernel;
                            const reply=await kernel.requestExecute({code:"a.update("+JSON.stringify(rows)+")",store_history:false}).done;
                            if(reply.content.status!=='ok')throw Error(reply.content.evalue);
                        }""",
                            replacement,
                        )
                        page.wait_for_function(
                            "document.querySelector('[data-linked-life]').linked.frame.dataVersion===3"
                        )
                    else:
                        page.evaluate(
                            """async spec=>{
                            window.filterView.finalize();
                            window.filterView=(await vegaEmbed('#filter-reference',spec,{renderer:'svg',actions:false})).view;
                        }""",
                            reference_chart(replacement).to_dict(),
                        )
                elif action == "shared":
                    target = chart.evaluate(
                        """(svg, candidate)=>{
                        const marks=[...svg.querySelectorAll(candidate?'path[data-key]':'path[aria-roledescription="circle"]')];
                        const key=m=>candidate?+m.dataset.key:m.__data__.datum.Sample;
                        const centers=[2,3].map(i=>{
                            const b=marks.find(m=>key(m)===i).getBoundingClientRect();
                            return [b.x+b.width/2,b.y+b.height/2];
                        });
                        const xy=centers[0].map((v,i)=>(v+centers[1][i])/2);
                        const keys=document.elementsFromPoint(...xy).filter(m=>marks.includes(m)).map(key);
                        const rect=svg.getBoundingClientRect();
                        return {xy,relative:[xy[0]-rect.x,xy[1]-rect.y],keys};
                    }""",
                        candidate,
                    )
                    assert target["keys"][:1] == selected, (side, label, target, selected)
                    rec[side + "Hit"] = target
                    page.mouse.click(*target["xy"])
                elif action == "filter" and candidate:
                    widget.locator("select").select_option(str(value))
                elif action == "filter":
                    # Vega's default point store retains invisible keys. The notebook
                    # contract is an intersection at a committed threshold change.
                    rec["defaultStoreAfterFilter"] = page.evaluate(
                        """async threshold=>{
                        const view=window.filterView;
                        await view.signal('minimum_response',threshold).runAsync();
                        return view.data('sample_pick_store').flatMap(t=>t.values).sort((a,b)=>a-b);
                    }""",
                        value,
                    )
                    page.evaluate(
                        """async([threshold,rows])=>{
                        const view=window.filterView;
                        await view.remove('sample_pick_store',t=>rows[t.values[0]].y<threshold).runAsync();
                    }""",
                        [value, rows],
                    )
                if candidate:
                    page.wait_for_function(
                        """([v,s])=>{
                        const w=document.querySelector('[data-linked-life]').linked;
                        return !w.channel.pending && !w.channel.flight &&
                            JSON.stringify(w.frame.rows.map(r=>r.key))===JSON.stringify(v) &&
                            JSON.stringify(w.frame.selectedKeys)===JSON.stringify(s);
                    }""",
                        arg=[visible, selected],
                    )
                page.evaluate("()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))")
                observed = snapshot(marks, candidate)
                if candidate:
                    observed["table"] = widget.locator("tbody button").evaluate_all(
                        "b=>b.map(x=>+x.dataset.key)"
                    )
                    observed["tableSelected"] = widget.locator("tbody [aria-pressed=true]").evaluate_all(
                        "b=>b.map(x=>+x.dataset.key)"
                    )
                    observed["details"] = widget.locator(".details").inner_text()
                    observed["tableText"] = widget.locator("tbody").inner_text()
                    kernel_result = page.evaluate("""async()=>{
                        const kernel=window.jupyterapp.shell.currentWidget.sessionContext.session.kernel;
                        const reply=await kernel.requestExecute({code:'',store_history:false,
                            user_expressions:{frame:"(a.frame['minimum'], [r['key'] for r in a.frame['rows']], a.frame['selectedKeys'])"}}).done;
                        return reply.content.user_expressions.frame.data['text/plain'];
                    }""")
                    minimum, krows, kselected = ast.literal_eval(kernel_result)
                    observed["kernel"] = {"minimum": minimum, "rows": krows, "selected": kselected}
                    assert (
                        krows == observed["table"] == visible
                        and kselected == observed["tableSelected"] == selected
                    )
                    if not visible:
                        assert "No records match this filter." in observed["tableText"]
                        widget.screenshot(path=out / "empty-widget.png")
                else:
                    observed["store"] = page.evaluate(
                        "()=>filterView.data('sample_pick_store').flatMap(t=>t.values).sort((a,b)=>a-b)"
                    )
                    assert observed["store"] == selected
                assert (
                    sorted(observed["visible"]) == visible and sorted(observed["selected"]) == selected
                ), (label, side, observed)
                chart.screenshot(path=out / f"{side}-{label}.png")
                rec[side] = observed
        browser.close()
    for label, *_ in steps:
        state = report["steps"][label]
        assert state["moxi"]["visible"] == state["altair"]["visible"], (label, state)
        with Image.open(out / f"altair-{label}.png") as a, Image.open(out / f"moxi-{label}.png") as b:
            diff = ImageChops.difference(a.convert("RGB"), b.convert("RGB"))
            report["steps"][label]["differentPixels"] = sum(
                n for n, c in diff.getcolors(diff.width * diff.height) if any(c)
            )
    (out / "results.json").write_text(json.dumps(report, indent=2) + "\n")
    print([(k, v["differentPixels"]) for k, v in report["steps"].items()])
    assert all(v["differentPixels"] == 0 for v in report["steps"].values())


if __name__ == "__main__":
    main()
