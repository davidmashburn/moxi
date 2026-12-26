"""Exercise the storyboard against a fresh server and browser context."""
import argparse
import json
from pathlib import Path
from threading import Thread
from urllib.parse import parse_qs, urljoin, urlsplit

from playwright.sync_api import sync_playwright, expect

from app import Handler, ThreadingHTTPServer

STEPS = json.loads(Path(__file__).with_name("storyboard.json").read_text())


def verify(page, index):
    selected = [(), (), ("S-14",), (), ("S-14",), ("S-14",), ("S-14", "S-38"),
                ("S-14", "S-38"), ("S-38",), (), (), (), ("T-19",), ("T-19",),
                ("T-02", "T-19")][index]
    for selector in ("tbody a.picked", ".canvas a.picked"):
        assert page.locator(selector).all_text_contents() == list(selected)
    expect(page.locator("circle.picked")).to_have_count(int(bool(selected)))
    count = [4, 4, 4, 3, 4, 2, 2, 2, 2, 2, 2, 4, 4, 2, 2][index]
    expect(page.locator("#plot a")).to_have_count(count)
    delete = page.get_by_role("link", name="Delete selection")
    expect(delete).to_have_count(int(len(selected) == 1))
    if index in (0, 11):
        expect(page.locator(".status")).to_contain_text("Select an ID or plot mark")
    if index == 1:
        expect(page.locator("tbody a").first).to_be_focused()
    if index == 3:
        expect(page.locator(".status")).to_contain_text("S-14 (filtered)")
    if index == 7:
        expect(page.get_by_role("button", name="Delete selection")).to_be_disabled()
        expect(page.locator(".status")).to_contain_text("select one visible ID")
    if index in (9, 10):
        expect(page.locator(".status")).to_contain_text("S-38 (deleted)")
        expect(page.locator("#plot a").first).to_have_attribute("aria-label", "Select Slide A (S-14)")


def trace_mean(page, origin):
    """Follow the README exercise by keyboard, including a hidden contributor."""
    page.goto(origin)
    page.locator("tbody a").first.press("Enter")
    page.get_by_role("link", name="Group means").press("Enter")
    slide = page.locator(".means a").filter(has_text="Slide A")
    expect(slide).to_contain_text("1 of 2 selected")
    expect(slide).to_contain_text("(32 + 76) ÷ 2 = 54")
    expect(slide).to_have_attribute("href", page.locator("#plot a").first.get_attribute("href"))
    # Entering group mode jumps to the chart. Both plot links precede the readout.
    expect(slide).to_be_in_viewport()
    for target in (page.locator("#plot a").first, page.locator("#plot a").last, slide):
        page.keyboard.press("Tab")
        expect(target).to_be_focused()
    with page.expect_navigation():
        page.keyboard.press("Enter")
    expect(page.locator("tbody a.picked")).to_have_text(["S-14", "S-38"])
    page.get_by_role("link", name="Intensity ≥ 50").press("Enter")
    page.reload()
    expect(page.locator(".status")).to_contain_text("S-14 (filtered) · S-38 (visible)")
    expect(page.locator(".comparison")).to_contain_text("Mean intensity 54 before hiding S-14")
    expect(slide).to_contain_text("Intensity 76")
    expect(slide).not_to_contain_text("S-14")
    expect(page.locator(".canvas a.picked")).to_have_text(["S-38"])
    # Increasing S-14 by one brings a lower reading into the filtered mean.
    choices = page.locator(".trial")
    choices.get_by_text("49", exact=True).press("Enter")
    expect(slide).to_contain_text("Intensity 76")
    expect(page.locator(".comparison")).to_contain_text("62.5")
    expect(choices.get_by_text("50", exact=True)).to_have_accessible_description(
        "Try S-14 intensity Filter ≥ 50 · Current value 49 excluded"
    )
    choices.get_by_text("50", exact=True).press("Enter")
    page.reload()
    expect(slide).to_contain_text("(50 + 76) ÷ 2 = 63")
    expect(choices).to_contain_text("Filter ≥ 50 · Current value 50 included")
    expect(page.locator("tbody a.picked")).to_have_text(["S-14", "S-38"])
    expect(page.locator(".comparison")).to_have_count(0)
    page.go_back()
    expect(choices.locator("strong")).to_have_text("49")
    expect(slide).to_contain_text("Intensity 76")
    choices.get_by_text("Original 32", exact=True).press("Enter")
    expect(page.locator(".comparison")).to_contain_text("Mean intensity 54")
    page.get_by_role("link", name="Show all values").press("Enter")
    expect(page.locator(".comparison")).to_have_count(0)
    expect(slide).to_contain_text("2 of 2 selected")
    expect(slide).to_contain_text("(32 + 76) ÷ 2 = 54")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    print("PASS keyboard selection, filtered contributors and restored mean")


