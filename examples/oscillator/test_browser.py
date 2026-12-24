"""Browser regressions for checkpoint, selection, report and bounded playback.

Run with PYTHONPATH=python:examples/oscillator. V07_EVIDENCE optionally retains
screenshots, the offline report and a source/environment manifest outside source.
Set V07_BROWSER=webkit to use Playwright WebKit instead of Google Chrome.
"""
import hashlib
import json
import os
import platform
import threading
import unittest
from datetime import datetime, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import expect, sync_playwright

from serve import Handler, ROOT, ThreadingHTTPServer


class QuietHandler(Handler):
    def log_message(self, *args):
        pass


class BrowserTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        engine = os.environ.get("V07_BROWSER", "chrome")
        if engine not in {"chrome", "webkit"}:
            raise ValueError(f"Unsupported V07_BROWSER: {engine}")
        cls.engine = engine
        cls.temporary = TemporaryDirectory()
        cls.out = Path(os.environ.get("V07_EVIDENCE", cls.temporary.name))
        cls.out.mkdir(parents=True, exist_ok=True)
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.url = f"http://127.0.0.1:{cls.server.server_port}/"
        cls.pw = sync_playwright().start()
        cls.browser = cls.pw.webkit.launch() if engine == "webkit" else cls.pw.chromium.launch(channel="chrome")
        cls.evidence = dict(captured=datetime.now(timezone.utc).isoformat(),
                            url=cls.url, browser=engine, browserVersion=cls.browser.version,
                            python=platform.python_version(), platform=platform.platform(),
                            viewport=[1000, 850], checkout=str(ROOT.parent.parent),
                            sources={p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                                     for p in ROOT.iterdir() if p.suffix in {".py", ".js", ".html", ".css"}},
                            scenarios=[])

    @classmethod
    def tearDownClass(cls):
        (cls.out / "manifest.json").write_text(json.dumps(cls.evidence, indent=2) + "\n")
        cls.browser.close()
        cls.pw.stop()
        cls.server.shutdown()
        cls.server.server_close()
        cls.temporary.cleanup()

    def setUp(self):
        self.context = self.browser.new_context(viewport={"width": 1000, "height": 850})
        self.page = self.context.new_page()
        self.page.set_default_timeout(5000)
        self.errors = []
        self.page.on("pageerror", lambda error: self.errors.append(str(error)))
        self.page.goto(self.url)

    def tearDown(self):
        result = self._outcome.result
        failed = any(test.id().startswith(self.id()) for test, _ in result.failures + result.errors)
        self.evidence["scenarios"].append(dict(test=self.id(), passed=not failed and not self.errors,
                                               pageErrors=self.errors))
        self.context.close()
        self.assertEqual(self.errors, [])

    def field(self, name):
        return self.page.locator("#" + name)

    def click(self, name):
        self.field(name).click()

    def tab_key(self, backwards=False):
        tab = "Shift+Tab" if backwards else "Tab"
        if self.engine == "webkit" and platform.system() == "Darwin":
            # Option includes buttons in macOS WebKit.
            tab = "Alt+" + tab
        return tab

    def press(self, name, *, backwards=False):
        target = self.field(name)
        expect(target).to_be_enabled()
        tab = self.tab_key(backwards)
        for _ in range(80):
            if target.evaluate("e => e === document.activeElement"):
                self.page.keyboard.press("Enter")
                return
            self.page.keyboard.press(tab)
        self.fail("Keyboard could not reach " + name)

    def begin(self):
        self.field("prediction").fill("Four times the mass should double the period.")
        self.click("lock")
        self.click("compare")
        expect(self.field("summary")).to_contain_text("3.142 s")

    def reveal(self, text):
        self.click("next")
        if not self.field("answer").evaluate("e => e.readOnly"):
            self.field("answer").fill(text)
        self.click("reveal")
        expect(self.field("feedback")).to_contain_text("Model period ")

    def capture(self, name, target):
        self.field(target).scroll_into_view_if_needed()
        self.page.screenshot(path=self.out / name)

    def test_checkpoint_restores_progress_text_and_unrevealed_status(self):
        self.begin()
        self.field("note").fill("Original observation")
        self.click("branch")
        self.field("note").fill("Exploration observation")
        self.reveal("Exploration explanation")
        self.click("restore")
        expect(self.field("checkpoint")).to_have_text("Checkpoint restored.")
        expect(self.field("transfer")).to_be_hidden()
        expect(self.field("answer")).to_have_value("Exploration explanation")
        self.assertTrue(self.field("answer").evaluate("e => e.readOnly"))
        expect(self.field("reveal")).to_be_enabled()
        expect(self.field("feedback")).to_be_empty()
        expect(self.field("note")).to_have_value("Original observation")
        expect(self.field("prediction")).to_have_value("Four times the mass should double the period.")
        self.click("next")
        self.click("reveal")
        expect(self.field("feedback")).to_contain_text("Model period ")
        self.capture("checkpoint-unrevealed.png", "transfer")

    def test_checkpoint_retains_first_submission_and_saved_disclosure(self):
        self.begin()
        self.click("next")
        self.field("answer").fill("Unfinished explanation")
        self.click("branch")
        self.field("answer").fill("Branch explanation")
        self.click("reveal")
        expect(self.field("feedback")).to_contain_text("Model period ")
        self.click("restore")
        expect(self.field("checkpoint")).to_have_text("Checkpoint restored.")
        expect(self.field("transfer")).to_be_visible()
        expect(self.field("answer")).to_have_value("Branch explanation")
        self.assertTrue(self.field("answer").evaluate("e => e.readOnly"))
        expect(self.field("reveal")).to_be_enabled()
        expect(self.field("feedback")).to_be_empty()
        self.click("reveal")
        expect(self.field("feedback")).to_contain_text("Model period ")
        feedback = self.field("feedback").inner_text()
        self.click("branch")
        self.click("restore")
        expect(self.field("checkpoint")).to_have_text("Checkpoint restored.")
        expect(self.field("feedback")).to_have_text(feedback)
        self.assertTrue(self.field("answer").evaluate("e => e.readOnly"))
        expect(self.field("reveal")).to_be_disabled()

    def test_formula_return_retains_active_selection_end(self):
        self.begin()
        self.field("note").fill("0123456789")
        def selection():
            return self.field("note").evaluate("e => [e.selectionStart,e.selectionEnd,e.selectionDirection]")
        def select(backward):
            self.field("note").focus()
            # Home scrolls on macOS; collapse and walk to the start with native
            # editing keys so both OS keyboard conventions produce [3, 6].
            for _ in range(11):
                self.page.keyboard.press("ArrowLeft")
            for _ in range(6 if backward else 3):
                self.page.keyboard.press("ArrowRight")
            for _ in range(3):
                self.page.keyboard.press("Shift+ArrowLeft" if backward else "Shift+ArrowRight")
            self.assertEqual(selection(), [3, 6, "backward" if backward else "forward"])
        for backward in (True, False):
            for key in ("Shift+ArrowLeft", "Shift+ArrowRight"):
                for escape in (False, True):
                    with self.subTest(backward=backward, key=key, escape=escape):
                        select(backward)
                        self.page.keyboard.press(key)
                        baseline = selection()
                        select(backward)
                        expected = selection()
                        self.click("inspect")
                        self.click("define")
                        self.page.evaluate("window.closedDetail=false; document.querySelector('#detail').addEventListener('close',()=>window.closedDetail=true,{once:true})")
                        if escape:
                            self.page.keyboard.press("Escape")
                        else:
                            self.click("back")
                        self.page.wait_for_function("window.closedDetail")
                        expect(self.field("note")).to_be_focused()
                        self.assertEqual(selection(), expected)
                        self.page.keyboard.press(key)
                        self.assertEqual(selection(), baseline)

    def test_restore_discards_inflight_compare_and_reveal(self):
        self.begin()
        self.click("branch")
        pending = []
        self.page.route("**/run?*", lambda route: pending.append((route, route.fetch())))
        self.field("m").fill("9")
        with self.page.expect_request("**/run?*"):
            self.click("compare")
        self.click("next")
        self.field("answer").fill("Late branch explanation")
        with self.page.expect_request("**/run?*"):
            self.click("reveal")
        self.click("restore")
        expect(self.field("checkpoint")).to_have_text("Checkpoint restored.")
        self.assertEqual(len(pending), 2)
        for route, response in pending:
            route.fulfill(response=response)
            response.dispose()
        self.page.wait_for_load_state("networkidle")
        expect(self.field("m")).to_have_value("4")
        expect(self.field("summary")).to_contain_text("3.142 s")
        expect(self.field("transfer")).to_be_hidden()
        expect(self.field("feedback")).to_be_empty()
        expect(self.field("answer")).to_have_value("Late branch explanation")
        self.page.unroute("**/run?*")

    def test_restore_uses_saved_result_when_network_is_unavailable(self):
        self.begin()
        self.click("branch")
        self.field("m").fill("9")
        self.click("compare")
        expect(self.field("summary")).to_contain_text("4.712 s")
        self.click("insert")
        self.page.route("**/run?*", lambda route: route.abort("failed"))
        self.click("restore")
        expect(self.field("checkpoint")).to_have_text("Checkpoint restored.")
        expect(self.field("summary")).to_contain_text("3.142 s")
        expect(self.field("entry")).to_contain_text("Exploration: m = 9")
        expect(self.field("insert")).to_be_disabled()
        self.page.unroute("**/run?*")

    def test_failed_requests_remain_retryable(self):
        self.begin()
        self.click("branch")
        self.page.route("**/run?*", lambda route: route.abort("failed"))
        self.field("m").fill("9")
        self.click("compare")
        expect(self.field("error")).to_contain_text("Correct the trial and compare again.")
        compare_error = self.field("error").inner_text()
        expect(self.field("insert")).to_be_disabled()
        expect(self.field("summary")).to_contain_text("3.142 s")
        self.click("next")
        self.field("answer").fill("A synthetic explanation")
        self.click("reveal")
        expect(self.field("error")).not_to_have_text(compare_error)
        expect(self.field("error")).not_to_be_empty()
        expect(self.field("reveal")).to_be_enabled()
        self.assertTrue(self.field("answer").evaluate("e => e.readOnly"))
        expect(self.field("feedback")).to_be_empty()
        self.page.unroute("**/run?*")
        self.click("reveal")
        expect(self.field("feedback")).to_contain_text("Model period ")
        self.click("compare")
        expect(self.field("summary")).to_contain_text("4.712 s")
        expect(self.field("insert")).to_be_enabled()

    def test_report_distinguishes_control_checkpoint_and_exploration_offline(self):
        self.begin()
        self.click("branch")
        self.field("m").fill("9")
        self.click("compare")
        expect(self.field("summary")).to_contain_text("4.712 s")
        self.field("note").fill("<synthetic> & safe")
        self.click("insert")
        with self.page.expect_download() as download:
            self.click("download")
        report = self.out / "spring-report.html"
        download.value.save_as(report)
        self.click("restore")
        expect(self.field("checkpoint")).to_have_text("Checkpoint restored.")
        expect(self.field("entry")).to_contain_text("Exploration: m = 9")
        offline = self.context.new_page()
        requests = []
        offline.on("request", lambda req: requests.append(req.url))
        offline.goto(report.as_uri())
        text = offline.locator("body").inner_text()
        self.assertIn("Plotted reference: m = 1 kg, k = 16 N/m, A = 0.5 m; T = 1.571 s", text)
        self.assertIn("Checkpoint: m = 4 kg, k = 16 N/m, A = 0.5 m; T = 3.142 s (not plotted)", text)
        self.assertIn("Exploration: m = 9 kg, k = 16 N/m, A = 0.5 m; T = 4.712 s", text)
        self.assertIn("<synthetic> & safe", text)
        svg = offline.locator("svg")
        expect(svg).to_have_count(1)
        legend = svg.locator("[data-legend]")
        expect(legend).to_contain_text("Reference (1 kg)")
        expect(legend).to_contain_text("Trial (9 kg)")
        expect(legend).to_contain_text("Time probe")
        self.assertEqual(legend.locator("line").evaluate_all("es => es.map(e => e.getAttribute('stroke'))"),
                         svg.locator("polyline").evaluate_all("es => es.map(e => e.getAttribute('stroke'))"))
        self.assertFalse(any(url.startswith(("http:", "https:")) for url in requests), requests)
        offline.screenshot(path=self.out / "report-offline.png", full_page=True)
        offline.close()

    def test_prediction_first_at_both_sizes(self):
        for width, height in [(390, 844), (1440, 900)]:
            with self.subTest(width=width):
                self.page.set_viewport_size({"width": width, "height": height})
                self.page.goto(self.url)
                expect(self.field("lock")).to_be_enabled()
                for selector in ["#ref", "label[for=prediction]", "#prediction", "#lock", "#playHeading"]:
                    expect(self.page.locator(selector)).to_be_in_viewport(ratio=1)
                expect(self.field("play")).to_be_hidden()
                expect(self.field("result")).to_be_hidden()
                expect(self.field("prediction")).to_have_value("")
                self.page.keyboard.press("Tab")
                expect(self.field("prediction")).to_be_focused()
                self.press("lock")
                expect(self.field("prediction")).to_be_focused()
                expect(self.field("error")).to_contain_text("Enter a prediction")
                expect(self.field("error")).to_be_in_viewport(ratio=1)

    def test_recorded_viewport_and_collapsed_resume(self):
        key = self.page.keyboard.press
        for width, height in [(390, 844), (1440, 900)]:
            with self.subTest(width=width):
                self.page.set_viewport_size({"width": width, "height": height})
                self.page.goto(self.url)
                expect(self.field("play")).to_be_enabled()
                for name in ["prediction", "lock", "playHeading"]:
                    key(self.tab_key())
                    expect(self.field(name)).to_be_focused()
                key("Enter")
                key(self.tab_key())
                expect(self.field("play")).to_be_focused()
                key("Enter")
                expect(self.field("step")).to_be_focused()
                prediction = self.field("prediction")
                expect(prediction).to_have_value("Four times the mass should double the period.")
                self.assertTrue(prediction.evaluate("e => e.scrollHeight <= e.clientHeight"))
                for name in ["prediction", "step", "playStatus"]:
                    expect(self.field(name)).to_be_in_viewport(ratio=1)
                key("Enter")
                expect(self.field("step")).to_be_focused()
                key("Enter")
                expect(self.field("m")).to_be_focused()
                expect(self.field("summary")).to_contain_text("3.142 s")
                expect(self.field("playStatus")).to_contain_text("Restore checkpoint")
                for name in ["m", "playStatus", "summary"]:
                    expect(self.field(name)).to_be_in_viewport(ratio=1)

                # Read the outline during exploration, then dismiss it before restoring.
                self.press("playHeading")
                expect(self.field("play")).to_be_visible()
                key("Enter")
                expect(self.field("play")).to_be_hidden()
                self.press("restore")
                expect(self.field("t")).to_be_focused()
                expect(self.field("step")).to_be_enabled()
                for name in ["step", "playStatus", "t"]:
                    expect(self.field(name)).to_be_in_viewport(ratio=1)
                for name in ["scrub", "step"]:
                    key(self.tab_key(backwards=True))
                    expect(self.field(name)).to_be_focused()
                self.page.route("**/run?*", lambda route: route.fulfill(
                    status=503, json={"error": "Inspection unavailable."}), times=1)
                key("Enter")
                expect(self.field("error")).to_contain_text("Inspection unavailable.")
                expect(self.field("playStatus")).to_contain_text("3 of 5")
                expect(self.field("step")).to_be_focused()
                for name in ["error", "step"]:
                    expect(self.field(name)).to_be_in_viewport(ratio=1)
                key("Enter")
                expect(self.field("playStatus")).to_contain_text("4 of 5")
                expect(self.field("error")).to_be_empty()
                expect(self.field("point")).to_contain_text("At 0.5 s")
                expect(self.field("step")).to_be_focused()
                for name in ["step", "summary", "point"]:
                    expect(self.field(name)).to_be_in_viewport(ratio=1)

    def test_recorded_pause_respects_focus_moved_during_request(self):
        self.click("playHeading")
        self.click("play")
        self.click("step")
        pending = []
        self.page.route("**/run?*", lambda route: pending.append(route))
        with self.page.expect_request("**/run?*"):
            self.press("step")
        self.field("k").focus()
        pending[0].continue_()
        expect(self.field("playStatus")).to_contain_text("3 of 5")
        expect(self.field("k")).to_be_focused()

    def test_recorded_five_steps_pause_explore_restore_and_resume(self):
        self.press("playHeading")
        self.press("play")
        expect(self.field("playStatus")).to_contain_text("1 of 5")
        expect(self.field("step")).to_be_focused()
        self.press("step")
        expect(self.field("playStatus")).to_contain_text("2 of 5")
        expect(self.field("step")).to_be_focused()
        self.press("step")
        expect(self.field("playStatus")).to_contain_text("3 of 5")
        expect(self.field("step")).to_be_disabled()
        expect(self.field("m")).to_be_focused()
        expect(self.field("restore")).to_be_enabled()
        expect(self.field("m")).to_have_value("4")
        expect(self.field("summary")).to_contain_text("3.142 s")
        self.capture("recorded-step-three.png", "playStatus")
        self.field("m").fill("9")
        self.click("compare")
        expect(self.field("summary")).to_contain_text("4.712 s")
        self.reveal("An exploration answer must not contaminate playback.")
        self.press("restore", backwards=True)
        expect(self.field("checkpoint")).to_have_text("Checkpoint restored.")
        expect(self.field("transfer")).to_be_hidden()
        expect(self.field("feedback")).to_be_empty()
        expect(self.field("m")).to_have_value("4")
        expect(self.field("step")).to_be_enabled()
        self.page.set_viewport_size({"width": 390, "height": 844})
        self.press("step", backwards=True)
        expect(self.field("playStatus")).to_contain_text("4 of 5")
        expect(self.field("step")).to_be_focused()
        expect(self.field("point")).to_contain_text("At 0.5 s")
        expect(self.field("term")).to_contain_text("−Aω")
        self.press("step")
        expect(self.field("playStatus")).to_contain_text("5 of 5")
        expect(self.field("step")).to_be_disabled()
        expect(self.field("note")).to_have_value("Quadrupling mass doubles the period; the 1 kg reference is unchanged.")
        self.assertTrue(self.page.evaluate("document.documentElement.scrollWidth <= innerWidth"))
        self.capture("recorded-complete-narrow.png", "playStatus")
        self.page.reload()
        expect(self.field("lab")).to_be_hidden()
        expect(self.field("prediction")).to_have_value("")

    def test_recorded_trial_supersedes_inflight_manual_comparison(self):
        self.click("playHeading")
        self.click("play")
        self.field("m").fill("9")
        self.page.evaluate("""() => {
            const json = Response.prototype.json;
            Response.prototype.json = async function() {
                const data = await json.call(this);
                return new Promise(resolve => window.deliver = () => resolve(data));
            };
        }""")
        self.click("compare")
        self.page.wait_for_function("() => !!window.deliver")
        self.click("step")
        self.page.evaluate("() => new Promise(done => { deliver(); setTimeout(done, 0); })")
        expect(self.field("playStatus")).to_contain_text("2 of 5")
        expect(self.field("m")).to_have_value("4")
        expect(self.field("result")).to_be_hidden()

    def test_recorded_request_failure_keeps_the_previous_boundary(self):
        self.click("playHeading")
        self.click("play")
        self.click("step")
        self.field("m").fill("9")
        self.page.route("**/run?*", lambda route: route.abort("failed"))
        self.click("step")
        expect(self.field("error")).to_contain_text("Correct the trial")
        expect(self.field("playStatus")).to_contain_text("2 of 5")
        with self.subTest(action="compare"):
            expect(self.field("m")).to_have_value("9", timeout=500)
        expect(self.field("result")).to_be_hidden()
        self.page.unroute("**/run?*")
        self.click("step")
        expect(self.field("playStatus")).to_contain_text("3 of 5")
        self.click("restore")

        pending = []
        self.page.route("**/run?*", lambda route: pending.append(route))
        with self.page.expect_request("**/run?*"):
            self.click("step")
        with self.subTest(action="inspect pending"):
            expect(self.field("branch")).to_be_disabled(timeout=500)
        pending[0].abort("failed")
        expect(self.field("error")).to_contain_text("Correct the trial")
        expect(self.field("playStatus")).to_contain_text("3 of 5")
        with self.subTest(action="inspect"):
            expect(self.field("t")).to_have_value("0", timeout=500)
        expect(self.field("scrub")).to_have_value("0")
        expect(self.field("point")).to_contain_text("At 0 s")
        expect(self.field("column")).to_have_value("0")
        self.page.unroute("**/run?*")
        self.click("step")
        expect(self.field("playStatus")).to_contain_text("4 of 5")
        expect(self.field("point")).to_contain_text("At 0.5 s")
        expect(self.field("column")).to_have_value("1")
        self.field("m").fill("9")
        self.click("branch")
        expect(self.field("error")).to_have_text("Compare the pending values before checkpointing.")
        expect(self.field("restore")).to_be_disabled()

    def test_playback_recovers_from_interruptions_at_each_boundary(self):
        def state():
            # Attempt text/freeze persists independently of recorded checkpoints;
            # test_assessment_browser verifies that boundary explicitly.
            return self.page.evaluate("""() => {
                const field = id => document.getElementById(id);
                const read = (ids, property) => Object.fromEntries(
                    ids.map(id => [id, field(id)[property]]));
                const note = field('note');
                return [
                    read(['prediction', 'm', 'k', 'a', 't', 'scrub', 'column', 'note'], 'value'),
                    read(['lab', 'result', 'transfer'], 'hidden'),
                    read(['summary', 'point', 'basis', 'term', 'feedback', 'error'], 'textContent'),
                    [note.selectionStart, note.selectionEnd, note.selectionDirection],
                    field('reveal').disabled,
                    document.querySelector('#recordedSteps [aria-current]').textContent,
                ];
            }""")

        def advance(step):
            if step == 1:
                self.click("playHeading")
            self.click("play" if step == 1 else "step")
            expect(self.field("playStatus")).to_contain_text(f"{step} of 5")

        def select_observation():
            self.field("note").evaluate("e => e.setSelectionRange(5, 12, 'backward')")

        baseline = {}
        for step in range(1, 6):
            advance(step)
            if step == 3:
                self.click("restore")
            if step == 5:
                select_observation()
            baseline[step] = state()

        self.page.reload()
        self.page.set_viewport_size({"width": 390, "height": 844})
        for step in range(1, 6):
            with self.subTest(step=step):
                advance(step)
                if step == 1:
                    self.assertEqual(state(), baseline[step])
                    # A manual comparison makes exploration available before
                    # the recording reaches its own comparison in step three.
                    self.click("compare")
                    expect(self.field("summary")).to_contain_text("3.142 s")
                if step == 2:
                    expect(self.field("m")).to_have_value("4")
                    with self.subTest(resumed_from=1):
                        expect(self.field("error")).to_be_empty(timeout=500)
                if step == 5:
                    select_observation()
                if step >= 3:
                    self.assertEqual(state(), baseline[step])
                before_exploration = state()
                if step != 3:
                    self.click("branch")
                self.field("m").fill("9")
                self.click("compare")
                expect(self.field("summary")).to_contain_text("4.712 s")
                self.field("column").select_option("0" if step >= 4 else "1")
                self.field("note").fill("Synthetic exploration observation")
                self.reveal("Synthetic exploration explanation")
                self.click("restore")
                self.assertEqual(state(), before_exploration)
                if step < 3:
                    self.field("m").fill("9")
        self.capture("recorded-interruptions-complete.png", "point")


if __name__ == "__main__":
    unittest.main()
