"""Author a second score/schema configuration through the normal application UI.

This is a constrained-grammar check, not evidence of a second human author or
an independently extensible notation. Requires Python Playwright and an already
installed WebKit browser (or desktop Chrome with --browser chrome).
"""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys

from playwright.sync_api import expect, sync_playwright

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SCORE_KEY = "moxi.v03.score.v1"

# Hand-calculated from the score below, without calling score.mjs.schedule.
# A sequence sums child spans; a group takes their maximum.
FORWARD = ["#4  Pulse   0 → 1", "#5  Pulse   1 → 3", "#6  Pulse   3 → 6",
           "#7  Pulse   0 → 4", "#8  Pulse   6 → 8"]
REVERSE = ["#8  Pulse   0 → 6", "#6  Pulse   6 → 15", "#5  Pulse   15 → 21",
           "#4  Pulse   21 → 24", "#7  Pulse   6 → 18"]


# Keep the reverse tree and three ticks per beat. Slot #8 starts on beat 0,
# the cluster on beat 1. Within it, #6, #5 and #4 start on beats 1, 2 and 3.
STEP = ["#8  Pulse   0 → 6", "#6  Pulse   3 → 12", "#5  Pulse   6 → 12",
        "#4  Pulse   9 → 12", "#7  Pulse   3 → 15"]
STEP_EDIT = ["#8  Pulse   0 → 6", "#6  Pulse   3 → 18", "#5  Pulse   6 → 12",
             "#4  Pulse   9 → 12", "#7  Pulse   3 → 15"]