def trace_transit(page, origin):
    """Check Coastal contributors and the selection retained across history."""
    both = ["T-02", "T-19"]
    history = []

    def enter(target):
        for _ in range(page.locator("a").count() + 1):
            page.keyboard.press("Tab")
            if target.evaluate("el => el === document.activeElement"):
                break
        expect(target).to_be_focused()
        with page.expect_navigation():
            page.keyboard.press("Enter")

    def check(calculation, members, *, filtered=True, trial="", selected=both, deleted=False):
        params = dict(domain=["transit"], grouped=["1"], filtered=[str(int(filtered))],
                      selected=selected)
        if trial:
            params["trial"] = [trial]
        if deleted:
            params["deleted"] = ["T-02"]
        assert parse_qs(urlsplit(page.url).query, keep_blank_values=True) == params, page.url
        state = "deleted" if deleted else "visible" if "T-02" in members else "filtered"
        status = f"T-02 ({state})" + (" · T-19 (visible)" if selected == both else "")
        expect(page.locator(".status")).to_contain_text(status)
        picked = [key for key in members if key in selected]

        def check_target(link, keys):
            href = link.get_attribute("href")
            assert href
            target = urlsplit(urljoin(page.url, href))
            assert target._replace(query="", fragment="").geturl() == origin, href
            assert parse_qs(target.query, keep_blank_values=True) == dict(params, selected=keys), href

        visible = members + ["T-31", "T-68"]
        rows = {"T-02": ["Coastal", "1", trial or "18"], "T-19": ["Coastal", "5", "46"],
                "T-31": ["Upland", "3", "35"], "T-68": ["Upland", "8", "72"]}
        expect(page.locator("tbody td")).to_have_text(
            [cell for key in visible for cell in [key, *rows[key]]])
        for selector in ("tbody", ".canvas"):
            links = page.locator(selector + " a")
            expect(links).to_have_text(visible)
            for index, key in enumerate(visible):
                link = links.nth(index)
                expect(link).to_have_accessible_name(key)
                check_target(link, [key])
            assert page.locator(selector + " a.picked").all_text_contents() == picked
        names = ", ".join(members)
        point = page.locator("#plot a").first
        expect(point).to_have_accessible_name(f"Select Coastal ({names})")
        check_target(point, members)
        expect(point.locator("circle.picked")).to_have_count(int(bool(picked)))
        mean = page.locator(".means a").first
        distance = 3 if members == both else 5
        count = f" · {len(picked)} of {len(members)} selected" if picked else ""
        readout = f"Coastal {names} Distance (km) {distance}{count} Boardings {calculation}"
        expect(mean).to_have_text(readout)
        expect(mean).to_have_accessible_name(readout)
        expect(mean).to_have_attribute("href", point.get_attribute("href"))
        if deleted:
            expect(page.locator(".trial")).to_have_count(0)
        else:
            expect(page.locator(".trial strong")).to_have_text(trial or "Original 18")

    def visit(target, calculation, members, **options):
        enter(target)
        check(calculation, members, **options)
        history.append((page.url, calculation, members, options))

    page.goto(origin)
    for name in ("Transit stops", "Group means"):
        enter(page.get_by_role("link", name=name, exact=True))
    visit(page.get_by_role("link", name="Select Coastal (T-02, T-19)"),
          "(18 + 46) ÷ 2 = 32", both, filtered=False)
    visit(page.get_by_role("link", name="Boardings ≥ 30"), "46", ["T-19"])
    choices = page.locator(".trial")
    visit(choices.get_by_text("29", exact=True), "46", ["T-19"], trial="29")
    visit(choices.get_by_text("30", exact=True), "(30 + 46) ÷ 2 = 38", both, trial="30")
    visit(page.locator("tbody").get_by_text("T-02", exact=True),
          "(30 + 46) ÷ 2 = 38", both, trial="30", selected=["T-02"])
    enter(page.get_by_role("link", name="Delete selection"))
    check("46", ["T-19"], selected=["T-02"], deleted=True)
    for url, calculation, members, options in reversed(history):
        for navigate in (page.go_back, page.reload):
            navigate()
            expect(page).to_have_url(url)
            check(calculation, members, **options)
    print("PASS transit keyboard, deletion, Back and reload", page.viewport_size)


