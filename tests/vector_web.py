"""Exercise the actual hosted Mojo application and WebAssembly boundary."""
from pathlib import Path
import argparse
from playwright.sync_api import sync_playwright, expect

parser = argparse.ArgumentParser()
parser.add_argument("--engine", choices=("chrome","chromium","webkit","firefox"), default="chromium")
parser.add_argument("--page", type=Path, default=Path("output/vector/web/index.html"))
args = parser.parse_args()

def pen(page, y, inverted=False, cancel=False, horizontal=False):
    page.evaluate("""([y,inverted,cancel,horizontal]) => {
        const el = document.querySelector("canvas");
        function point(type,x,pressure) {
            return new PointerEvent(type,{pointerType:"pen",pointerId:42,
              clientX:x,clientY:y,pressure,tiltX:horizontal?60:0,tiltY:horizontal?0:60,
              altitudeAngle:Math.PI/6,azimuthAngle:horizontal?0:Math.PI/2,
              button:inverted?5:0,buttons:inverted?32:1});
        }
        el.dispatchEvent(point("pointerdown",230,.2));
        // Construct in timestamp order, including the last sample in the batch.
        const batch = [point("pointermove",315,.4),point("pointermove",420,.7),
                       point("pointermove",560,.85)];
        const move = batch[2];
        Object.defineProperty(move,"getCoalescedEvents",{value:()=>batch});
        el.dispatchEvent(move);
        el.dispatchEvent(point(cancel?"pointercancel":"pointerup",650,0));
    }""", [y,inverted,cancel,horizontal])

def visible(page, y, ink):
    page.wait_for_function("""([y,ink]) => {
        const c = document.querySelector("canvas");
        return (c.getContext("2d").getImageData(420,y,1,1).data[0] < 230) === ink;
    }""",arg=[y,ink])

def exercise(page):
    errors = []
    page.on("pageerror",lambda err: errors.append(str(err)))
    page.set_default_timeout(5000)
    page.goto(args.page.resolve().as_uri())
    def button(title):
        return page.get_by_title(title,exact=True)
    def menu():
        button("Files and export").click()
        expect(button("Drawings")).to_be_visible()
    def export(title):
        menu()
        with page.expect_download() as download:
            button(title).click()
        return download.value.path().read_bytes()
    def load(data):
        menu()
        with page.expect_file_chooser() as chooser:
            button("Open SVG / PNG").click()
        with page.expect_navigation():
            chooser.value.set_files({"name":"Roundtrip.svg","mimeType":"image/svg+xml","buffer":data})
        expect(button("Undo")).to_be_visible()
    try:
        expect(button("Undo")).to_be_disabled()
        page.mouse.move(200,260)
        page.mouse.down()
        page.mouse.move(710,260,steps=12)
        page.mouse.up()
        visible(page,260,True)
        expect(button("Undo")).to_be_enabled()
        page.keyboard.press("Control+z")
        visible(page,260,False)
        expect(button("Redo")).to_be_enabled()
        page.keyboard.press("Control+Shift+z")
        visible(page,260,True)
        pen(page,350)
        visible(page,350,True)
        # A constant-width emulated mouse path would not pass this pen check.
        thickness = page.evaluate("""() => [255,540].map(x => {
            const data = document.querySelector('canvas').getContext('2d').getImageData(x,330,1,40).data;
            return data.reduce((sum,v,i) => sum + (i%4 === 0 ? 255-v : 0),0);
        })""")
        assert thickness[0] < thickness[1], thickness
        pen(page,350,inverted=True)
        visible(page,350,False)
        pen(page,390)
        visible(page,390,True)
        pen(page,460,cancel=True)
        # Force more than one IndexedDB cursor batch. Space these points away
        # from the samples used for pixel assertions and exercise session replay.
        page.evaluate("""() => {
            const canvas = document.querySelector("canvas");
            for (let i=0;i<270;i++) {
                for (const type of ["pointerdown","pointerup"])
                    canvas.dispatchEvent(new PointerEvent(type, {
                        pointerType:"pen",pointerId:33,pressure:.6,clientX:200+i,clientY:560}));
            }
        }""")
        menu()
        expect(page.get_by_text("272 marks",exact=False)).to_be_visible()
        button("Files and export").click()
        # WebKit may cancel outstanding transactions during a reload, even
        # with a beforeunload handler. Wait for the journal to acknowledge.
        expect(page.locator("canvas")).to_have_attribute("aria-busy", "false", timeout=30000)
        page.reload()
        expect(button("Undo")).to_be_enabled()
        for y,ink in [(260,True),(350,False),(390,True),(460,False)]:
            visible(page,y,ink)
        menu()
        expect(page.get_by_text("272 marks",exact=False)).to_be_visible()
        button("Files and export").click()
        print("Passed mouse, shortcut history, coalesced pen, inversion, cancellation, reload")
        svg = export("Save editable SVG · includes hidden layers")
        assert b"<svg" in svg and b"<path" in svg
        assert b"<path" in export("Plain SVG")
        assert export("PNG  2048×1304").startswith(b"\x89PNG\r\n\x1a\n")
        load(svg)
        visible(page,390,True)
        expect(button("Undo")).to_be_disabled()
        load(b'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="652">'
             b'<path fill="#000" d="M 250 100 L 550 100 L 550 400 L 250 400 Z"/></svg>')
        visible(page,300,True)
        print("Passed PNG, both SVG exports, editable import, path import")
        menu()
        with page.expect_navigation():
            button("Save a copy without history").click()
        visible(page,300,True)
        menu()
        button("Drawings").click()
        with page.expect_navigation():
            page.get_by_role("button",name="New drawing").click()
        expect(button("Undo")).to_be_disabled()
        visible(page,300,False)
        button("Brushes, Ink").click()
        button("Tilt").click()
        pen(page,280,horizontal=True)
        visible(page,280,True)
        pen(page,400)
        visible(page,400,True)
        coverage = page.evaluate("""() => [280,400].map(y => {
            const data = document.querySelector('canvas').getContext('2d').getImageData(420,y-20,1,40).data;
            return data.reduce((sum,v,i) => sum + (i%4 === 0 ? 255-v : 0),0);
        })""")
        assert coverage[1] > 2 * coverage[0], coverage
        print("Passed pressure and directional tilt response, 272-mark paged replay")
        load(Path("examples/vector_editor/fixtures/moth.svg").read_bytes())
        expect(page.get_by_text("Moxi Ink",exact=True)).to_be_visible()
        menu()
        expect(page.get_by_text("19 marks",exact=False)).to_be_visible()
        button("Files and export").click()
        page.set_viewport_size(dict(width=412,height=884))
        menu()
        expect(button("Open SVG / PNG")).to_be_in_viewport()
        assert not errors, errors
        expect(page.locator("#notice")).to_be_hidden()
        print("Passed copy, library, new drawing and compact layout")
    except Exception:
        print(errors,page.locator("body").inner_text()[:320])
        raise

with sync_playwright() as pw:
    browser = (pw.chromium.launch(channel="chrome") if args.engine == "chrome"
               else getattr(pw,args.engine).launch())
    print(args.engine,browser.version)
    exercise(browser.new_page(viewport=dict(width=1024,height=768)))
    browser.close()