def replay(page, url, output):
    def saved():
        return json.loads(page.evaluate("key => localStorage.getItem(key)", SCORE_KEY))

    def capture(name):
        page.locator("#curve").evaluate("img => img.decode()")
        page.screenshot(path=output / f"{name}.png", full_page=True)
        (output / f"{name}.json").write_text(json.dumps(saved(), indent=2) + "\n")

    def select(slot):
        page.locator(f"#slot-{slot}").click()

    def add(kind, beats=None):
        page.locator(f"#add-{kind}").click()
        if beats is not None:
            select(saved()["next"] - 1)
            page.locator("#beats").fill(str(beats))
            page.locator("#beats").press("Tab")

    page.goto(url)
    expect(page.locator("#summary")).to_have_text("0 motions · 0 ticks")
    for kind, name in {"motion": "Pulse", "sequence": "Run", "group": "Cluster"}.items():
        page.locator(f"[name={kind}]").fill(name)
    page.locator("[name=capacity]").fill("2")
    page.locator("[name=beat]").fill("1")
    page.get_by_role("button", name="Apply revision").click()
    # root: [Cluster([Run([Pulse(1), Pulse(2), Pulse(3)]), Pulse(4)]), Pulse(2)]
    add("group")                         # 2, under root 1
    select(2)
    add("sequence")                      # 3, under group 2
    select(3)
    add("motion", 1)                     # 4
    select(3)
    add("motion", 2)                     # 5
    select(3)
    add("motion", 3)                     # 6
    select(2)
    add("motion", 4)                     # 7
    select(1)
    add("motion", 2)                     # 8
    select(3)
    expect(page.locator("#summary")).to_have_text("5 motions · 8 ticks")
    assert page.locator("#timeline > div").all_text_contents() == FORWARD
    before = saved()
    assert before["root"] == {
        "id": 1, "kind": "sequence", "children": [
            {"id": 2, "kind": "group", "children": [
                {"id": 3, "kind": "sequence", "children": [
                    {"id": 4, "kind": "motion", "beats": 1},
                    {"id": 5, "kind": "motion", "beats": 2},
                    {"id": 6, "kind": "motion", "beats": 3}]},
                {"id": 7, "kind": "motion", "beats": 4}]},
            {"id": 8, "kind": "motion", "beats": 2}]}
    capture("01-forward-nested")
    page.locator("[name=order]").select_option("reverse")
    page.locator("[name=beat]").fill("3")
    expect(page.locator("#candidate")).to_have_text("Proposed score · 24 ticks")
    expect(page.locator("#summary")).to_have_text("5 motions · 8 ticks")
    apply = page.get_by_role("button", name="Apply revision")
    apply.focus()
    apply.press("Enter")
    expect(apply).to_be_focused()
    expect(page.locator("#summary")).to_have_text("5 motions · 24 ticks")
    assert page.locator("#timeline > div").all_text_contents() == REVERSE
    revised = saved()
    assert revised["root"] == before["root"]
    assert revised["selected"] == before["selected"] == 3
    assert revised["next"] == before["next"] == 9
    assert revised["revision"] == before["revision"] + 1
    capture("02-reverse-scaled")
    page.locator("[name=capacity]").fill("1")
    expect(page.locator("#candidate")).to_contain_text("Group #2 has 2 slots")
    apply.click()
    expect(page.locator("#status")).to_contain_text("Edit rejected.")
    assert saved() == revised
    capture("03-rejected-capacity")
    page.get_by_role("button", name="Undo edit").click()
    assert saved() == before
    assert page.locator("#timeline > div").all_text_contents() == FORWARD
    capture("04-undo")
    page.reload()
    expect(page.locator("#summary")).to_have_text("5 motions · 8 ticks")
    assert saved() == before
    assert page.locator("#timeline > div").all_text_contents() == FORWARD
    expect(page.locator("#slot-3")).to_have_attribute("aria-pressed", "true")
    expect(page.get_by_role("button", name="Undo edit")).to_be_disabled()
    capture("05-reloaded")
    page.locator("[name=order]").select_option("reverse")
    page.locator("[name=beat]").fill("3")
    apply.click()
    assert saved() == revised
    page.locator("[name=capacity]").fill("1")
    apply.click()
    expect(page.locator("#status")).to_contain_text("Edit rejected.")
    page.reload()
    expect(page.locator("#summary")).to_have_text("5 motions · 24 ticks")
    assert saved() == revised
    assert page.locator("#timeline > div").all_text_contents() == REVERSE
    capture("06-rejected-reloaded")
    serial = saved()
    assert serial["format"] == 1 and "timing" not in serial["schema"]
    timing = page.get_by_label("Sequence timing")
    expect(timing).to_have_value("serial")
    timing.select_option("step")
    expect(page.locator("#candidate")).to_have_text("Proposed score · 15 ticks")
    assert saved() == serial
    expect(page.locator("#active-step")).to_be_hidden()
    assert page.locator("#timeline > div").all_text_contents() == REVERSE
    apply.press("Enter")
    expect(apply).to_be_focused()
    expect(page.locator("#summary")).to_have_text("5 motions · 15 ticks")
    assert page.locator("#timeline > div").all_text_contents() == STEP
    step = saved()
    assert step == {**serial, "format": 2, "revision": serial["revision"] + 1,
                    "schema": {**serial["schema"], "timing": "step"}}
    capture("07-step")
    page.locator("#undo").click()
    expect(timing).to_have_value("serial")
    assert saved() == serial
    timing.select_option("step")
    apply.click()
    assert saved() == step
    select(6)
    page.locator("#beats").fill("5")
    page.locator("#beats").press("Tab")
    edited = saved()
    assert edited["selected"] == 6
    expect(page.locator("#summary")).to_have_text("5 motions · 18 ticks")
    assert page.locator("#timeline > div").all_text_contents() == STEP_EDIT
    # A failed switch must not partially revert the timing rule or save a draft.
    timing.select_option("serial")
    page.locator("[name=capacity]").fill("1")
    expect(page.locator("#candidate")).to_contain_text("Group #2 has 2 slots")
    apply.click()
    expect(page.locator("#status")).to_contain_text("Edit rejected.")
    assert saved() == edited
    expect(page.locator("#active-step")).to_be_visible()
    assert page.locator("#timeline > div").all_text_contents() == STEP_EDIT
    page.reload()
    expect(timing).to_have_value("step")
    expect(page.locator("#beats")).to_have_value("5")
    expect(page.locator("#slot-6")).to_have_attribute("aria-pressed", "true")
    expect(page.locator("#summary")).to_have_text("5 motions · 18 ticks")
    assert saved() == edited
    actual = page.locator("#timeline > div").all_text_contents()
    assert actual == STEP_EDIT
    capture("08-step-reopened")
    page.set_viewport_size({"width": 390, "height": 844})
    assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
    expect(page.locator("#active-step")).to_be_visible()
    return {"source": before, "revised": revised, "expected_forward": FORWARD,
            "expected_reverse": REVERSE, "observed_reload": serial,
            "expected_step": STEP, "expected_edit": STEP_EDIT,
            "observed_step_reload": actual, "edited": edited}



