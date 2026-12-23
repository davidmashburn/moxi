"""Offline browser replay and V04 evidence generator. Run from the repository root."""
import json
import math
import platform
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

from playwright.sync_api import sync_playwright
from build import ANGLES, ARMS, ANCHORS, HERE, build, force

ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from demo_slideshows import load_manifest, render

DEMO = "v04-spring-linkage"
OUT = ROOT / "artifacts/demo-slideshows" / DEMO
COMMAND = "PYTHONPATH=python python3 examples/spring-linkage/check.py"


def check_mechanics():
    assert ANGLES == list(range(15, 76, 5))
    assert ARMS == list(range(80, 141, 10))
    assert ANCHORS == list(range(30, 81, 10))

    # Independent virtual-work check: d(stored energy)/d(angle) / tip radius.
    def energy(a, h, theta):
        length = math.sqrt((a / 2)**2 + h*h + a*h*math.sin(theta))
        return 0.06 * max(0, length - 35)**2

    curves = {}
    for arm in ARMS:
        for anchor in ANCHORS:
            samples = []
            for degrees in ANGLES:
                theta = math.radians(degrees)
                numerical = (energy(arm, anchor, theta + 1e-5) -
                             energy(arm, anchor, theta - 1e-5)) / (2e-5 * arm)
                assert math.isclose(force(arm, anchor, degrees), numerical, rel_tol=1e-8)
                samples.append(numerical)
            curves[arm, anchor] = samples
    return curves


def check_sweep(browser, app, curves):
    tolerance = 0.16
    page = browser.new_page()
    page.context.set_offline(True)
    page.goto(app.as_uri())
    targets = page.locator("#target")
    choices = page.locator("#choices label")

    def rms(curve, target):
        return math.sqrt(math.fsum((actual - desired)**2
                                   for actual, desired in zip(curve, target)) / len(target))

    def sweep(expected):
        page.locator("#sweep").click()
        labels = [f"{arm} mm arm · {anchor} mm depth · {score:.3f} N RMS"
                  for score, (arm, anchor) in expected]
        actual = [label.strip() for label in choices.all_inner_texts()]
        assert actual == labels, (targets.input_value(), actual, labels)
        assert page.locator("#actions").is_visible() == bool(expected)
        if expected:
            assert choices.first.locator("input").is_checked()
        else:
            assert "Infeasible" in page.locator("#message").inner_text()

    goals = {"Light assist": curves[100, 40], "Firm assist": curves[120, 60],
             "High load": [4.8] * len(ANGLES)}
    assert targets.locator("option").all_inner_texts() == list(goals)
    for label, goal in goals.items():
        scores = [(rms(values, goal), pair) for pair, values in curves.items()]
        ranked = sorted(scores, key=lambda candidate: candidate[0])
        targets.select_option(label=label)
        sweep([candidate for candidate in ranked if candidate[0] <= tolerance][:3])

    # Only two of thirteen samples are nonzero so the RMS can hit the cutoff
    # exactly. Neighboring residual floats score immediately below and above.
    cutoff = tolerance * math.sqrt(len(ANGLES) / 2)
    below = math.nextafter(cutoff, 0)
    above = math.nextafter(cutoff, math.inf)
    lower_score = math.nextafter(tolerance, 0)
    zeros = [0] * len(ANGLES)
    for residual, score in [(below, lower_score), (cutoff, tolerance),
                            (above, math.nextafter(tolerance, math.inf))]:
        assert rms([residual, residual, *zeros[2:]], zeros) == score
    page.evaluate("""residuals => {
        for (const target of model.targets) target.values.fill(0);
        for (const {arm, anchor, values} of model.designs) {
            values.fill(0);
            values[0] = values[1] = residuals[`${arm},${anchor}`] ?? 1;
        }
    }""", {"80,80": cutoff, "90,30": below, "100,40": above})
    for label in goals:
        targets.select_option(label=label)
        sweep([(lower_score, (90, 30)), (tolerance, (80, 80))])

    page.evaluate("""cutoff => {
        const design = model.designs.find(d => d.arm === 100 && d.anchor === 40);
        design.values[0] = design.values[1] = cutoff;
    }""", cutoff)
    sweep([(lower_score, (90, 30)), (tolerance, (80, 80)), (tolerance, (100, 40))])
    page.close()


