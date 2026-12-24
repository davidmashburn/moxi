"""Exercise the built offline consumer. Pass --capture to refresh the gallery."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import platform
from pathlib import Path
import subprocess
import sys

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PAGE = ROOT / "dist/compose-worlds/index.html"
GALLERY = HERE / "evidence/compose-worlds"


def exercise(page, capture):
    def loc(name):
        return page.locator("#" + name)

    def pixels(name):
        data = loc(name).evaluate("canvas => canvas.toDataURL()")
        return hashlib.sha256(data.encode()).hexdigest()

    def replay(number):
        page.get_by_role("button", name=f"Replay trial {number}", exact=True).click()

    rule, season = loc("rule"), loc("season")
    origin = pixels("reference")
    assert rule.input_value() == "50" and pixels("branch") == origin
    capture("initial", "initial", "Identical beds at season zero", "Open the app.",
            "All branches inherit 50% and the initial maps match.")
    rule.press("End")
    assert season.is_disabled() and pixels("branch") == origin
    capture("edit", "interaction", "Local midpoint", "Press End on North’s midpoint.",
            "Only North uses a 100% local midpoint.")
    loc("compare").click()
    result, reference = pixels("branch"), pixels("reference")
    assert reference != result and reference != origin
    assert "21.11% grazers" in loc("branchStats").inner_text()
    capture("result", "result", "Season 12 comparison", "Run comparison.",
            "North has 21.11% grazers with the original 50% reference.")
    season.press("Home")
    assert pixels("branch") == pixels("reference") == origin
    season.press("ArrowRight")
    assert pixels("branch") != origin
    loc("reset").click()
    assert rule.input_value() == "50" and pixels("branch") == origin
    capture("reset", "recovery", "Reset the beds", "Reset beds.",
            "The original rule returns and trial 1 remains available.")
    loc("prediction").select_option("equal")
    loc("compare").click()
    assert "Prediction matched" in loc("status").inner_text()
    assert pixels("branch") == reference
    replay(1)
    assert rule.input_value() == "100" and loc("prediction").input_value() == "more"
    assert pixels("reference") == reference and pixels("branch") == result
    capture("replay", "result", "Replay the first trial", "Replay trial 1 after recording trial 2.",
            "The first trial restores its maps, rule and prediction.")
    replay(2)
    assert pixels("branch") == reference
    shared = loc("shared")
    shared.press("ArrowRight")
    for name in ("North", "East", "South"):
        loc("active").select_option(name)
        assert rule.input_value() == "60" and loc("inherit").is_disabled()
        loc("compare").click()
        assert pixels("reference") == pixels("branch") != reference
    loc("active").select_option("East")
    rule.press("End")
    loc("active").select_option("North")
    rule.press("Home")
    shared.press("ArrowRight")
    before = loc("settings").inner_text()
    assert before == "North 0% (local) · East 100% (local) · South 70% (shared)"
    loc("active").select_option("East")
    loc("compare").click()
    before_maps = pixels("reference"), pixels("branch")
    loc("promote").click()
    promoted = loc("settings").inner_text()
    assert promoted == "North 0% (local) · East 100% (shared) · South 100% (shared)"
    loc("compare").click()
    assert pixels("reference") == pixels("branch") == before_maps[1]
    capture("promotion", "result", "East promoted to shared", "Promote East and compare.",
            "South follows East to 100%. North retains its local 0%.")
    replay(1)
    assert pixels("reference") == reference and pixels("branch") == result
    replay(7)
    assert loc("settings").inner_text() == promoted
    loc("undo").click()
    assert loc("settings").inner_text() == before and loc("undo").is_disabled()
    loc("compare").click()
    assert (pixels("reference"), pixels("branch")) == before_maps
    assert loc("history").locator("li").count() == 8
    capture("undo", "recovery", "Restore branch ownership", "Replay the promoted trial and undo promotion.",
            "The shared 70% and both local overrides return with the prior trial’s maps.")

    formula = loc("formula")
    loc("curve").press("Enter")
    state = """e => [document.activeElement === e, e.value,
                     e.selectionStart, e.selectionEnd, e.selectionDirection]"""
    assert formula.evaluate(state)[:4] == [True, "knots(0, 100, 100)", 9, 12]
    page.keyboard.insert_text("30")
    draft = "knots(0, 30, 100)"
    for keys, bounds in [([], [11, 11, "forward"]),
                         (["Shift+ArrowLeft"] * 2, [9, 11, "backward"]),
                         (["ArrowLeft", "Shift+ArrowRight"], [9, 10, "forward"])]:
        for key in keys:
            formula.press(key)
        saved = formula.evaluate(state)
        assert saved[:4] == [True, draft, *bounds[:2]]
        if bounds[0] != bounds[1]:
            assert saved[4] == bounds[2]
        formula.press("Tab")
        page.keyboard.press("Tab")
        page.keyboard.press("Enter")
        assert loc("back").evaluate("e => document.activeElement === e")
        capture("definition", "interaction", "Inspect the feeding knots", "Edit the midpoint and open Knot definition.",
                "Keyboard focus moves into the definition dialog.")
        loc("back").press("Enter")
        page.wait_for_function("document.activeElement.id === 'formula'")
        assert formula.evaluate(state) == saved
        if saved[4] == "backward":
            capture("formula", "recovery", "Resume the draft", "Return from the definition.",
                    "The edited text and backward selection of 30 return to the focused editor.")
    loc("apply").click()
    loc("compare").click()
    assert rule.input_value() == "30" and pixels("branch") != before_maps[1]
    assert loc("history").locator("li").count() == 9
    loc("curve").click()
    formula.fill("knots(0, 33, 100)")
    loc("apply").click()
    assert formula.input_value() == "knots(0, 33, 100)" and rule.input_value() == "30"
    assert "steps of ten" in loc("formulaError").inner_text()
    assert loc("history").locator("li").count() == 9
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.reload()
    assert pixels("branch") == origin and loc("history").locator("li").count() == 0


def prediction_draft(page):
    """Prediction changes must neither discard nor apply an unfinished formula."""
    def loc(name):
        return page.locator("#" + name)

    page.reload()
    formula = loc("formula")
    loc("curve").press("Enter")
    page.keyboard.insert_text("30")
    formula.press("Shift+ArrowLeft")
    formula.press("Shift+ArrowLeft")
    selection = "e => [e.value, e.selectionStart, e.selectionEnd, e.selectionDirection]"
    draft = formula.evaluate(selection)
    assert draft == ["knots(0, 30, 100)", 9, 11, "backward"]
    loc("prediction").select_option("fewer")
    assert formula.is_visible() and formula.evaluate(selection) == draft
    assert loc("season").is_disabled() and loc("rule").input_value() == "50"
    loc("compare").press("Enter")
    assert loc("history").locator("li").count() == 0
    assert formula.evaluate("e => document.activeElement === e")
    assert formula.evaluate(selection) == draft
    assert "Apply" in loc("formulaError").inner_text()
    loc("apply").click()
    loc("compare").click()
    assert "Midpoint 30% · Predicted fewer" in loc("history").inner_text()

    loc("promote").click()
    loc("curve").click()
    formula.fill("knots(0, 33, 100)")
    loc("apply").click()
    loc("prediction").select_option("equal")
    assert formula.is_visible() and formula.input_value() == "knots(0, 33, 100)"
    assert "steps of ten" in loc("formulaError").inner_text()
    loc("compare").click()
    assert loc("history").locator("li").count() == 1
    loc("discard").press("Enter")
    assert formula.is_hidden() and loc("curve").evaluate("e => document.activeElement === e")
    loc("compare").click()
    assert "Shared 30% · Midpoint 30% · Predicted equal" in loc("history").inner_text()
    loc("undo").click()
    assert loc("shared").input_value() == "50" and loc("rule").input_value() == "30"
    loc("curve").click()
    formula.fill("knots(0, 70, 100)")
    loc("active").select_option("East")
    loc("curve").click()
    assert formula.input_value() == "knots(0, 50, 100)"
    page.get_by_role("button", name="Replay trial 1", exact=True).click()
    assert formula.is_hidden() and loc("rule").input_value() == "30"
    assert loc("prediction").input_value() == "fewer"


def canvas_hash(page):
    pixels = page.locator("canvas").evaluate_all("nodes => nodes.map(c => c.toDataURL()).join('|')")
    return hashlib.sha256(pixels.encode()).digest()


def history_return(page):
    """Back can restore native controls independently of the in-memory trial."""
    def value(name):
        return page.locator("#" + name).input_value()

    page.reload()
    origin = canvas_hash(page)
    page.locator("#active").select_option("East")
    page.locator("#prediction").select_option("fewer")
    page.locator("#shared").press("End")
    page.locator("#rule").press("Home")
    page.locator("#compare").click()
    page.locator("#season").press("ArrowLeft")
    previous = canvas_hash(page)
    assert previous != origin
    page.evaluate("window.addEventListener('pageshow', e => window.resumed = e.persisted)")
    page.goto("about:blank")
    page.go_back()
    page.wait_for_selector("#branchName")
    resumed = page.evaluate("window.resumed === true")
    assert page.locator("#history li").count() == int(resumed)
    assert canvas_hash(page) == (previous if resumed else origin)
    assert page.locator("#branchName").inner_text() == value("active")
    assert page.locator("#sharedValue").inner_text() == value("shared") + "%"
    assert page.locator("#value").inner_text() == value("rule") + "%"
    assert page.locator("#seasonValue").inner_text() == value("season")
    assert value("season") == ("11" if resumed else "0")
    assert (value("shared"), value("rule")) == (("100", "0") if resumed else ("50", "50"))
    assert page.locator("#season").is_enabled() == resumed
    expected = (f"{value('active')} · Shared {value('shared')}% · "
                f"Midpoint {value('rule')}% · Predicted {value('prediction')} · ")
    page.locator("#compare").click()
    assert page.locator("#history li").count() == 1 + int(resumed)
    assert page.locator("#history li").last.inner_text().startswith(expected)


def replay_sweep(page):
    """Record every season of each allowed midpoint, then reopen rows out of order."""
    rule, season = page.locator("#rule"), page.locator("#season")

    def trajectory():
        status = page.locator("#status").inner_text()
        season.press("Home")
        frames = []
        for index in range(13):
            if index:
                season.press("ArrowRight")
            assert season.input_value() == str(index)
            frames.append(canvas_hash(page))
        return status, frames

    recorded = []
    rule.press("Home")
    for index in range(11):
        if index:
            rule.press("ArrowRight")
        page.locator("#prediction").select_option(["more", "fewer", "equal"][index % 3])
        page.locator("#compare").click()
        recorded.append(trajectory())
    for index in [10, 0, 9, 1, 8, 2, 7, 3, 6, 4, 5]:
        page.get_by_role("button", name=f"Replay trial {index + 1}", exact=True).click()
        assert rule.input_value() == str(index * 10)
        assert trajectory() == recorded[index]
    assert page.locator("#history li").count() == 11


def promotion_replay(page):
    """Resume and undo a promotion sequence from different historical trials."""
    active, rule, season = (page.locator(f"#{name}") for name in ("active", "rule", "season"))
    undo, promote = page.locator("#undo"), page.locator("#promote")
    prediction = page.locator("#prediction")
    names = ("North", "East", "South")
    states = [
        (50, (0, 100, 30)),
        (100, (0, None, 30)),
        (30, (0, None, None)),
        (0, (None, None, None)),
    ]
    trials = [
        ("East", "more"), ("South", "fewer"), ("North", "fewer"), ("East", "equal"),
    ]

    def assert_settings(index, owner):
        shared, overrides = states[index]
        assert page.locator("#shared").input_value() == str(shared)
        summary = " · ".join(
            f"{name} {shared}% (shared)" if value is None else f"{name} {value}% (local)"
            for name, value in zip(names, overrides)
        )
        assert page.locator("#settings").inner_text() == summary
        assert active.input_value() == owner
        override = overrides[names.index(owner)]
        assert rule.input_value() == str(shared if override is None else override)
        assert promote.is_disabled() == (override is None)
        assert undo.is_disabled() == (index == 0)

    def comparison():
        assert season.input_value() == "12" and season.is_enabled()
        status = page.locator("#status").inner_text()
        final_frame = canvas_hash(page)
        season.press("Home")
        for _ in range(4):
            season.press("ArrowRight")
        assert season.input_value() == "4"
        return status, final_frame, canvas_hash(page)

    recorded = []

    def record(index):
        owner, predicted = trials[index]
        active.select_option(owner)
        prediction.select_option(predicted)
        page.locator("#compare").click()
        assert_settings(index, owner)
        recorded.append(comparison())

    def visit(index):
        page.get_by_role("button", name=f"Replay trial {index + 1}", exact=True).click()
        owner, predicted = trials[index]
        assert_settings(index, owner)
        assert prediction.input_value() == predicted
        assert comparison() == recorded[index]

    rule.press("Home")
    active.select_option("East")
    rule.press("End")
    active.select_option("South")
    for _ in range(2):
        rule.press("ArrowLeft")
    record(0)
    for index, promoter in enumerate(("East", "South", "North"), start=1):
        active.select_option(promoter)
        promote.click()
        record(index)
        visit(0)
        visit(index)

    visit(1)
    undo.click()
    assert_settings(0, "South")
    # Each visit needs an independent stack, even after consuming all three undos.
    for owner in names:
        visit(3)
        active.select_option(owner)
        for index in (2, 1, 0):
            undo.click()
            assert_settings(index, owner)
            assert season.is_disabled() and season.input_value() == "0"
    visit(2)
    undo.click()
    assert_settings(1, "North")
    rule.press("ArrowRight")
    assert undo.is_disabled()
    for index in (3, 0, 2, 1):
        visit(index)
    assert page.locator("#history li").count() == len(trials)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--capture", action="store_true")
    args = parser.parse_args()
    subprocess.run([sys.executable, HERE / "build.py"], check=True)
    if args.capture:
        dirty = subprocess.check_output(
            ["git", "status", "--porcelain", "--", "examples/compose-worlds",
             ":(exclude)examples/compose-worlds/evidence"], cwd=ROOT, text=True)
        if dirty:
            parser.error("Commit the tested example source before stamping its gallery revision.")
    slides = []
    with sync_playwright() as driver:
        browser = driver.chromium.launch(channel="chrome")
        for width, height in [(1180, 1050), (390, 844)]:
            page = browser.new_page(viewport={"width": width, "height": height}, offline=True)
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.on("request", lambda req: errors.append(req.url) if req.url.startswith(("http:", "https:")) else None)
            page.goto(PAGE.as_uri())

            def capture(name, phase, caption, action, expected):
                if not args.capture or (width == 390 and name not in ("formula", "promotion")):
                    return
                image = f"{name}{'-narrow' if width == 390 else ''}.png"
                if any(slide["image"] == image for slide in slides):
                    return
                data = page.screenshot(path=GALLERY / image, full_page=True)
                dimensions = [int.from_bytes(data[i:i+4], "big") for i in (16, 20)]
                slides.append(dict(image=image, phase=phase, caption=caption, action=action,
                                   expected=expected, dimensions=dimensions, capture_kind="browser",
                                   viewport=[width, height], result="pass"))

            exercise(page, capture)
            promotion_replay(page)
            page.reload()
            replay_sweep(page)
            history_return(page)
            prediction_draft(page)
            assert not errors, errors
            page.close()
            print(f"PASS offline Chrome {browser.version} at {width} × {height}")
        version = browser.version
        browser.close()
    if args.capture:
        sys.path.insert(0, str(ROOT / "scripts"))
        from demo_slideshows import load_manifest, render
        path = GALLERY / "manifest.json"
        manifest = json.loads(path.read_text())
        manifest.update(scenario="V02 · Branch promotion, replay and semantic zoom",
                        revision=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                        captured_at=datetime.now(timezone.utc).isoformat(timespec="seconds"),
                        host=f"Chrome {version} / {platform.system()} {platform.release()}, offline file URL", scale=1,
                        reproduce="python3 examples/compose-worlds/browser_check.py --capture",
                        slides=slides)
        path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
        (GALLERY / "index.html").write_text(render(load_manifest(path)))


if __name__ == "__main__":
    main()
