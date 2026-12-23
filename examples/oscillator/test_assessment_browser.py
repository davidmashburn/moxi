"""Headless loopback regression for a persistent seeded transfer attempt."""
import json
import math
import os
from pathlib import Path
import threading
import unittest

from playwright.sync_api import expect, sync_playwright
from lesson import draw_assessment
from serve import Handler, ThreadingHTTPServer


class QuietHandler(Handler):
    def log_message(self, *args):
        pass


class AssessmentBrowserTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        engine = os.environ.get("V07_BROWSER", "chrome")
        if engine not in {"chrome", "webkit"}:
            raise ValueError(f"Unsupported V07_BROWSER: {engine}")
        cls.pw = sync_playwright().start()
        cls.addClassCleanup(cls.pw.stop)
        cls.browser = (cls.pw.webkit.launch() if engine == "webkit"
                       else cls.pw.chromium.launch(channel="chrome", headless=True))
        cls.addClassCleanup(cls.browser.close)
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
        cls.addClassCleanup(cls.server.server_close)
        cls.worker = threading.Thread(target=cls.server.serve_forever)
        cls.worker.start()
        cls.addClassCleanup(cls.worker.join)
        cls.addClassCleanup(cls.server.shutdown)
        cls.url = f"http://127.0.0.1:{cls.server.server_port}"

    def setUp(self):
        self.page = self.browser.new_page(viewport={"width":390,"height":844})
        self.errors = []
        self.draws = []
        self.page.on("pageerror", lambda error:self.errors.append(str(error)))
        self.page.on("request", lambda request:self.draws.append(request.url) if "/assessment" in request.url else None)
        self.page.route("**/*", lambda route:route.continue_() if route.request.url.startswith(self.url + "/") else route.abort())
        self.page.goto(self.url + "/?seed=42")

    def tearDown(self):
        self.assertEqual(self.errors, [])
        self.page.close()

    def begin(self):
        self.page.locator("#prediction").fill("Synthetic prediction: more mass slows the cycle.")
        self.page.locator("#lock").click()
        self.page.locator("#compare").click()
        expect(self.page.locator("#result")).to_be_visible()

    def test_draw_freeze_retry_reload_and_checkpoint(self):
        self.assertEqual(self.draws, [])
        self.assertEqual(set(self.page.request.get(self.url + "/cases").json()), {"reference"})
        self.begin()
        # Explore the first seeded choice. The eventual assessment must differ.
        explored = draw_assessment(42)
        for key, value in zip(("m","k","a"), (explored.mass,explored.stiffness,explored.amplitude)):
            self.page.locator("#"+key).fill(str(value))
        self.page.locator("#compare").click()
        expect(self.page.locator("#summary")).to_contain_text("1.571 s")
        self.page.locator("#branch").click()  # checkpoint predates the assessment
        self.page.locator("#next").click()
        expect(self.page.locator("#transfer")).to_be_visible()
        prompt = self.page.locator("#prompt").inner_text()
        self.assertEqual(len(self.draws), 1)
        attempt = self.page.evaluate("JSON.parse(sessionStorage.getItem('moxi-spring-assessment-v1'))")
        params = attempt["parameters"]
        self.assertNotEqual(params, vars(explored))
        self.assertEqual(set(params), {"mass","stiffness","amplitude"})
        self.assertFalse(attempt["frozen"])
        self.page.locator("#reveal").click()
        expect(self.page.locator("#answerError")).to_contain_text("Write an explanation")
        first = "First submitted explanation: compare m/k; amplitude does not set period."
        self.page.locator("#answer").fill(first)
        # Fail the model request; the explanation must freeze before any feedback.
        self.page.route("**/run?*",lambda route:route.abort("failed"))
        self.page.locator("#reveal").click()
        expect(self.page.locator("#answer")).to_have_attribute("readonly", "")
        expect(self.page.locator("#feedback")).to_be_empty()
        self.page.unroute("**/run?*")
        self.page.locator("#restore").click()
        expect(self.page.locator("#transfer")).to_be_hidden()
        expect(self.page.locator("#feedback")).to_be_empty()
        self.page.locator("#next").click()
        expect(self.page.locator("#prompt")).to_have_text(prompt)
        expect(self.page.locator("#answer")).to_have_value(first)
        self.assertEqual(len(self.draws), 1)
        self.page.locator("#reveal").click()
        expected = 2*math.pi*math.sqrt(params["mass"]/params["stiffness"])
        expect(self.page.locator("#feedback")).to_contain_text(f"Model period {expected:.3f} s")
        # Reload retains attempt, starts without disclosure, and does not redraw.
        self.page.reload()
        self.begin()
        self.page.locator("#next").click()
        expect(self.page.locator("#prompt")).to_have_text(prompt)
        expect(self.page.locator("#answer")).to_have_value(first)
        self.assertTrue(self.page.locator("#answer").evaluate("el=>el.readOnly"))
        expect(self.page.locator("#feedback")).to_be_empty()
        self.assertEqual(len(self.draws),1)
        self.assertTrue(self.page.evaluate("document.documentElement.scrollWidth <= innerWidth"))
        out = os.environ.get("ASSESSMENT_EVIDENCE")
        if out:
            target=Path(out)
            self.page.locator("#transfer").scroll_into_view_if_needed()
            self.page.screenshot(path=str(target / "assessment-recovered.png"))
            (target / "browser-result.json").write_text(json.dumps(dict(
                seed=42, explored=vars(explored),assessment=params,expected_period=expected,
                prompt=prompt,draw_requests=len(self.draws),first_explanation_frozen=True,
                reload_and_checkpoint_keep_case=True,restore_hides_feedback=True,
                network="loopback only",browser=self.browser.version),indent=2)+"\n")


    def test_predraw_history_survives_checkpoint_and_reload(self):
        self.begin()
        first = draw_assessment(42)
        for key, value in zip(("m", "k", "a"), (first.mass, first.stiffness, first.amplitude)):
            self.page.locator("#" + key).fill(str(value))
        self.page.locator("#compare").click()
        expect(self.page.locator("#summary")).to_contain_text("trial 1.571 s")
        self.page.locator("#branch").click()
        self.page.locator("#m").fill("9")
        self.page.locator("#compare").click()
        expect(self.page.locator("#summary")).to_contain_text("trial 2.721 s")
        self.page.locator("#restore").click()
        self.page.reload()
        history = self.page.evaluate("JSON.parse(sessionStorage.getItem('moxi-spring-explored-v1'))")
        self.assertIn([first.mass, first.stiffness, first.amplitude], [json.loads(key) for key in history])
        self.assertIn([9, 48, .7], [json.loads(key) for key in history])
        self.begin()
        self.page.locator("#next").click()
        expect(self.page.locator("#transfer")).to_be_visible()
        attempt = self.page.evaluate("JSON.parse(sessionStorage.getItem('moxi-spring-assessment-v1'))")
        self.assertNotEqual(attempt["parameters"], vars(first))

    def test_delayed_draw_is_discarded_before_persistence_when_edited(self):
        self.begin()
        pending = []
        self.page.route("**/assessment*", lambda route:pending.append((route, route.fetch())))
        self.page.locator("#next").click()
        self.page.wait_for_function("document.querySelector('#next').disabled")
        self.page.locator("#m").fill("3")
        self.assertEqual(len(pending), 1)
        route, response = pending.pop()
        route.fulfill(response=response)
        response.dispose()
        expect(self.page.locator("#next")).to_be_enabled()
        self.assertIsNone(self.page.evaluate("sessionStorage.getItem('moxi-spring-assessment-v1')"))
        expect(self.page.locator("#transfer")).to_be_hidden()
        self.page.unroute("**/assessment*")
        self.page.locator("#compare").click()
        expect(self.page.locator("#summary")).to_contain_text("trial 2.721 s")
        self.page.locator("#next").click()
        expect(self.page.locator("#transfer")).to_be_visible()


    def test_assessment_post_bounds_history_on_wire(self):
        url = self.url + "/assessment"
        self.assertEqual(self.page.request.get(url).status, 404)
        response = self.page.request.post(url, data=json.dumps({"seed":42,"explored":[]}),
            headers={"Content-Type":"application/json"})
        self.assertEqual(response.status, 200)
        self.assertEqual(set(response.json()), {"mass","stiffness","amplitude"})
        too_many = self.page.request.post(url, data=json.dumps({"seed":42,"explored":[[1,16,.5]]*1001}),
            headers={"Content-Type":"application/json"})
        self.assertEqual(too_many.status, 400)
        too_large = self.page.request.post(url, data=" "*65537,
            headers={"Content-Type":"application/json"})
        self.assertEqual(too_large.status, 400)