def replay(browser, app):
    page = browser.new_page(viewport={"width": 1120, "height": 1040}, device_scale_factor=1)
    page.context.set_offline(True)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto(app.as_uri())
    at = page.locator
    slides = []

    def capture(name, phase, action, expected):
        image = name + ".png"
        page.screenshot(path=OUT / image)
        slides.append(dict(image=image, phase=phase, capture_kind="browser", dimensions=[1120, 1040],
                           caption=name.split("-", 1)[1].replace("-", " ").capitalize(),
                           action=action, expected=expected))

    def state():
        return tuple(at(selector).get_attribute(attr) for selector, attr in
                     [("#armLine", "x2"), ("#pin", "cy"), ("#actual", "points"), ("#goal", "points")])

    start = state()
    assert "0.752 N" in at("#reading").inner_text()
    capture("01-linkage", "initial", "Open the synthetic folding lamp.",
            "The 100 mm arm and 40 mm anchor give 0.98 N at 45 degrees.")
    at("#pose").focus()
    at("#pose").press("ArrowRight")
    assert at("#degrees").inner_text() == "50°" and state()[0] != start[0]
    at("#pose").press("ArrowLeft")
    assert state() == start
    at("#anchor").press("ArrowUp")
    at("#hand button").click()
    hand = state()
    assert at("#anchor").input_value() == "50"
    assert hand[1] != start[1] and hand[2] != start[2]
    assert "0.424 N" in at("#reading").inner_text()
    capture("02-hand-tuning", "interaction", "Nudge anchor depth up and apply dimensions.",
            "Depth reads 50 mm. The spring attachment and solid response update together.")
    at("#sweep").click()
    best = state()
    assert "0.000 N RMS" in at("#choices label").first.inner_text()
    assert best[2] == best[3] and best != hand
    at("#choices input").nth(1).click()
    alternative = state()
    assert alternative != best and alternative != hand
    capture("03-preview-alternative", "interaction", "Sweep the grid and select the second match.",
            "The preview changes while the comparison retains the hand-tuned dimensions and error.")
    at("#choices input").nth(1).press("Escape")
    assert state() == hand and at("#actions").is_hidden()
    at("#sweep").click()
    at("#choices input").nth(1).click()
    at("#apply").click()
    assert state() == alternative and at("#actions").is_hidden()
    assert (at("#arm").input_value(), at("#anchor").input_value()) == ("130", "60")
    assert "0.034 N" in at("#reading").inner_text()
    capture("04-apply-alternative", "result", "Repeat the sweep and use the second preview.",
            "The committed fields now match the selected alternative.")
    at("#target").select_option(label="High load")
    at("#sweep").click()
    assert "Infeasible" in at("#message").inner_text() and state()[:3] == alternative[:3]
    assert at("#choices input").count() == 0 and state()[3] != alternative[3]
    capture("05-infeasible", "result", "Select High load and run the same sweep.",
            "The flat 4.8 N target exceeds all admissible matches. Geometry and response are preserved.")
    at("#undo").click()
    assert state() == alternative and at("#target").input_value() == "1"
    capture("06-undo", "recovery", "Undo the high-load target edit.",
            "The firm target, chosen geometry and previous response return exactly.")
    at("#undo").click()
    assert state() == hand
    # Changing target during a preview keeps the committed design. Undo
    # during the next preview must pop the target edit, never a candidate.
    at("#sweep").click()
    at("#choices input").nth(1).click()
    assert state() == alternative
    at("#target").select_option(label="Light assist")
    assert state()[:3] == hand[:3] and state()[3] != hand[3]
    assert at("#actions").is_hidden() and not at("#choices input").count()
    at("#sweep").click()
    assert state()[:3] == start[:3]
    at("#undo").click()
    assert state() == hand and at("#target").input_value() == "1"
    assert at("#actions").is_hidden() and not at("#choices input").count()
    at("#sweep").click()
    at("#arm").fill("85")
    at("#hand button").click()
    assert not at("#arm").evaluate("e => e.validity.valid") and state() == hand
    at("#arm").press("Escape")
    assert at("#arm").input_value() == "100"
    at("#sweep").click()
    at("#anchor").fill("60")
    assert at("#actions").is_hidden() and state() == hand
    page.set_viewport_size({"width": 390, "height": 844})
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    at("#hand button").click()
    assert state() != hand
    at("#sweep").click()
    at("#choices input").nth(2).click()
    at("#undo").click()
    assert state() == hand and at("#anchor").input_value() == "50"
    assert at("#actions").is_hidden() and not at("#choices input").count()
    at("#undo").click()
    assert state() == start and at("#undo").is_disabled()

    # Sweeping compares candidates without applying or discarding a hand edit.
    for exit_preview in ("Escape", "Cancel"):
        at("#arm").press("ArrowUp")
        at("#sweep").press("Enter")
        assert state() == best and at("#arm").input_value() == "110"
        if exit_preview == "Escape":
            page.keyboard.down("Escape")
            page.keyboard.down("Escape")  # Auto-repeat must not discard the draft.
            page.keyboard.up("Escape")
        else:
            at("#choices input").nth(1).click()
            at("#cancel").press("Enter")
        assert at("#actions").is_hidden() and at("#undo").is_disabled()
        assert state() == start and at("#arm").input_value() == "110"
        assert "Draft kept" in at("#message").inner_text()
        if exit_preview == "Escape":
            page.keyboard.press("Escape")
            assert "discarded" in at("#message").inner_text()
        else:
            at("#hand button").press("Enter")
            assert state() != start and at("#arm").input_value() == "110"
            at("#undo").press("Enter")
        assert state() == start and at("#arm").input_value() == "100"
        assert at("#undo").is_disabled()

    # Applying an alternate spelling also commits the displayed field value.
    for spelling in ("0110", "110.0"):
        at("#arm").fill(spelling)
        at("#hand button").press("Enter")
        assert at("#arm").input_value() == "110"
        at("#sweep").press("Enter")
        assert "draft" not in at("#message").inner_text()
        at("#cancel").press("Enter")
        assert "Committed design restored" in at("#message").inner_text()
    at("#undo").press("Enter")
    assert state() == start and at("#undo").is_disabled()
    assert not errors, errors
    return slides


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    curves = check_mechanics()
    with tempfile.TemporaryDirectory() as temp, sync_playwright() as pw:
        app = Path(temp) / "lamp.html"
        build(app)
        browser = pw.chromium.launch(channel="chrome", args=["--disable-background-networking"])
        check_sweep(browser, app, curves)
        slides = replay(browser, app)
        revision = subprocess.check_output(
            ["git", "log", "-1", "--format=%H", "--", str(HERE / "build.py"),
             str(HERE / "workbench.html")], cwd=ROOT, text=True).strip()
        manifest = dict(version=1, demo_id=DEMO, title="Folding lamp", scenario="V04 / I03 / I21",
                        host=f"{platform.system()} {platform.release()} · headless Chrome {browser.version}",
                        backend="Moxi Python reference SVG / browser", fixture="42 dimension pairs, 13 poses",
                        scale=1, revision=revision, reproduce=COMMAND, slides=slides,
                        captured_at=datetime.now(timezone.utc).isoformat())
        path = OUT / "manifest.json"
        path.write_text(json.dumps(manifest, indent=2) + "\n")
        gallery = OUT / "index.html"
        gallery.write_text(render(load_manifest(path)))
        viewer = browser.new_page()
        viewer.context.set_offline(True)
        viewer.goto(gallery.as_uri())
        assert viewer.locator("figure:visible").count() == 1
        viewer.keyboard.press("ArrowRight")
        assert slides[1]["caption"] in viewer.locator("figure:visible").inner_text()
        browser.close()
    print("PASS: 546 virtual-work checks, three target rankings, tolerance boundaries, "
          "offline browser replay, six PNGs, offline slideshow navigation")


if __name__ == "__main__":
    main()