def delayed_handoff(page, bundle_path, invalid_path):
    """Hold a real file read until the subsequent edit or import has finished."""
    chooser = page.locator("#import-notation")
    status = page.locator("#status")
    motion = page.locator("[name=motion]")

    def hold(path):
        chooser.evaluate("""input => {
          const handle = input.onchange;
          input.onchange = event => {
            input.onchange = handle;
            const file = input.files[0];
            const read = file.text.bind(file);
            file.text = () => new Promise(resolve => {
              window.finishRead = () => { resolve(read()); return window.pendingRead; };
            });
            window.pendingRead = handle(event);
          };
        }""")
        chooser.set_input_files(path)

    def finish():
        before = page.evaluate("() => ({...localStorage})")
        message = status.inner_text()
        page.evaluate("() => window.finishRead()")
        assert page.evaluate("() => ({...localStorage})") == before
        expect(status).to_have_text(message)

    hold(bundle_path)
    motion.fill("New draft μ")
    finish()
    expect(motion).to_have_value("New draft μ")
    hold(bundle_path)
    page.locator("#note").fill("Still typing")
    finish()
    expect(page.locator("#note")).to_have_value("Still typing")
    page.locator("#note").press("Tab")
    expect(status).to_have_text("Note saved.")

    hold(bundle_path)
    page.locator("#undo").click()
    finish()
    expect(page.locator("#undo")).to_be_disabled()
    hold(bundle_path)
    chooser.set_input_files(invalid_path)
    expect(status).to_contain_text("Import rejected.")
    finish()
    expect(page.locator("#undo")).to_be_disabled()
    # A delayed success cannot add a second Undo step after a retry.
    hold(bundle_path)
    chooser.set_input_files(bundle_path)
    expect(status).to_have_text("Notation and starter score imported.")
    finish()
    page.locator("#undo").click()
    expect(page.locator("#undo")).to_be_disabled()

    hold(invalid_path)
    chooser.set_input_files(bundle_path)
    expect(status).to_have_text("Notation and starter score imported.")
    finish()
    page.locator("#undo").click()
    expect(page.locator("#undo")).to_be_disabled()
    expect(motion).to_have_value("Sweep")


