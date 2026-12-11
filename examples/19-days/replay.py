"""Capture the real example in Chrome and check its pointer and keyboard behavior."""
import argparse
from contextlib import contextmanager
from pathlib import Path
from threading import Thread

from playwright.sync_api import expect, sync_playwright
from renderer import Handler, ThreadingHTTPServer


@contextmanager
def serve():
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}"
        finally:
            server.shutdown()
            thread.join()


def replay(output):
    output.mkdir(exist_ok=True, parents=True)
    with serve() as url, sync_playwright() as pw:
        browser = pw.chromium.launch(channel="chrome")
        print("Chrome", browser.version)
        page = browser.new_page(viewport={"width":650, "height":302}, device_scale_factor=1)
        page.goto(url)
        tree = page.get_by_role("tree")
        topics = tree.get_by_role("treeitem")
        expect(topics).to_have_count(44)
        page.screenshot(path=output / "map.png")
        calendar = topics.get_by_text("calendaring", exact=True)
        branch = page.get_by_role("treeitem", name="calendaring", exact=True)
        calendar.click()
        expect(branch).to_be_focused()
        page.mouse.click(630, 280)
        expect(branch).to_have_attribute("aria-selected", "true")
        calendar.dblclick()
        expect(topics).to_have_count(37)
        expect(branch).to_have_attribute("aria-expanded", "false")
        page.screenshot(path=output / "folded.png")
        page.keyboard.press("Space")
        expect(topics).to_have_count(44)
        page.keyboard.press("ArrowDown")
        online = page.get_by_role("treeitem", name="Online/Connected", exact=True)
        expect(online).to_be_focused()
        page.keyboard.press("Enter")
        expect(topics).to_have_count(41)
        page.keyboard.press("Enter")
        expect(topics).to_have_count(44)
        page.set_viewport_size({"width":360, "height":600})
        page.reload()
        expect(topics).to_have_count(44)
        assert tree.bounding_box()["width"] == 360
        page.get_by_text("emacs",exact=True).dblclick()
        expect(topics).to_have_count(43)
        browser.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    replay(parser.parse_args().output)