def run(output):
    if output:
        output.mkdir(parents=True, exist_ok=True)
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, sync_playwright() as pw:
        Thread(target=server.serve_forever, daemon=True).start()
        browser = pw.chromium.launch()
        page = browser.new_page(viewport={"width": 1280, "height": 800}, device_scale_factor=2)
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        origin = f"http://127.0.0.1:{server.server_port}/"
        for index, (_, operation, selector, action, _) in enumerate(STEPS):
            if operation == "open":
                page.goto(origin)
            elif operation == "tab":
                for _ in range(10):
                    page.keyboard.press("Tab")
                    if page.locator(selector).first.evaluate("el => el === document.activeElement"):
                        break
            elif operation == "enter":
                with page.expect_navigation():
                    page.keyboard.press("Enter")
            elif operation == "reload":
                page.reload()
            elif operation == "click":
                with page.expect_navigation():
                    page.locator(selector).first.click()
            else:
                raise ValueError(operation)
            page.wait_for_load_state()
            verify(page, index)
            if output:
                page.screenshot(path=output / f"step-{index + 1:02}.png")
            print("PASS", action)
        page.set_viewport_size({"width": 390, "height": 844})
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        # Filter the selected Coastal mean down to one visible contributor.
        coastal = page.locator(".means a").filter(has_text="Coastal")
        expect(coastal).to_contain_text("(18 + 46) ÷ 2 = 32")
        page.locator("nav a").first.click()
        page.reload()
        expect(page.locator(".status")).to_contain_text("T-02 (filtered) · T-19 (visible)")
        expect(coastal).to_contain_text("Boardings 46")
        expect(coastal).not_to_contain_text("T-02")
        expect(page.locator("#plot a").first).to_have_attribute("aria-label", "Select Coastal (T-19)")
        for selector in ("tbody a.picked", ".canvas a.picked", "nav a.picked"):
            link = page.locator(selector)
            page.mouse.move(0, 0)
            background = link.evaluate("el => getComputedStyle(el).backgroundColor")
            link.hover()
            expect(link).to_have_css("background-color", background)
        page.locator("nav a").first.click()
        page.locator(".canvas a").last.click()
        expect(page.locator(".status")).to_contain_text("T-68 (visible)")
        trace_mean(page, origin)
        assert page.goto(origin + "?domain=transit&selected=S-14").status == 400
        for suffix in ("filtered=1", "selected=", "grouped=2"):
            response = page.goto(origin + "?selected=S-14&filtered=1&delete=1&" + suffix)
            assert response.status == 400
        for width, height in ((390, 844), (1280, 800)):
            page.set_viewport_size({"width": width, "height": height})
            trace_transit(page, origin)
        assert not errors, errors
        browser.close()
        server.shutdown()
        print("PASS narrow canvas selection and cross-domain rejection")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, help="save the fifteen replay frames")
    run(parser.parse_args().output)