def portable_handoff(browser, url, source_result, output):
    """Move both existing replay scores between fresh, isolated browser profiles."""
    cases = [("serial", source_result["observed_reload"], REVERSE),
             ("step", source_result["edited"], STEP_EDIT)]
    receipts = []
    for mode, original, expected in cases:
        sender = browser.new_context(accept_downloads=True)
        receiver = browser.new_context(accept_downloads=True)
        errors = []
        for context in (sender, receiver):
            context.on('page', lambda page: page.on('pageerror', lambda error: errors.append(str(error))))
        try:
            for context in (sender, receiver):
                context.route("**/*", lambda route: route.continue_() if route.request.url.startswith(url) or route.request.url.startswith("blob:") else route.abort())
            source = sender.new_page(); source.goto(url)
            source.evaluate("([key,doc]) => localStorage.setItem(key, JSON.stringify(doc))", [SCORE_KEY, original])
            source.reload()
            with source.expect_download() as download:
                source.locator("#export-notation").click()
            bundle_path = output / f"handoff-{mode}.json"
            download.value.save_as(bundle_path)
            bundle = json.loads(bundle_path.read_text())
            assert bundle["score"] == original
            target = receiver.new_page(); target.goto(url)
            recovery_key = SCORE_KEY + ".recovery"
            archive = ["exact retained source Ω", "second retained source"]
            target.evaluate("([key,value]) => localStorage.setItem(key,JSON.stringify(value))", [recovery_key, archive])
            target.reload()
            target.locator("[name=motion]").fill("Unapplied μ")
            before = target.evaluate("() => ({...localStorage})")
            summary = target.locator("#summary").inner_text()
            for index, mutate in enumerate([lambda b:b.update(version=999), lambda b:b.update(grammar="other"), lambda b:b["score"].update(format=999), lambda b:b["score"]["schema"]["names"].update(future="New type")]):
                bad = json.loads(bundle_path.read_text()); mutate(bad)
                invalid_path = output / f"invalid-{mode}-{index}.json"
                invalid_path.write_text(json.dumps(bad))
                target.locator("#import-notation").set_input_files(invalid_path)
                expect(target.locator("#status")).to_contain_text("Import rejected.")
                assert target.evaluate("() => ({...localStorage})") == before
                expect(target.locator("[name=motion]")).to_have_value("Unapplied μ")
                assert target.locator("#summary").inner_text() == summary
            delayed_handoff(target, bundle_path, invalid_path)
            target.locator("#import-notation").set_input_files(bundle_path)
            expect(target.locator("#status")).to_have_text("Notation and starter score imported.")
            assert json.loads(target.evaluate("key=>localStorage.getItem(key)", SCORE_KEY)) == original
            assert json.loads(target.evaluate("key=>localStorage.getItem(key)", recovery_key)) == archive
            assert target.locator("#timeline > div").all_text_contents() == expected
            # Import undo must restore the receiving profile's preceding score.
            target.locator("#undo").click()
            assert target.locator("#summary").inner_text() == summary
            expect(target.locator("[name=motion]")).to_have_value("Sweep")
            assert json.loads(target.evaluate("key=>localStorage.getItem(key)", recovery_key)) == archive
            target.locator("#import-notation").set_input_files(bundle_path)
            expect(target.locator("#status")).to_have_text("Notation and starter score imported.")
            target.reload()
            assert json.loads(target.evaluate("key=>localStorage.getItem(key)", SCORE_KEY)) == original
            assert target.locator("#timeline > div").all_text_contents() == expected
            target.locator("#curve").evaluate("img => img.decode()")
            target.screenshot(path=output / f"handoff-{mode}.png", full_page=True)
            assert not errors, errors
            receipts.append({"mode":mode,"doc":original,"timeline":expected,"fresh_profile":True,"reloaded":True,"rejected_bundles":4,"undo_restored_receiver":True,"draft_and_archives_unchanged_after_rejection":True})
        finally:
            sender.close(); receiver.close()
    return receipts

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", choices=["webkit", "chrome"], default="webkit")
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    args.evidence.mkdir(parents=True, exist_ok=True)
    server = subprocess.Popen([sys.executable, str(HERE / "app.py"), "--port", "0"],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                              env={**os.environ, "PYTHONPATH": str(ROOT / "python")})
    try:
        url = server.stdout.readline().strip()
        if not url:
            raise RuntimeError(server.stderr.read())
        with sync_playwright() as pw:
            browser = (pw.webkit.launch() if args.browser == "webkit"
                       else pw.chromium.launch(channel="chrome"))
            page = browser.new_page(viewport={"width": 1280, "height": 900})
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            result = replay(page, url, args.evidence)
            result["portable"] = portable_handoff(browser, url, result, args.evidence)
            assert not errors, errors
            result.update(browser=args.browser, version=browser.version, url=url,
                          viewport={"width": 1280, "height": 900}, page_errors=errors,
                          captured_at=datetime.now(timezone.utc).isoformat(),
                          revision=subprocess.check_output(
                              ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                          changed_files=subprocess.check_output(
                              ["git", "status", "--short", "--", "examples/invent-notation"], cwd=ROOT, text=True).splitlines())
            (args.evidence / "result.json").write_text(json.dumps(result, indent=2) + "\n")
            print(f"PASS · {args.browser} {browser.version} · nested serial and step scores, independent timing/IDs, compatible/rejected revision, undo, reload · no page exceptions")
            browser.close()
    finally:
        server.terminate()
        server.wait()
