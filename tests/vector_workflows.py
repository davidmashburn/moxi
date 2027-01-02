"""Exercise node editing, page layout and repeats through the hosted app."""
import base64
import argparse
import io
import math
from pathlib import Path
import re
import struct
import zipfile
import xml.etree.ElementTree as ET

from playwright.sync_api import expect, sync_playwright

SVG = b'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="652">'
ART = (SVG + b'<path fill="#1C8875" d="M 180 300 L 350 120 L 520 300 L 350 390 Z"/>'
       b'<path fill="#EB7740" d="M 605 190 L 670 190 L 670 270 L 605 270 Z"/>'
       b'<path fill="#3757AA" d="M 725 300 L 840 300 L 840 450 L 725 450 Z"/></svg>')
PAIR = (SVG + b'<path fill="#1C8875" d="M 100 100 L 380 100 L 380 310 L 100 310 Z"/>'
        b'<path fill="#EB7740" d="M 250 120 L 550 120 L 550 350 L 250 350 Z"/></svg>')
CAP = (SVG + b'<path fill="#1C8875" d="M 200 250 C 200 150 400 150 400 250 L 400 350 L 200 350 Z"/>'
       b'<path fill="#EB7740" d="M 300 120 L 460 120 L 460 310 L 300 310 Z"/></svg>')
HOLE = (SVG + b'<path fill="#1C8875" d="M 100 100 L 380 100 L 380 310 L 100 310 Z"/>'
        b'<path fill="#EB7740" d="M 250 120 L 270 120 L 270 150 L 250 150 Z"/></svg>')
STACK = (SVG + b'<path fill="#1C8875" d="M 100 100 L 380 100 L 380 310 L 100 310 Z"/>'
         b'<path fill="#EB7740" d="M 250 120 L 550 120 L 550 350 L 250 350 Z"/>'
         b'<path fill="#3757AA" d="M 300 160 L 610 160 L 610 400 L 300 400 Z"/></svg>')
DENSE = (SVG + b'<path fill="#1C8875" d="M 100 100 L 125 102 L 150 100 L 175 102 L 200 100 '
         b'L 225 102 L 250 100 L 275 102 L 300 100 L 300 280 L 100 280 Z"/></svg>')
LEAF = SVG + b'<path fill="#1C8875" d="M 130 125 C 150 80 190 80 210 120 L 162 176 Z"/></svg>'
OUTLINE = (SVG + b'<path fill="none" stroke="#125e98" stroke-width="12" stroke-linejoin="round" '
           b'stroke-linecap="round" d="M 140 300 C 200 120 300 120 360 300 L 540 200 C 600 120 750 220 820 300"/></svg>')
EDITABLE = "Save editable SVG · includes hidden layers"
MIXED_EDITABLE = "Save editable SVG · keeps hidden data"
PLAIN = "Plain SVG"
FILES = "Files and export"


def paths(data):
    return [node.get("d") for node in ET.fromstring(data).findall(".//{*}path")]


def numbers(d):
    return [float(v) for v in re.findall(r"-?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?", d)]


def check_close(actual, expected):
    assert len(actual) == len(expected)
    assert all(math.isclose(a,b,abs_tol=1e-6) for a,b in zip(actual,expected)), (actual,expected)


def exercise(page, args):
    def button(name):
        return page.get_by_title(name,exact=True)

    def click(*names):
        for name in names:
            button(name).click()

    def capture(name):
        if args.evidence:
            page.screenshot(path=args.evidence / f"{name}.png")

    def drag(x, y, to_x, to_y):
        page.mouse.move(x,y)
        page.mouse.down()
        page.mouse.move(to_x,to_y,steps=5)
        page.mouse.up()

    def load(art, status="Moxi Ink"):
        click(FILES)
        with page.expect_file_chooser() as chooser:
            click("Open artwork")
        with page.expect_navigation():
            chooser.value.set_files(dict(name="Fixture.svg",mimeType="image/svg+xml",buffer=art))
        expect(page.get_by_text(status,exact=True)).to_be_visible()
        expect(button("Undo")).to_be_disabled()

    def export(name=None, title=PLAIN):
        click(FILES)
        with page.expect_download() as download:
            click(title)
        data = download.value.path().read_bytes()
        expect(button("Open artwork")).to_be_hidden()
        if args.evidence and name:
            (args.evidence / f"{name}.svg").write_bytes(data)
        return data

    def reload(timeout=None):
        expect(page.locator("canvas")).to_have_attribute("aria-busy","false",timeout=30000)
        page.reload(timeout=timeout)
        expect(button("Undo")).to_be_enabled(timeout=timeout)

    def expect_guide(x,y,w,h,minimum):
        # The preview lives on the same canvas as the drawing and disappears on cancel.
        page.wait_for_function("""([x,y,w,h,minimum]) => {
            const p = document.querySelector('canvas').getContext('2d').getImageData(x,y,w,h).data;
            let count = 0;
            for (let i=0; i<p.length; i+=4) if (p[i+2]-p[i]>60 && p[i+2]-p[i+1]>35) count++;
            return minimum ? count >= minimum : count === 0;
        }""", arg=[x,y,w,h,minimum])

    errors = []
    page.on("pageerror",lambda err: errors.append(str(err)))
    page.set_default_timeout(7000)
    def slider(name, fraction):
        control = button(name)
        expect(control).to_be_visible()
        bounds = control.bounding_box()
        control.click(position=dict(x=round(bounds["width"]*fraction),y=22))

    def nib_value(label,value):
        button(label).evaluate("""(slider,value) => {
            slider.valueAsNumber=value;
            slider.dispatchEvent(new Event('input',{bubbles:true}));
        }""",value)
        # The host can republish a normalized slider as Float32.
        actual = float(button(label).input_value())
        assert math.isclose(actual,value,abs_tol=1e-7), (label,actual,value)

    page.goto(args.page.resolve().as_uri())
    expect(button("Edit")).to_be_enabled(timeout=30000)
    def expect_red(*pixels):
        # Controls can update before the browser presents a new canvas frame.
        page.wait_for_function("""samples => {
            const ctx = document.querySelector('canvas').getContext('2d');
            return samples.every(([x,y,lo,hi]) => {
                const red = ctx.getImageData(x,y,1,1).data[0];
                return lo <= red && red <= hi;
            });
        }""",arg=pixels)

    # A first gesture must create the document header as well as the group.
    click("Brushes, Ink","Mirror","Flip X","Flip Y")
    capture("mirror-tools")
    click("Brushes, Ink")
    page.mouse.move(120,180)
    page.mouse.down()
    page.mouse.move(300,180,steps=6)
    checks = [(x,y,0,65) for x in (230,794) for y in (180,584)]
    expect_red(*checks)
    capture("mirror-live")
    page.mouse.up()
    mirrored = export("mirror")
    assert len(paths(mirrored)) == 4
    click("Undo")
    expect(button("Undo")).to_be_disabled()
    expect_red(*[(x,y,235,255) for x,y,_,_ in checks])
    click("Redo")
    reload()
    assert export() == mirrored
    click("Undo","Brushes, Ink","Pencil","Mirror","Brushes, Pencil")
    drag(120,280,300,280)
    mirror_pen = export("mirror-pencil")
    assert len(paths(mirror_pen)) == 2
    check_close(numbers(paths(mirror_pen)[1]),[904,224,724,224])
    reload()
    assert export() == mirror_pen
    click("Undo")
    print("Passed live four-way ink, mirrored Pencil, first-stroke recovery and group undo")

    page.mouse.click(155,175)
    click("Edit","Box","Select all","Transform","Grid",*(["More columns"]*5))
    capture("repeat-dot")
    expect_guide(168,168,52,19,5)
    click("Cancel","Edit","Undo","Brushes, Ink","Shape","Polygon","More sides")
    drag(120,140,360,380)
    click("Star","More tips")
    slider("Star inner radius",0.5)
    drag(405,140,645,380)
    click("Rounded rectangle")
    slider("Corner radius",0.5)
    drag(690,140,930,380)
    capture("shapes")
    shapes = paths(export("shapes"))
    assert len(shapes)==3 and all(d.endswith("Z") for d in shapes)
    assert len(numbers(shapes[0]))==14 and len(numbers(shapes[1]))==24
    star = numbers(shapes[1])
    check_close([math.hypot(star[2]-525,star[3]-204)],[60])
    assert shapes[2].count("C")==8
    check_close(numbers(shapes[2])[:2],[750,84])
    click("Layers, layer 1")
    # The Layers panel spans x=179..845 here. Its label must block
    # drawing, while both uncovered canvas margins still accept strokes.
    def layer_pointer(kind, start, finish):
        page.evaluate("""([pointerType,start,finish]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,y] of [["pointerdown",start,590],["pointermove",finish,545],["pointerup",finish,545]]) {
                const end = type === "pointerup";
                canvas.dispatchEvent(new PointerEvent(type,{pointerType,pointerId:76,
                    clientX:x,clientY:y,button:0,buttons:end?0:1,pressure:end?0:1}));
            }
        }""",[kind,start,finish])
    drag(250,590,245,545)
    for kind in ("touch","pen"):
        layer_pointer(kind,250,245)
    expect(button("+ Pixels")).to_be_visible()
    drag(175,590,245,545)
    expect(button("+ Pixels")).to_be_hidden()
    for kind in ("touch","pen"):
        click("Layers, layer 1")
        layer_pointer(kind,850,920)
        expect(button("+ Pixels")).to_be_hidden()
    assert len(paths(export()))==6
    click("Undo","Undo","Undo")
    reload()
    assert paths(export()) == shapes
    print("Passed dot preview, polygon sides, star tips, corner radius, layer hit region and replay")

    # A copy mixes Pen records with a pressure block. After reopening,
    # only subsequent strokes belong to its history.
    drag(150,510,440,560)
    mixed_copy = export()
    assert len(paths(mixed_copy)) == 4
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    assert export() == mixed_copy
    drag(300,612,450,612)
    edited_copy = export()
    assert edited_copy != mixed_copy
    reload()
    assert export() == edited_copy
    click("Undo")
    expect(button("Undo")).to_be_disabled()
    assert export() == mixed_copy
    click("Redo")
    assert export() == edited_copy
    load(export(title=EDITABLE))
    assert export() == edited_copy
    expect(button("Undo")).to_be_disabled()
    print("Passed mixed pressure and Pen copy, cold edit history and editable import")

    # Select anchor positions independently of segments and control handles.
    cuff = (SVG+b'<path fill="#125e98" d="M180 180C240 110 330 110 380 200L540 180L540 420H180Z"/></svg>')
    load(cuff)
    before = export()
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points")
    expect(button("Apply")).to_be_disabled()
    drag(140,190,425,285)
    expect(page.get_by_text("2 of 5 · Tap or drag to select",exact=True)).to_be_visible()
    click("Average Y","Move")
    drag(240,255,300,305)
    expect_red((290,213,253,255),(300,295,18,18),(410,412,18,18))
    capture("points")
    # Coincident endpoints can still enclose area with offset handles.
    click("Reset","All","Average both")
    expect(button("Apply")).to_be_enabled()
    click("Reset","Clear")
    expect(button("Move")).to_be_disabled()
    page.mouse.click(180,236)
    page.mouse.click(380,256)
    click("Average Y","Move")
    drag(240,255,300,305)
    page.keyboard.press("Escape")
    click("Done")
    assert export()==before
    click("Path","Points","Lasso")
    page.mouse.move(145,205)
    page.mouse.down()
    for x,y in ((330,190),(425,225),(420,282),(260,272),(140,275)):
        page.mouse.move(x,y,steps=4)
    page.mouse.up()
    expect(page.get_by_text("2 of 5 · Tap or drag to select",exact=True)).to_be_visible()
    click("Average Y","Move")
    drag(240,255,300,305)
    click("Apply","Done")
    moved = export("points")
    check_close(numbers(paths(moved)[0]),[240,240,300,170,390,150,440,240,540,180,540,420,180,420])
    click("Undo")
    assert export()==before
    click("Redo")
    reload()
    assert export()==moved
    load(export(title=EDITABLE))
    assert export()==moved
    click("Edit")
    page.mouse.click(240,296)
    click("Path","Points","Clear","Box")
    drag(515,205,580,510)
    click("Add")
    drag(160,451,200,506)
    expect(page.get_by_text("3 of 5 · Tap or drag to select",exact=True)).to_be_visible()
    click("Average X","Apply","Done")
    check_close(numbers(paths(export())[0])[-6:],[420,180,420,420,420,420])
    click("Undo")
    assert export()==moved
    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M200 180H460V360H200Z"/></svg>')
    initial = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Points")
    click("All","Average both")
    expect(page.get_by_text("Cannot collapse or overstretch path",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_disabled()
    click("Reset")
    drag(150,200,515,450)
    click("Move")
    drag(240,280,300,295)
    expect_red((230,312,18,18),(475,326,255,255))
    click("Apply","Done")
    loops = export("points-compound")
    check_close(numbers(paths(loops)[0]),[100,100,640,100,640,460,100,460,260,195,520,195,520,375,260,375])
    assert ET.fromstring(loops).find(".//{*}path").get("fill-rule")=="evenodd"
    reload()
    assert export()==loops
    click("Undo")
    assert export()==initial
    load(SVG+b'<path d="M100 100H440L680 400" fill="none" stroke="#445599" stroke-width="12" stroke-linecap="round" stroke-linejoin="round"/></svg>')
    click("Edit")
    page.mouse.click(100,156)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    expect(button("Points")).to_be_visible()
    capture("points-path-compact")
    click("Points","All","Move")
    expect(button("Move")).to_have_attribute("aria-pressed","true")
    capture("points-compact")
    drag(140,320,160,340)
    expect(button("Apply")).to_be_enabled()
    click("Cancel","Done")
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    print("Passed point sets, average, handle offsets, box, lasso, compound, history and compact")

    # Align a selection without disturbing the other corners or changing the paint.
    load(cuff)
    initial = export()
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points","Align")
    expect(button("Left")).to_be_disabled()
    click("Align")
    drag(150,195,428,298)
    click("Align")
    expect(button("Space X")).to_be_disabled()
    expect(button("Right")).to_be_enabled()
    click("Align")
    drag(150,195,592,298)
    click("Align","Space X","Top")
    capture("points-align")
    click("Apply","Done")
    spaced = export("points-align")
    check_close(numbers(paths(spaced)[0]),[180,180,240,110,310,90,360,180,540,180,540,420,180,420])
    reload()
    assert export()==spaced
    click("Undo")
    assert export()==initial
    click("Redo","Edit")
    page.mouse.click(180,236)
    click("Path","Points")
    drag(150,195,592,298)
    click("Align","Space X","Top")
    expect(button("Apply")).to_be_disabled()
    click("Cancel")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","All","Align","Gap Y")
    expect(button("Apply")).to_be_enabled()
    for name in ("Left","Right","Top","Bottom","Gap X","Gap Y","Align","Nodes","Turn","Apply","Cancel"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    capture("points-align-compact")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export()==spaced
    print("Passed align and distribute points across both layouts, controls, no-op, undo and replay")

    # Follow a single boundary through a seam without touching its neighbor.
    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M200 180H460V360H200Z"/></svg>')
    baseline = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Points","Clear")
    page.mouse.click(200,236)
    click("Align","Select","Grow")
    expect(page.get_by_text("3 of 8 · Select along path",exact=True)).to_be_visible()
    click("Shrink","Next","Contour")
    expect(page.get_by_text("4 of 8 · Select along path",exact=True)).to_be_visible()
    click("Invert")
    expect(button("Grow")).to_be_disabled()
    expect(button("Invert all")).to_be_enabled()
    click("Invert all")
    expect(page.get_by_text("8 of 8 · Select along path",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_disabled()
    click("Align","Clear")
    page.mouse.click(200,236)
    click("Align","Select","Previous","Next","Grow","Invert")
    expect(page.get_by_text("1 of 8 · Select along path",exact=True)).to_be_visible()
    capture("select-contour")
    click("Align","Move")
    drag(300,280,340,295)
    click("Apply","Done")
    shifted = export("select-contour")
    check_close(numbers(paths(shifted)[0]),[100,100,640,100,640,460,100,460,200,180,460,180,500,375,200,360])
    reload()
    assert export()==shifted
    click("Undo")
    assert export()==baseline
    click("Redo")
    assert export()==shifted
    load(SVG+b'<path d="M100 100H440L680 400" fill="none" stroke="#445599" stroke-width="12" stroke-linecap="round" stroke-linejoin="round"/></svg>')
    click("Edit")
    page.mouse.click(100,156)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","Align","Select")
    for name in ("Grow","Shrink","Prev","Next","Path","Invert","Inv all"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    expect(button("Prev")).to_be_disabled()
    click("Next","Next")
    expect(button("Next")).to_be_disabled()
    expect(button("Prev")).to_be_enabled()
    capture("select-compact")
    click("Cancel","Done")
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    print("Passed Grow, Shrink, shift, contour, invert, compact endpoints and replay")

    # Soften just the crown. A cancelled drag must restore the prior radius.
    load(SVG+b'<path fill="#125e98" d="M180 180H540V420H180Z"/></svg>')
    baseline = export()
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points","Clear")
    drag(145,185,580,284)
    click("Align","Handles","Corners")
    expect(page.get_by_text("16 · 2 corners · 0 limited",exact=True)).to_be_visible()
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,x,y] of [["pointerdown",208,264],["pointermove",225,281],["pointercancel",225,281]])
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:75,
                clientX:x,clientY:y,button:0,buttons:type==="pointercancel"?0:1,pressure:.5}));
    }""")
    expect(page.get_by_text("16 · 2 corners · 0 limited",exact=True)).to_be_visible()
    slider("Corner size",.99)
    expect(page.get_by_text("2 limited",exact=False)).to_be_visible()
    click("Invert","Back")
    expect(button("Apply")).to_be_disabled()
    click("Corners")
    drag(208,264,225,281)
    expect(page.get_by_text("40 · 2 corners · 0 limited",exact=True)).to_be_visible()
    capture("select-rounded")
    click("Smaller corner","Larger corner","Bevel","Set")
    expect(page.get_by_text("4 of 6 · Drag a round handle",exact=True)).to_be_visible()
    click("Apply","Done")
    bevel = export("select-corners")
    check_close(numbers(paths(bevel)[0]),[180,220,220,180,500,180,540,220,540,420,180,420])
    reload()
    assert export()==bevel
    click("Undo")
    assert export()==baseline
    click("Redo")
    assert export()==bevel
    click("Undo","Edit")
    page.mouse.click(180,236)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","All","Align","Nodes")
    for name in ("Corner","Smooth","Equal","Line","Curve","Single","Round"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    click("Round","Invert")
    for name in ("Smaller corner","Larger corner","Corner size","Round","Bevel","Invert","Back","Set"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    capture("select-corners-compact")
    click("Back","Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export()==baseline
    print("Passed shared corner grip, cancel, clamp, bevel, both layouts and replay")

    # Sculpt one connected row and retain the pen's last measured pressure at lift.
    ridge = (SVG+b'<path d="M100 220H200H300H400H500" fill="none" stroke="#125e98" '
             b'stroke-width="12" stroke-linecap="round" stroke-linejoin="round"/></svg>')
    load(ridge)
    baseline = export()
    click("Edit")
    page.mouse.click(300,276)
    click("Path","Points","All","Sculpt")
    drag(260,308,260,206)
    expect(page.get_by_text("Start on a selected point",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_disabled()
    drag(304,278,304,198)
    expect_red((213,231,18,18),(300,212,253,255),(132,263,18,18))
    capture("sculpt")
    click("Apply","Done")
    hill = export("sculpt")
    check_close(numbers(paths(hill)[0]),[100,220,200,180,300,140,400,180,500,220])
    click("Undo")
    assert export()==baseline
    page.mouse.click(300,276)
    click("Path","Points","All","Sculpt")
    def pull_pen(pressure,stop):
        page.evaluate("""([p,stop]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,y,force] of [["pointerdown",276,.5],["pointermove",196,p],[stop,196,0]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:63,
                    clientX:300,clientY:y,button:0,buttons:type===stop?0:1,pressure:force}));
        }""",[pressure,stop])
    pull_pen(.75,"pointercancel")
    expect(button("Apply")).to_be_disabled()
    expect_red((208,276,18,18),(205,225,253,255))
    pull_pen(.25,"pointerup")
    expect_red((213,240,18,18),(213,222,253,255))
    click("Reset","All","Sculpt")
    pull_pen(.75,"pointerup")
    expect_red((213,222,18,18),(213,240,253,255))
    click("Apply","Done")
    broad_hill = export("sculpt-pen")
    check_close(numbers(paths(broad_hill)[0]),[100,220,200,170,300,140,400,170,500,220])
    expect(button("Redo")).to_be_disabled()
    reload()
    assert export()==broad_hill
    click("Undo")
    assert export()==baseline
    click("Redo","Edit")
    page.mouse.click(300,196)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","All","Sculpt")
    expect(button("Sculpt")).to_be_in_viewport()
    assert button("Sculpt").bounding_box()["width"]>=44
    drag(105,283,118,316)
    expect(button("Apply")).to_be_enabled()
    capture("sculpt-compact")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export()==broad_hill
    print("Passed sculpt selection, miss, offsets, pressure and lift, cancel, recovery and phone")

    # Turn a pair of anchors with their handles, leaving the other corners alone.
    petal = SVG+b'<path fill="#125e98" d="M180 180C240 110 330 110 380 200L540 180L540 420H180Z"/></svg>'
    load(petal)
    baseline = export()
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points")
    drag(150,195,428,298)
    click("Align","Transform")
    expect(button("Set")).to_be_disabled()
    click("Turn right")
    expect(button("Set")).to_be_enabled()
    expect_guide(282,136,18,18,30)
    capture("points-turn")
    drag(270,246,200,276)
    expect_guide(231,248,18,18,30)
    click("Center","Half","Twice","Flip X","Flip Y","Back")
    expect(button("Apply")).to_be_disabled()
    click("Transform","Turn right","Set","Apply","Done")
    turned = export("points-turn")
    check_close(numbers(paths(turned)[0]),[290,90,360,150,360,240,270,290,540,180,540,420,180,420])
    reload()
    assert export()==turned
    click("Undo")
    assert export()==baseline
    click("Redo")
    load(export(title=EDITABLE))
    assert export()==turned
    load(petal)
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points","Align","Transform","Turn right","Set","Align","Move")
    drag(480,420,540,470)
    click("Apply","Done")
    shifted = export("points-handles")
    check_close(numbers(paths(shifted)[0]),[240,230,310,290,330,110,380,200,540,180,540,420,180,420])
    reload()
    assert export()==shifted
    click("Undo")
    assert export()==baseline
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points","Align","Transform","Turn right","Set","Apply","Done")
    only = export()
    check_close(numbers(paths(only)[0]),[180,180,250,240,330,110,380,200,540,180,540,420,180,420])
    reload()
    assert export()==only
    click("Undo")
    assert export()==baseline
    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M200 180H460L380 360H200Z"/></svg>')
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Points")
    drag(150,200,515,450)
    click("Align","Transform","Flip X","Set","Apply","Done")
    hole = export("points-flip")
    check_close(numbers(paths(hole)[0]),[100,100,640,100,640,460,100,460,460,180,200,180,280,360,460,360])
    page.mouse.click(100,156)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","All","Align","Turn")
    slider("Point rotation",.7)
    slider("Point scale",.32)
    for name in ("Turn left","Turn right","Half","Twice","Center","Flip X","Flip Y","Set","Back"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"]>=44
    expect(button("Set")).to_be_enabled()
    capture("points-turn-compact")
    click("Set","Reset")
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export()==hole
    print("Passed pivot transform, handles, mixed move, reflect hole, Back, undo, reload, editable and compact")

    # The speed of this cubic is 60*sqrt(13)*(1+t*t). Half of its
    # length lies at t^3+3t = 2. Check every handle, not just the knot.
    asymmetric = SVG+b'<path fill="#eb7740" d="M160 260C200 200 300 180 420 260V440H160Z"/></svg>'
    load(asymmetric)
    original = export()
    click("Edit")
    page.mouse.click(160,316)
    click("Path","Points","Clear","Align","Insert")
    expect(button("Half length")).to_be_disabled()
    drag(112,269,462,369)
    click("New only","Half length")
    expect(page.get_by_text("Added 1 · 1 of 5 selected",exact=True)).to_be_visible()
    expect(button("Half length")).to_be_disabled()
    t = 2*math.sinh(math.asinh(1)/3)
    start, first, last, end = 160+260j, 200+200j, 300+180j, 420+260j

    def mix(a,b):
        return a+t*(b-a)

    a,b,c = mix(start,first),mix(first,last),mix(last,end)
    d,e = mix(a,b),mix(b,c)
    knot = mix(d,e)
    expect_guide(round(knot.real)-9,round(knot.imag)+47,18,18,40)
    capture("insert-half-length")
    # A resize during a drag rolls back that drag, preserving the split.
    click("Align","Move")
    page.mouse.move(knot.real,knot.imag+56)
    page.mouse.down()
    page.mouse.move(knot.real,knot.imag+116,steps=4)
    expect(button("Apply")).to_be_disabled()
    expect_guide(round(knot.real)-9,round(knot.imag)+107,18,18,40)
    page.set_viewport_size(dict(width=760,height=820))
    page.wait_for_function("document.querySelector('canvas').width === 760")
    expect(button("Apply")).to_be_enabled()
    page.mouse.up()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    expect_guide(round(knot.real)-9,round(knot.imag)+47,18,18,40)
    click("Apply","Done")
    split = export("insert-half-length")
    controls = [start,a,d,knot,e,c,end,420+440j,160+440j]
    check_close(numbers(paths(split)[0]),[v for p in controls for v in (p.real,p.imag)])
    reload()
    assert export()==split
    click("Undo")
    assert export()==original
    click("Redo")
    assert export()==split
    print("Passed half-length curve insertion, exact split handles, undo, redo and reload")

    # The top edge has x = 160 + 300*t^3. Derivatives at the cuts
    # determine the exact incoming and outgoing handles for each part.
    load(SVG+b'<path fill="#14599a" d="M160 260C160 260 160 260 460 260V440H160Z"/></svg>')
    original = export()
    click("Edit")
    page.mouse.click(160,316)
    click("Path","Points","Clear","Align","Insert")
    expect(button("Fewer parts")).to_be_disabled()
    click("More parts","More parts","Fewer parts")
    expect(button("3 parts")).to_be_disabled()
    expect(button("Apply")).to_be_disabled()
    drag(112,269,490,369)
    click("New only","3 parts")
    expect(page.get_by_text("Added 2 · 2 of 6 selected",exact=True)).to_be_visible()
    for x in (260,360):
        expect_guide(x-9,307,18,18,40)
    capture("insert-thirds")
    click("Apply","Done")
    thirds = export("insert-thirds")
    expected = [160,260]
    for j in range(3):
        a,b = (j/3)**(1/3),((j+1)/3)**(1/3)
        expected.extend([160+100*j+300*a*a*(b-a),260,260+100*j-300*b*b*(b-a),260,260+100*j,260])
    check_close(numbers(paths(thirds)[0]),expected+[460,440,160,440])
    reload()
    assert export()==thirds
    click("Undo")
    assert export()==original
    click("Redo")
    assert export()==thirds
    print("Passed equal-length thirds, handles, selection, reload and undo")

    # Add working points on a selected curve without refitting its shape.
    arch = SVG+b'<path fill="#125e98" d="M160 260C160 100 480 100 480 260V440H160Z"/></svg>'
    load(arch)
    baseline = export()
    click("Edit")
    page.mouse.click(160,316)
    click("Path","Points","Clear","Align","Insert")
    expect(button("Midpoint")).to_be_disabled()
    drag(112,269,528,369)
    click("Bottom")
    expect(page.get_by_text("No new extremum on selected edges",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_disabled()
    click("Top")
    expect(page.get_by_text("Added 1 · 3 of 5 selected",exact=True)).to_be_visible()
    expect_guide(311,187,18,18,40)
    capture("insert-top")
    click("Top")
    expect(page.get_by_text("No new extremum on selected edges",exact=True)).to_be_visible()
    click("Apply","Done")
    added = export("insert-top")
    check_close(numbers(paths(added)[0]),[160,260,160,180,240,140,320,140,400,140,480,180,480,260,480,440,160,440])
    reload()
    assert export()==added
    click("Undo")
    assert export()==baseline
    click("Edit")
    page.mouse.click(160,316)
    click("Path","Points")
    drag(112,269,528,369)
    click("Align","Insert","New only","Midpoint")
    expect(page.get_by_text("Added 1 · 1 of 5 selected",exact=True)).to_be_visible()
    click("Align","Sculpt")
    drag(320,196,320,136)
    click("Apply","Done")
    sharp = export("insert-pull")
    check_close(numbers(paths(sharp)[0]),[160,260,160,180,240,80,320,80,400,80,480,180,480,260,480,440,160,440])
    reload()
    assert export()==sharp
    click("Undo")
    assert export()==baseline
    click("Redo")
    load(export(title=EDITABLE))
    assert export()==sharp
    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M100 100H640V460H100Z M200 180H460V360H200Z"/></svg>')
    before = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Points","All","Align","Insert","Midpoint","Midpoint")
    expect(page.get_by_text("Added 16 · 32 of 32 selected",exact=True)).to_be_visible()
    click("Reset")
    expect(button("Apply")).to_be_disabled()
    click("Cancel")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","All","Align","Insert","New","Mid")
    expect(button("Apply")).to_be_enabled()
    click("Reset","All","Align","Insert","New","Half")
    for name in ("Mid","Half","Top","Bottom","Left","Right","New","Insert","Apply","Align"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"]>=44
    capture("insert-compact")
    page.set_viewport_size(dict(width=320,height=568))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    for name in ("Mid","Half","Left","Right","Top","Bottom","New",
                 "− part","+ part","Insert","Align","Reset","Cancel","Apply"):
        expect(button(name)).to_be_in_viewport()
        box = button(name).bounding_box()
        assert box["width"]>=44 and box["height"]>=44
        assert box["x"]>=0 and box["x"]+box["width"]<=320
    capture("insert-narrow")
    click("Apply","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    halves = export("insert-halves")
    assert len(numbers(paths(halves)[0]))==32
    reload()
    assert export()==halves
    click("Undo")
    assert export()==before
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Points","All","Align","Insert","New only")
    page.set_viewport_size(dict(width=320,height=568))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    click("+ part","+ part","+ part")
    expect(button("÷ 5")).to_be_enabled()
    expect(button("Apply")).to_be_disabled()
    click("÷ 5")
    expect(page.get_by_text("Added 32 · 32 of 40 selected",exact=True)).to_be_visible()
    capture("insert-fifths")
    click("Apply","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    rings = export("insert-rings")
    assert len(numbers(paths(rings)[0]))==80
    reload()
    assert export()==rings
    click("Undo")
    assert export()==before
    print("Passed batch insertion, curve extrema, midpoint sculpt, closed seams, reset, undo, replay and phone")

    # Fit automatic tangents to all four corners, including the seam.
    load(SVG+b'<path fill="#a85028" d="M180 180H420V420H180Z"/></svg>')
    box = export()
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points","Clear","Align","Handles")
    expect(button("Auto")).to_be_disabled()
    page.mouse.click(180,236)
    click("Auto")
    expect_guide(213,189,14,14,40)
    click("Auto")
    expect(page.get_by_text("No handle changed",exact=True)).to_be_visible()
    click("Handles")
    expect(button("Transform")).to_be_enabled()
    click("Reset")
    expect(button("Apply")).to_be_disabled()
    click("All","Align","Handles","Auto","Cancel","Done")
    assert export()==box
    page.mouse.click(180,236)
    click("Path","Points","All","Align","Handles","Auto")
    expect_guide(133,429,14,14,40)
    capture("points-auto")
    click("Apply","Done")
    fitted = export("points-auto")
    check_close(numbers(paths(fitted)[0]),[180,180,220,140,380,140,420,180,
                460,220,460,380,420,420,380,460,220,460,180,420,140,380,140,220,180,180])
    reload()
    assert export()==fitted
    click("Undo")
    assert export()==box
    click("Redo")
    load(export(title=EDITABLE))
    assert export()==fitted
    print("Passed automatic handle preview, reset, cancel, apply, undo, replay and editable")

    # Convert selected tangents, including the edge back to the first node.
    frame = SVG+b'<path fill="#125e98" d="M180 180H540V450H180Z"/></svg>'
    load(frame)
    base = export()
    click("Edit")
    page.mouse.click(180,236)
    click("Path","Points","Clear","Align","Handles")
    expect(button("Smooth")).to_be_disabled()
    expect(button("Line")).to_be_disabled()
    page.mouse.click(180,236)
    expect(button("Symmetric")).to_be_enabled()
    expect(button("Curve")).to_be_disabled()
    drag(142,190,580,286)
    click("Curve","Line","Smooth","Symmetric")
    capture("points-symmetric")
    click("Apply","Done")
    rounded = export("points-symmetric")
    check_close(numbers(paths(rounded)[0]),[180,180,264,117,456,117,540,180,624,243,540,450,540,450,180,450,180,450,96,243,180,180])
    reload()
    assert export()==rounded
    click("Undo")
    assert export()==base
    click("Redo","Edit")
    page.mouse.click(180,236)
    click("Path","Points")
    drag(142,190,580,286)
    click("Align","Handles","Line","Apply","Done")
    straight = export("points-straight")
    check_close(numbers(paths(straight)[0]),[180,180,540,180,624,243,540,450,540,450,180,450,180,450,96,243,180,180])
    reload()
    assert export()==straight
    click("Undo")
    assert export()==rounded
    click("Redo")
    load(export(title=EDITABLE))
    assert export()==straight
    click("Edit")
    page.mouse.click(180,236)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","All","Align","Nodes","Corner","Equal")
    for name in ("Corner","Smooth","Equal","Line","Curve","Nodes","Auto","Insert","Align","Apply"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"]>=44
    capture("points-nodes-compact")
    click("Reset")
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export()==straight
    print("Passed batch tangents, edge conversion, closing curve, history, editable, compact and reset")

    # Pull handles in a point selection. The anchors must stay put.
    waves = SVG+b'<path fill="#125e98" d="M180 240C240 240 300 240 360 240C420 240 480 240 540 240V420H180Z"/></svg>'
    load(waves)
    original = export()
    click("Edit")
    page.mouse.click(180,296)
    click("Path","Points","All","Align","Handles")
    expect_guide(233,289,14,14,40)
    drag(243,299,243,239)
    expect_guide(233,229,14,14,40)
    expect_guide(413,289,14,14,40)
    capture("grip-single")
    click("Reset","All","Align","Handles","Single")
    expect(button("Side")).to_be_visible()
    drag(240,296,240,236)
    expect_guide(413,229,14,14,40)
    expect_guide(293,289,14,14,40)
    capture("grip-side")
    click("Reset","All","Align","Handles","Single","Side")
    expect(button("Both")).to_be_visible()
    page.mouse.move(240,296)
    page.mouse.down()
    page.mouse.move(240,236,steps=6)
    expect_guide(233,229,14,14,40)
    expect_guide(293,349,14,14,40)
    expect_guide(413,229,14,14,40)
    expect_guide(473,349,14,14,40)
    capture("grip-live")
    page.mouse.up()
    click("Apply","Done")
    waved = export("grip-both")
    check_close(numbers(paths(waved)[0]),[180,240,240,180,300,300,360,240,420,180,480,300,540,240,540,420,180,420])
    reload()
    assert export()==waved
    click("Undo")
    assert export()==original
    click("Redo")
    load(export(title=EDITABLE))
    assert export()==waved
    click("Edit")
    page.mouse.click(180,296)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Points","All","Align","Nodes","Single")
    expect(button("Side")).to_be_in_viewport()
    assert button("Side").bounding_box()["width"]>=44
    capture("grip-compact")
    click("Side","Both","Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export()==waved
    print("Passed visible handle picking, single, same side, paired, preview, undo, replay, editable and phone")

    # Opposite winding makes a window, with no bridge to a detached island.
    load(SVG + b'<path fill="#3757aa" d="M50 50H800V460H50Z"/>'
         b'<path fill="#1c8875" stroke="#eb7740" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" '
         b'd="M100 100H430V420H100Z m80 80V340H360V180Z M550 100H720V285H550Z"/></svg>')
    ring_pixels = [(120,186,28,28),(240,315,55,55),(180,300,235,235),
                   (488,264,55,55),(620,250,28,28),(700,345,55,55)]
    expect_red(*ring_pixels)
    compound = export("compound")
    assert len(paths(compound)) == 2 and paths(compound)[1].count("M") == 3
    load(export(title=EDITABLE))
    assert export() == compound
    expect_red(*ring_pixels)
    click("Edit")
    drag(550,341,535,381)
    changed = export()
    assert paths(changed)[1].count("M") == 3 and "535.0 325.0" in paths(changed)[1]
    reload()
    assert export() == changed
    click("Undo")
    assert export() == compound
    click("Redo")
    assert export() == changed
    load(compound)
    expect_red(*ring_pixels)
    click("Edit")
    page.mouse.click(100,156)
    click("Duplicate")
    assert paths(export())[-1].count("M") == 3
    print("Passed compound winding, border, detached island, last node, recovery and copy")

    # A star has only one loop. Reversing a contour cannot open its center.
    load(SVG + b'<defs><linearGradient id="cool"><stop offset="0" stop-color="#143388"/>'
         b'<stop offset="1" stop-color="#284499"/></linearGradient></defs>'
         b'<g fill-rule="evenodd"><path fill="url(#cool)" d="M100 80H400V380H100Z M160 140H340V320H160Z"/>'
         b'<path fill="#eb7740" style="fill-rule:nonzero" d="M550 80L640 380L400 185H700L460 380Z"/></g></svg>')
    expect_red((120,270,20,25),(240,280,245,255),(550,285,235,235))
    original = export()
    assert original.count(b'fill-rule="evenodd"') == 1
    click("Edit")
    page.mouse.click(550,136)
    click("Path","Even-odd")
    expect(button("Nonzero")).to_be_enabled()
    expect_red((550,285,245,255),(550,180,235,235))
    click("Done")
    stars = export("parity")
    assert stars.count(b'fill-rule="evenodd"') == 2 and paths(stars) == paths(original)
    reload()
    assert export() == stars
    click("Undo")
    assert export() == original
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == stars
    expect_red((240,280,245,255),(550,285,245,255))
    load(stars)
    click("Edit")
    page.mouse.click(100,136)
    click("Path","Nonzero")
    expect_red((240,280,25,35))
    capture("fill-rule")
    click("Even-odd","Done","Duplicate")
    assert export().count(b'fill-rule="evenodd"') == 3
    print("Passed even-odd star, nested gradient, inheritance, copy, undo and replay")

    # Reversing only one nested boundary changes winding without flattening it.
    load(HOLE)
    original = export()
    click("Edit","Box","Select all","Mix")
    capture("compound-mix")
    click("Compound")
    nested = export()
    assert len(paths(nested)) == 1 and paths(nested)[0].count("M") == 2
    expect_red((260,191,28,28))
    click("Path","Reverse loop","Done")
    ring = export()
    expect_red((260,191,245,255))
    assert ring != nested
    click("Path")
    capture("compound-path")
    click("Break apart")
    released = export()
    assert len(paths(released)) == 2 and all(p.count("M") == 1 for p in paths(released))
    expect_red((260,191,28,28))
    reload()
    assert export() == released
    for expected in (ring,nested,original):
        click("Undo")
        assert export() == expected
    for expected in (nested,ring,released):
        click("Redo")
        assert export() == expected
    load(HOLE)
    click("Edit","Box","Select all","Mix","Flip & combine")
    flipped = export("compound-hole")
    assert len(paths(flipped)) == 1
    expect_red((260,191,245,255))
    reload()
    assert export() == flipped
    print("Passed Compound, Flip & combine, loop direction, Break apart and replay")

    # Reuse a resolved cut as the next input, including through reload.
    load(SVG + b'<path fill="#1c8875" d="M100 100H500V400H100Z"/>'
         b'<path fill="#eb7740" d="M150 160H220V280H150Z"/>'
         b'<path fill="#3757aa" d="M350 160H430V280H350Z"/></svg>')
    click("Edit","Box")
    drag(125,180,235,352)
    expect(button("Apply · 2")).to_be_visible()
    click("Mix","Minus Front")
    once = export()
    assert [d.count("M") for d in paths(once)] == [2,1]
    reload()
    click("Edit","Box","Select all","Mix","Minus Front")
    twice = export("two-windows")
    assert [d.count("M") for d in paths(twice)] == [3]
    expect_red((175,256,245,255),(290,256,28,28),(385,256,245,255))
    capture("two-windows")
    click("Undo")
    assert export() == once
    click("Redo")
    reload()
    assert export() == twice
    load(export(title=EDITABLE))
    assert export() == twice
    panel = (SVG + b'<path fill-rule="evenodd" fill="#1c8875" '
             b'd="M100 100H500V400H100Z M150 160H220V280H150Z M350 160H430V280H350Z"/>')
    load(panel + b'<path fill="#eb7740" d="M310 50H390V450H310Z"/></svg>')
    click("Edit","Box","Select all","Mix","Divide")
    divided = export("divide-windows")
    assert sorted(d.count("M") for d in paths(divided)) == [1,1,1,1,1,2], paths(divided)
    expect_red((175,256,245,255),(340,256,235,235),(415,256,245,255))
    reload()
    assert export() == divided
    load(panel + b'<path fill="#eb7740" d="M165 190H200V220H165Z"/></svg>')
    before = export()
    click("Edit","Box","Select all","Mix","Minus Front")
    expect(page.get_by_text("Empty or ambiguous result",exact=True)).to_be_visible()
    expect(button("Undo")).to_be_disabled()
    click("Cancel")
    assert export() == before
    load(panel + b'<path fill="#eb7740" d="M120 115H480V385H120Z M140 130H450V370H140Z" fill-rule="evenodd"/></svg>')
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Edit","Box","All","Mix","Minus Front")
    assert [d.count("M") for d in paths(export("window-frame"))] == [5]
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    load(panel + b'<path fill="#eb7740" d="M120 115H130V125H120Z M460 115H470V125H460Z"/></svg>')
    click("Edit","Box","Select all","Mix","Flip & combine")
    raw = export()
    assert [d.count("M") for d in paths(raw)] == [5]
    reload()
    assert export() == raw
    print("Passed repeat cuts, compound operands, divided windows and empty subtraction")

    # Keep curved counters editable across subtraction and Divide.
    arches = (SVG + b'<path fill="#1c8875" fill-rule="evenodd" '
              b'd="M100 100H650V430H100Z M150 240C150 160 350 160 350 240V350H150Z '
              b'M400 240C400 160 600 160 600 240V350H400Z"/>'
              b'<path fill="#eb7740" d="M250 50H500V450H250Z"/></svg>')
    load(arches)
    before = export()
    click("Edit","Box","Select all","Mix","Minus Front")
    expect(button("Apply curves")).to_be_enabled()
    click("Original","Preview","Cancel","Cancel")
    assert export() == before
    expect(button("Undo")).to_be_disabled()
    click("Mix","Minus Front","Apply curves")
    cut = export("cut-arches")
    assert [(d.count("M"),d.count("C")) for d in paths(cut)] == [(2,2)], paths(cut)
    expect_red((123,245,28,28),(205,245,245,255),(360,245,245,255),(625,245,28,28))
    capture("cut-arches")
    click("Undo")
    assert export() == before
    click("Redo")
    reload()
    assert export() == cut
    load(export(title=EDITABLE))
    assert export() == cut
    load(arches)
    click("Edit","Box","Select all","Mix","Divide","Apply curves")
    divided = export("divide-arches")
    assert sum(d.count("C") for d in paths(divided)) == 6, paths(divided)
    reload()
    assert export() == divided
    load(arches)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Edit","Box","All","Mix","Minus Front")
    page.get_by_title(re.compile("^Apply( curves)?$")).click()
    assert export() == cut
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    print("Passed compound curves, Divide, exact handles, compact Apply and recovery")

    # Lettering becomes one ordinary compound path, independent of installed fonts.
    load(LEAF)
    click("Brushes, Ink","Shape","Type")
    field = button("Lettering")
    expect(button("Use outlines")).to_be_disabled()
    for invalid in ("   ","A"*65,"X"*300,"正"):
        field.fill(invalid)
        expect(button("Use outlines")).to_be_disabled()
    field.fill("Oxi Café")
    expect(button("Use outlines")).to_be_enabled()
    capture("lettering-preview")
    click("Use outlines")
    drag(240,210,230,330)
    pixels = [(240,300,226,234),(265,300,250,255)]
    expect_red(*pixels)
    capture("lettering")
    title_svg = export("lettering")
    assert len(paths(title_svg)) == 2 and b"<text" not in title_svg
    title = paths(title_svg)[1]
    assert title.count("M") >= 9 and title.count("Z") == title.count("M")
    click("Undo")
    expect(button("Undo")).to_be_disabled()
    expect_red((240,300,250,255))
    click("Redo")
    expect_red(*pixels)
    page.set_viewport_size(dict(width=360,height=700))
    click("Text")
    expect(field).to_have_value("Oxi Café")
    field.fill("Test")
    capture("lettering-compact")
    click("Cancel","Center")
    page.set_viewport_size(dict(width=1024,height=768))
    drag(420,378,450,480)
    center = numbers(paths(export())[2])
    left = numbers(title)
    assert len(center) == len(left)
    check_close(center[1::2],[v+150 for v in left[1::2]])
    assert 35 < center[0]-left[0] < 55
    click("Undo","Right")
    slider("Type size",0.12)
    slider("Letter spacing",0.80)
    drag(420,378,800,520)
    right = numbers(paths(export())[2])
    assert len(right) == len(left) and 770 < max(right[::2]) < 810
    assert min(right[1::2]) > 404
    click("Undo")
    editable_title = export(title=EDITABLE)
    reload()
    assert export() == title_svg
    load(editable_title)
    expect_red(*pixels)
    assert export() == title_svg

    print("Passed point lettering, anchors, text input, cancel, undo, reload and editable SVG")

    # Type on an open guide. Keep the original stroke and exact glyph curves.
    arch = (SVG + b'<path fill="none" stroke="#135684" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" '
            b'd="M170 420C170 50 854 50 854 420"/></svg>')
    load(arch)
    original = export()
    click("Edit")
    page.mouse.click(170,476)
    click("Path","Type")
    field = button("Lettering")
    field.fill("Moxi Studio")
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    click("Type")
    field.fill("Wide"*8)
    click("Use outlines")
    expect(button("Add")).to_be_disabled()
    click("Text")
    field.fill("Moxi Studio")
    click("Use outlines")
    expect(button("Add")).to_be_enabled()
    capture("arch-preview")
    click("Flip","Left")
    slider("Baseline lift",0.75)
    page.set_viewport_size(dict(width=360,height=700))
    expect(button("Add")).to_be_enabled()
    capture("arch-flip")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Done")
    assert export() == original
    click("Path","Type")
    field.fill("Moxi Studio")
    click("Use outlines","Text")
    field.fill("No")
    click("Cancel","Add")
    edited = export("arch")
    assert len(paths(edited)) == 2 and paths(edited)[0] == paths(original)[0]
    assert paths(edited)[1].count("M") >= 13
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == edited
    # A closed, translated guide uses the closing edge for right alignment.
    load(SVG+b'<rect x="180" y="120" width="500" height="360" fill="#aaccee"/></svg>')
    click("Edit","Box")
    drag(130,140,740,575)
    expect(button("Transform")).to_be_enabled()
    drag(300,320,360,340)
    translated = export()
    check_close(numbers(next(g.get("transform") for g in ET.fromstring(translated).iter() if g.get("transform"))),[60,20])
    click("Edit","Edit")
    page.mouse.click(240,196)
    click("Path","Type")
    field.fill("O")
    click("Use outlines","Right","Add")
    vertical = paths(export())
    assert vertical[0] == paths(translated)[0]
    check_close(numbers(vertical[1])[:2],[240-338*.096,140+50*.096])
    print("Passed type on path, overflow, cancel, undo and reload")

    # Slide through a closed seam and return to preset alignment.
    click("Undo")
    page.mouse.click(240,196)
    click("Path","Type")
    field.fill("OO")
    click("Use outlines","Upright")
    nib_value("Type position",0)
    capture("badge-seam")
    click("Add")
    seam = export()
    check_close(numbers(paths(seam)[1])[:2],[240+319*.096,140+31*.096])
    click("Undo")
    page.mouse.click(240,196)
    click("Path","Type")
    field.fill("OO")
    click("Use outlines","Upright")
    nib_value("Type position",1)
    click("Add")
    assert paths(export()) == paths(seam)

    trail = (SVG + b'<path fill="none" stroke="#135684" stroke-width="3" stroke-linecap="round" '
             b'stroke-linejoin="round" d="M400 120V520"/></svg>')
    load(trail)
    click("Edit")
    page.mouse.click(400,200)
    click("Path","Type")
    field.fill("Moxi Studio")
    click("Use outlines")
    expect(button("Add")).to_be_disabled()
    click("Fit")
    expect(button("Add")).to_be_enabled()
    expect(button("Fit")).to_be_disabled()
    click("Cancel","Type")
    field.fill("O")
    click("Use outlines")
    position = button("Type position")
    drag(400,376,400,560)
    expect(position).to_have_value("1")
    click("Flip")
    drag(400,210,400,564)
    expect(position).to_have_value("0")
    click("Flip","Center")
    expect(position).to_have_value("0.5")
    def slide_pen(kind,who,y):
        page.evaluate("""([kind,who,y]) => document.querySelector("canvas").dispatchEvent(
            new PointerEvent(kind,{pointerType:"pen",pointerId:who,clientX:400,clientY:y,
                button:0,buttons:kind==="pointerup"?0:1,pressure:.5}))""",[kind,who,y])
    slide_pen("pointerdown",81,376)
    slide_pen("pointermove",81,180)
    expect(button("Add")).to_be_disabled()
    expect(position).to_have_value("0")
    slide_pen("pointerdown",82,470)
    slide_pen("pointerup",82,480)
    expect(button("Add")).to_be_disabled()
    slide_pen("pointercancel",81,200)
    expect(position).to_have_value("0.5")
    expect(button("Add")).to_be_enabled()
    nib_value("Type position",0.25)
    click("Upright")
    page.set_viewport_size(dict(width=320,height=568))
    expect(position).to_be_in_viewport(ratio=1)
    assert position.bounding_box()["width"] >= 44
    slider("Type position",0.8)
    expect(position).not_to_have_value("0.25")
    click("Right")
    expect(position).to_have_value("1")
    nib_value("Type position",0.25)
    capture("slide-narrow")
    page.set_viewport_size(dict(width=1024,height=768))
    capture("slide")
    click("Add")
    slid = export("slide")
    check_close(numbers(paths(slid)[1])[:2],[400+319*.096,220+(738/4-338)*.096])
    reload()
    assert export() == slid
    print("Passed lettering fit, seam, upright, slide, pen cancel and recovery")

    # Optional Latin kerning changes advances, never the outline shapes.
    load(LEAF)
    click("Brushes, Ink","Shape","Type")
    field.fill("AVTo")
    expect(button("Kerning")).to_have_attribute("aria-pressed","false")
    click("Use outlines")
    drag(240,210,230,330)
    plain = paths(export())[1].split("M")[1:]
    click("Undo","Text","Kerning")
    expect(button("Kerning")).to_have_attribute("aria-pressed","true")
    click("Use outlines")
    drag(240,210,230,330)
    kerned = export("kerning")
    contours = paths(kerned)[1].split("M")[1:]
    assert len(plain) == len(contours) == 6
    # A has two contours, V and T one each, o two. AV removes 100
    # units before V and To removes another 70 before the final o.
    for before,after,shift in zip(plain,contours,[0,0,100,100,170,170]):
        a,b = numbers(before),numbers(after)
        check_close(b[::2],[x-shift*.096 for x in a[::2]])
        check_close(b[1::2],a[1::2])
    click("Undo","Text")
    page.set_viewport_size(dict(width=320,height=568))
    expect(button("Kerning")).to_have_attribute("aria-pressed","true")
    for name in ("Cancel","Kerning","Use outlines"):
        expect(button(name)).to_be_in_viewport(ratio=1)
        assert button(name).bounding_box()["width"] >= 44
    capture("kerning-compact")
    click("Kerning")
    field.fill("Test")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    drag(240,210,230,330)
    assert paths(export())[1] == paths(kerned)[1]
    reload()
    assert paths(export())[1] == paths(kerned)[1]

    # A 235-unit guide fits the kerned line only. Fit then scales
    # it from 96 to 100, preserving every original contour.
    load(SVG+b'<path fill="none" stroke="#135684" stroke-width="3" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M170 420H405"/></svg>')
    short_guide = export()
    click("Edit")
    page.mouse.click(170,476)
    click("Path","Type")
    field.fill("AVTo")
    click("Use outlines")
    expect(button("Add")).to_be_disabled()
    click("Text","Kerning","Use outlines")
    expect(button("Add")).to_be_enabled()
    click("Fit","Left","Add")
    fitted_svg = export()
    fitted = numbers(paths(fitted_svg)[1])
    base = numbers(paths(kerned)[1])
    check_close(fitted[::2],[170+(x-230)*100/96 for x in base[::2]])
    check_close(fitted[1::2],[420+(y-274)*100/96 for y in base[1::2]])
    reload()
    assert export() == fitted_svg
    click("Undo")
    assert export() == short_guide
    expect(button("Undo")).to_be_disabled()
    print("Passed kerning, compact cancel, path fit and recovery")

    # Carry editable geometry between independent drawings through a local stamp.
    tile = (SVG + b'<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
            b'<rect fill="#eb7740" x="200" y="100" width="50" height="50"/></svg>')
    load(tile)
    saved_tile = export()
    click("Edit","Box","Select all","Stamps","Save selection")
    expect(button("Place")).to_be_enabled()
    click("Stamp 2")
    expect(button("Place")).to_be_disabled()
    click("Stamp 1","Clear slot","Keep stamp","Done")
    expect(button("Undo")).to_be_disabled()
    assert export() == saved_tile
    click(FILES,"Drawings")
    with page.expect_navigation():
        page.get_by_role("button",name="New drawing").click()
    expect(button("Undo")).to_be_disabled()
    click("Edit","Box","Stamps","Place")
    first_stamp = export()
    assert len(paths(first_stamp)) == 2
    reload()
    assert export() == first_stamp
    click("Undo")
    expect(button("Undo")).to_be_disabled()
    load(LEAF)
    saved_leaf = export()
    click("Edit","Box","Stamps")
    expect(button("Replace with selection")).to_be_disabled()
    page.mouse.click(550,306)
    expect_red((490,306,0,64),(604,306,210,245))
    slider("Stamp angle",0.6)
    click("In place","Rotate stamp 90°")
    page.mouse.click(550,306)
    expect_red((550,246,0,64),(550,366,210,245))
    capture("stamp-place")
    click("Place")
    expect(button("Apply · 2")).to_be_visible()
    placed = export("stamp")
    assert len(paths(placed)) == 3
    check_close(numbers(paths(placed)[1])[:2],[575,175])
    click("Undo")
    assert export() == saved_leaf
    click("Redo")
    reload()
    assert export() == placed
    load(export(title=EDITABLE))
    assert export() == placed
    click("Edit","Box","Stamps","In place")
    expect_red((110,168,0,64),(225,168,210,245))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    slider("Stamp size",0.15)
    click("Center")
    capture("stamp-compact")
    click("Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export() == placed
    click("Select all","Stamps","Replace with selection","Replace stamp")
    expect(page.get_by_text("Saved stamp 1",exact=True)).to_be_visible()
    click("Place")
    assert len(paths(export())) == 6
    click("Stamps","Clear slot")
    key = "moxi.preference.vector-editor.64"
    page.evaluate("k=>localStorage.setItem(k,'AAAA')",key)
    click("Clear stamp")
    expect(page.get_by_text("Stamp changed · Check again",exact=True)).to_be_visible()
    expect(button("Place")).to_be_disabled()
    assert page.evaluate("k=>localStorage.getItem(k)",key) == "AAAA"
    click("Clear slot","Clear stamp")
    assert page.evaluate("k=>localStorage.getItem(k)",key) is None
    page.evaluate("""() => {
        const write = Storage.prototype.setItem;
        Storage.prototype.setItem = function(k,v) {
            if (k.startsWith("moxi.preference.")) throw new Error("quota");
            return write.call(this,k,v);
        };
    }""")
    click("Save selection")
    expect(page.get_by_text("Cannot save stamps",exact=True)).to_be_visible()
    expect(button("Place")).to_be_disabled()
    click("Done","Undo")
    assert export() == placed
    print("Passed stamps across drawings, rotate, compact, recovery, replace, stale slot, clear and denial")

    # Lay two-color stamps by arc length and cancel a replacement pen trail.
    tile = (SVG + b'<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
            b'<rect fill="#eb7740" x="200" y="100" width="50" height="50"/></svg>')
    load(tile)
    original = export()
    click("Edit","Box","Select all","Stamps","Stamp 2","Save selection","Spray")
    expect(button("Place")).to_be_disabled()
    page.mouse.click(560,180)
    expect(page.get_by_text("Spray · 1 stamp",exact=True)).to_be_visible()
    click("Clear")
    expect(button("Place")).to_be_disabled()
    page.mouse.move(135,310)
    page.mouse.down()
    page.mouse.move(890,310)
    expect(button("Place")).to_be_disabled()
    expect_red((65,310,0,64),(935,310,210,245))
    page.mouse.up()
    expect(button("Place")).to_be_enabled()
    expect(page.get_by_text("Spray · 6 stamps",exact=True)).to_be_visible()
    slider("Stamp scatter",.25)
    click("Shuffle")
    slider("Stamp scatter",0)
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,x] of [["pointerdown",540],["pointermove",340],["pointercancel",300]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:42,
                clientX:x,clientY:150,button:0,buttons:1,pressure:.5}));
        }
    }""")
    expect_red((65,310,0,64),(935,310,210,245),(540,150,245,255))
    capture("spray")
    click("Place")
    expect(button("Apply · 12")).to_be_visible()
    sprayed = export("spray")
    assert paths(sprayed)[:2] == paths(original) and len(paths(sprayed)) == 14
    for i in range(6):
        check_close(numbers(paths(sprayed)[2+2*i])[:2],[60+150*i,229])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == sprayed
    click("Edit","Box","Stamps","Stamp 2","Spray")
    click("Single","Spray","Follow trail")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    drag(60,355,310,398)
    expect(button("Place")).to_be_enabled()
    slider("Stamp spacing",.5)
    capture("spray-compact")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export() == sprayed
    print("Passed spray spacing, pen cancel, shuffle, compact follow, undo and reload")

    # Pressure, including lift with zero, changes size without moving centers.
    load(tile)
    click("Edit","Box","Stamps","Stamp 2","Spray","Vary","Pen pressure sizes stamps")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,x,p] of [["pointerdown",180,.25],["pointermove",780,.75],["pointerup",780,0]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:47,
                clientX:x,clientY:310,button:0,buttons:p?1:0,pressure:p}));
        }
    }""")
    expect(page.get_by_text("Spray · 5 stamps",exact=True)).to_be_visible()
    expect_red((140,310,245,255),(155,310,0,64),(825,310,210,245))
    slider("Random rotation",.5)
    slider("Random shrink",.5)
    click("Shuffle")
    capture("spray-vary")
    slider("Random rotation",0)
    slider("Random shrink",0)
    click("Spacing","Place")
    sized = export("spray-pressure")
    assert len(paths(sized)) == 12
    for i in range(5):
        factor = .25+.75*(.25+.125*i)
        check_close(numbers(paths(sized)[2+2*i])[:2],[180+150*i-75*factor,254-25*factor])
    click("Stamps","Clear slot","Clear stamp","Done")
    reload()
    assert export() == sized
    click("Undo")
    assert export() == original
    print("Passed sprayed pressure sizes, lift, independent replay and undo after clearing stamp")

    # Stretch a two-color stamp into a single band and vary its transverse width.
    tile = (SVG + b'<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
            b'<rect fill="#eb7740" x="200" y="100" width="50" height="50"/></svg>')
    load(tile)
    original = export()
    click("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Art brush")
    expect(button("Place")).to_be_disabled()
    page.mouse.move(180,310)
    page.mouse.down()
    for x,y in [(330,410),(480,310),(630,210),(780,310)]:
        page.mouse.move(x,y)
    expect_guide(310,390,40,40,10)
    expect(button("Place")).to_be_disabled()
    page.mouse.up()
    expect(button("Place")).to_be_enabled()
    expect_red((330,410,0,64),(630,210,210,245))
    capture("art-bend")
    slider("Art brush width",.85)
    click("Reverse","Flip")
    expect_red((330,410,210,245),(630,210,0,64))
    click("Flip","Reverse","Clear")
    expect(button("Place")).to_be_disabled()
    slider("Art brush width",75/175)
    click("Pen pressure varies width")
    def art_swipe(finish, height):
        page.evaluate("""([finish,y]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,p] of [["pointerdown",180,.25],["pointermove",780,.75],[finish,780,0]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:48,
                    clientX:x,clientY:y,button:0,buttons:p?1:0,pressure:p}));
            }
        }""",[finish,height])
    art_swipe("pointerup",310)
    expect(button("Place")).to_be_enabled()
    art_swipe("pointercancel",370)
    expect_red((185,295,245,255),(185,310,0,64),(775,295,210,245),(775,370,245,255))
    capture("art-pressure")
    click("Place")
    expect(button("Apply · 2")).to_be_visible()
    painted = export("art-pressure")
    assert paths(painted)[:2] == paths(original) and len(paths(painted)) == 4
    check_close(numbers(paths(painted)[2])[:2],[180,254-25*.4375])
    check_close(numbers(paths(painted)[3])[:2],[580,254-25*.6875])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == painted
    click("Edit","Box","Stamps","Stamp 3","Art brush")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    drag(60,355,310,398)
    expect(button("Place")).to_be_enabled()
    capture("art-compact")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Stamps","Clear slot","Clear stamp","Done")
    # Only preferences changed since recovery. No drawing write is pending.
    page.reload()
    expect(button("Undo")).to_be_enabled()
    assert export() == painted
    print("Passed Art brush, flip, reverse, pressure, cancellation, compact, reload and undo")

    # Preserve the tip and butt of an arrow while pulling the shaft longer.
    arrow = SVG+b'<path fill="#125e98" d="M100 110H110V118H170V100L200 125L170 150V132H110V140H100Z"/></svg>'
    load(arrow)
    original = export()
    click("Edit","Box","Select all","Stamps","Stamp 4","Save selection","Art brush","Protect ends")
    slider("Protect left end",.23)
    slider("Protect right end",30/45)
    drag(180,310,210,310)
    expect(page.get_by_text("Draw longer or shorten ends",exact=True)).to_be_visible()
    expect(button("Place")).to_be_disabled()
    click("Stretch entire stamp")
    expect(button("Place")).to_be_enabled()
    drag(180,310,780,310)
    slider("Protect left end",.23)
    slider("Protect right end",30/45)
    expect_red((185,300,0,64),(198,300,240,255),(730,295,240,255),(755,295,0,64))
    capture("art-ends")
    click("Width and direction","Reverse")
    expect_red((205,295,0,64),(755,295,240,255))
    click("Reverse","Place")
    protected = export("art-ends")
    assert len(paths(protected)) == 2
    check_close(numbers(paths(protected)[1])[:6],[180,239,190,239,190,247])
    click("Stamps","Clear slot","Clear stamp","Done")
    reload()
    assert export() == protected
    click("Undo")
    assert export() == original
    print("Passed protected ends, short stroke, reversal, replay and undo")

    # Apply an existing brush without tracing over the selected curve.
    tile = (SVG + b'<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
            b'<rect fill="#eb7740" x="200" y="100" width="50" height="50"/></svg>')
    load(tile)
    click("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Done")
    guide = (SVG + b'<path fill="none" stroke="#223344" stroke-width="4" stroke-linecap="round" '
             b'stroke-linejoin="round" d="M180 254H780"/></svg>')
    load(guide)
    original = export()
    click("Edit","Box","Select all","Stamps","Stamp 3","Spray","Use path")
    expect(page.get_by_text("Spray · 5 stamps",exact=True)).to_be_visible()
    expect_red((140,310,0,64),(830,310,210,245))
    click("Clear","Use path","Place")
    assert len(paths(export())) == 11
    click("Undo")
    assert export() == original
    load(guide.replace(b"H780",b"C380 54 580 54 780 254"))
    click("Edit","Box","Select all","Stamps","Stamp 3","Art brush","Use path")
    expect_red((480,160,0,64),(480,310,245,255))
    capture("art-curve")
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    load(guide)
    click("Edit","Box","Select all","Stamps","Stamp 3","Art brush","Use path")
    expect_red((300,310,0,64),(720,310,210,245))
    click("Reverse")
    expect_red((300,310,210,245),(720,310,0,64))
    click("Reverse","Place")
    result = export("art-path")
    assert paths(result)[:1] == paths(original) and len(paths(result)) == 3
    check_close(numbers(paths(result)[1])[:2],[180,229])
    check_close(numbers(paths(result)[2])[:2],[580,229])
    click("Stamps","Clear slot","Clear stamp","Done")
    reload()
    assert export() == result
    click("Undo")
    assert export() == original
    print("Passed brush and spray on selected curves, preservation, reversal and independent replay")

    # Replace the source below a cover, within a translucent clipped layer.
    load(tile)
    click("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Done")
    mask = (b'<defs><clipPath id="area"><rect x="250" y="100" width="600" height="380"/></clipPath></defs>'
            b'<g clip-path="url(#area)" opacity="0.5">')
    cover = b'<rect fill="#fcaa11" x="390" y="200" width="120" height="100"/>'
    load(SVG+mask+guide[len(SVG):-6]+cover+b'</g></svg>')
    original = export()
    click("Edit","Box")
    drag(285,275,355,345)
    expect(button("Apply · 1")).to_be_visible()
    click("Stamps","Stamp 3","Art brush","Use path")
    expect_red((450,310,133,140))
    click("Replace")
    expect_red((200,310,245,255),(300,310,133,140),(450,310,250,255),(725,310,240,248))
    capture("art-replace")
    click("Replace")
    expect_red((450,310,133,140))
    click("Replace","Cancel")
    assert export() == original
    click("Stamps","Art brush","Use path","Replace","Place")
    expect(button("Apply · 2")).to_be_visible()
    replaced = export("art-replace")
    assert len(paths(replaced)) == len(paths(original))+1 and paths(replaced)[-1] == paths(original)[-1]
    click("Stamps","Clear slot","Clear stamp","Done")
    reload()
    assert export() == replaced
    click("Undo")
    assert export() == original
    click("Redo")
    assert export() == replaced
    print("Passed brush replacement under a cover, clipped group opacity, cancel, replay and redo")

    # Pattern motifs share the same tangent and pressure across each join.
    tile = (SVG+b'<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
            b'<rect fill="#eb7740" x="200" y="100" width="50" height="50"/></svg>')
    load(tile)
    click("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Art brush","Pattern")
    drag(180,310,780,310)
    expect(page.get_by_text("Pattern · 4 tiles",exact=True)).to_be_visible()
    expect_red((300,310,220,245),(400,310,0,64),(600,310,220,245),(700,310,0,64))
    click("More tiles","Space")
    expect(button("Place")).to_be_disabled()
    click("Fewer tiles","Fewer tiles")
    expect_red((350,310,250,255),(410,310,0,64),(580,310,250,255),(700,310,0,64))
    click("Automatic count")
    expect(page.get_by_text("Pattern · 4 tiles",exact=True)).to_be_visible()
    click("Once")
    expect_red((300,310,0,64),(600,310,220,245))
    click("Stretch","Width and direction","Reverse")
    expect_red((200,310,220,245),(300,310,0,64))
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    guide = (SVG+b'<path fill="none" stroke="#223344" stroke-width="4" stroke-linecap="round" '
             b'stroke-linejoin="round" d="M180 254H780"/></svg>')
    load(guide)
    original = export()
    click("Edit","Box","Select all","Stamps","Stamp 3","Art brush","Use path","Replace","Pattern","Space","Fewer tiles")
    expect_red((350,310,250,255),(410,310,0,64),(580,310,250,255),(700,310,0,64))
    capture("pattern")
    click("Place")
    result = export("pattern")
    assert len(paths(result)) == 6
    for i,x in enumerate((180,280,405,505,630,730)):
        check_close(numbers(paths(result)[i])[:2],[x,229])
    click("Stamps","Clear slot","Clear stamp","Done")
    reload()
    assert export() == result
    click("Undo")
    assert export() == original
    print("Passed Pattern brush, stretch, space, rejected overlaps, counts, replacement and replay")

    # A closed guide shares its tangent at the last and first tile.
    tile = (SVG+b'<rect fill="#125e98" x="100" y="100" width="100" height="30"/>'
            b'<rect fill="#eb7740" x="200" y="100" width="50" height="30"/></svg>')
    load(tile)
    click("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Done")
    load(SVG+b'<circle fill="#703288" cx="475" cy="234" r="120"/></svg>')
    original = export()
    click("Edit","Box","Select all","Stamps","Stamp 3","Spray","Use path")
    expect(page.get_by_text("Spray · 5 stamps",exact=True)).to_be_visible()
    click("Cancel","Stamps","Art brush","Use path","Pattern")
    expect(page.get_by_text("Pattern · 5 tiles",exact=True)).to_be_visible()
    expect_red((475,290,105,115),(595,284,220,245),(595,296,0,64))
    click("Replace","Space","Fewer tiles")
    expect_red((475,290,250,255),(595,284,250,255),(595,296,250,255))
    click("Automatic count","Stretch")
    expect_red((475,290,250,255),(595,284,220,245),(595,296,0,64))
    capture("pattern-ring")
    click("Place")
    result = export("pattern-ring")
    assert len(paths(result)) == 10
    click("Stamps","Clear slot","Clear stamp","Done")
    reload()
    assert export() == result
    click("Undo")
    assert export() == original
    print("Passed closed brush seam, spaced gap, live guide preservation and replacement")

    # Automatic count can exceed the cap. Fewer must offer a way back.
    load(SVG+b'<rect fill="#125e98" x="100" y="100" width="5" height="10"/></svg>')
    click("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Art brush","Pattern")
    drag(180,310,780,310)
    expect(page.get_by_text("Reduce count or increase width",exact=True)).to_be_visible()
    expect(button("Place")).to_be_disabled()
    expect(button("More tiles")).to_be_disabled()
    click("Fewer tiles")
    expect(page.get_by_text("Pattern · 64 tiles",exact=True)).to_be_visible()
    expect(button("Place")).to_be_enabled()
    click("Cancel","Stamps","Clear slot","Clear stamp","Done")

    # Tile a saved design across a closed guide with an even-odd hole.
    motif = (SVG+b'<rect fill="#eb7740" x="100" y="100" width="40" height="100"/>'
             b'<rect fill="#125e98" x="140" y="100" width="80" height="100"/></svg>')
    load(motif)
    click("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Done")
    shape = (SVG+b'<g opacity="0.5"><path fill="#344455" fill-rule="evenodd" '
             b'd="M200 100H680V400H200Z M400 210H480V290H400Z"/></g></svg>')
    load(shape)
    original = export()
    click("Edit","Box","Select all","Stamps","Stamp 3","Pattern fill")
    expect(page.get_by_text("Pattern fill · 15 tiles",exact=True)).to_be_visible()
    expect_red((450,206,17,19),(395,306,234,236),(450,306,250,255))
    click("Brick rows")
    brick = [(450,206,234,236),(395,306,234,236),(450,306,250,255),(180,306,250,255),(495,306,17,19)]
    expect_red(*brick)
    click("Rotate pattern 90°")
    expect_red((450,206,17,19))
    slider("Tile gap",0.5)
    page.mouse.click(300,225)
    expect_red((300,225,17,19),(370,225,150,158))
    click("Cancel")
    assert export() == original
    click("Stamps","Pattern fill","Brick rows")
    expect_red(*brick)
    capture("pattern-fill")
    click("Place")
    expect(button("Layers, layer 2")).to_be_enabled()
    result = export("pattern-fill")
    root = ET.fromstring(result)
    assert root.find(".//{*}clipPath/{*}path").get("clip-rule") == "evenodd"
    assert len(root.findall("{*}g")[-1].findall(".//{*}path")) == 26
    click("Stamps","Clear slot","Clear stamp","Done")
    reload()
    assert export() == result
    expect_red(*brick)
    click("Layers, layer 2","Release","Layers, layer 2")
    expect_red((450,306,17,19),(160,306,234,236))
    click("Undo")
    assert export() == result
    click("Undo")
    assert export() == original
    click("Redo")
    assert export() == result
    print("Passed brick, grid, angle, placement, clipped fill, release, recovery and single undo")

    # A bucket fills cells below open lines. The small frame cuts a hole.
    lines = ["M150 120H870","M150 490H870","M200 80V540","M820 80V540","M510 120V490","M285 220H425V360H285Z"]
    def line_art(strokes):
        return SVG+b"".join((f'<path fill="none" stroke="#202332" stroke-width="8" stroke-linecap="round" '
                             f'stroke-linejoin="round" d="{d}"/>').encode() for d in strokes)+b"</svg>"
    load(line_art(lines))
    original = export()
    click("Edit","Box","Select all","Bucket","Red")
    page.mouse.click(150,260)
    expect(button("Apply")).to_be_disabled()
    page.mouse.click(245,320)
    expect_red((245,320,209,211),(350,320,245,255),(510,320,31,33))
    click("Remove")
    page.mouse.click(245,320)
    expect(button("Apply")).to_be_disabled()
    click("Red")
    page.mouse.click(245,320)
    click("Reset")
    expect(button("Apply")).to_be_disabled()
    click("Cancel")
    assert export() == original
    click("Bucket","Red")
    page.mouse.click(245,320)
    click("Blue")
    for stop in ("pointercancel","pointerup"):
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            for (const type of ["pointerdown",stop]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:47,
                    clientX:620,clientY:330,button:0,buttons:type==="pointerdown"?1:0,pressure:.5}));
            }
        }""",stop)
        if stop == "pointercancel":
            expect(page.get_by_text("Bucket · 1 / 3",exact=True)).to_be_visible()
            expect_red((620,330,245,255))
    expect_red((620,330,51,53),(245,320,209,211),(350,320,245,255))
    capture("bucket-preview")
    click("Apply")
    painted = export("bucket")
    assert len(paths(painted)) == 8 and paths(painted)[2:] == paths(original)
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == painted
    click("Undo")
    assert export() == original
    print("Passed bucket holes, pen cancellation, different paints, stacking, undo and reload")

    # Only the ends of a sweep need pointer samples. See the intermediate
    # cells change before lifting, even with both samples outside the frame.
    load(line_art(lines))
    original = export()
    click("Edit","Box","Select all","Bucket","Red")
    page.mouse.move(190,320)
    page.mouse.down()
    page.mouse.move(840,320)
    expect_red((245,320,209,211),(350,320,209,211),(620,320,209,211),(510,320,31,33))
    expect(page.get_by_text("Bucket · 3 / 3",exact=True)).to_be_visible()
    for label in ("Apply","Remove","Reset","Blue"):
        expect(button(label)).to_be_disabled()
    capture("bucket-sweep-preview")
    page.mouse.up()
    click("Blue")
    # Pen cancellation and leaving the page both restore the red preview.
    for stop in ("pointercancel","outside","pointerup"):
        page.evaluate("""() => {
            const canvas = document.querySelector("canvas");
            for (const [type,x] of [["pointerdown",840],["pointermove",320]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:51,
                    clientX:x,clientY:320,button:0,buttons:1,pressure:.5}));
            }
        }""")
        expect_red((245,320,51,53),(350,320,51,53),(620,320,51,53))
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            const end = stop==="outside" ? [["pointermove",-4],["pointerup",320]] : [[stop,320]];
            for (const [type,x] of end)
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:51,
                    clientX:x,clientY:320,button:0,buttons:type==="pointermove"?1:0}));
        }""",stop)
        expect(button("Apply")).to_be_enabled()
        if stop != "pointerup":
            expect_red((245,320,209,211),(350,320,209,211),(620,320,209,211))
    click("Remove")
    drag(840,320,190,320)
    expect(button("Apply")).to_be_disabled()
    expect_red((245,320,245,255),(350,320,245,255),(620,320,245,255))
    click("Red")
    drag(190,320,840,320)
    click("Blue")
    page.mouse.click(350,320)
    click("Apply")
    swept = export("bucket-sweep")
    assert len(paths(swept)) == 9 and paths(swept)[3:] == paths(original)
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == swept
    load(export(title=EDITABLE))
    assert export() == swept
    print("Passed sparse multi-cell sweeps, cancellation, recoloring, removal and editable recovery")

    # Store custom paint through Bucket while Remove is selected. Use it
    # on another drawing, without changing its separate custom well.
    load(line_art(lines[:4]))
    click("Edit","Box","Select all","Bucket")
    button("Bucket color").fill("#8649a2")
    click("Remove","Swatches","Store","10")
    violet = "Swatch 10 · RGB 134, 73, 162"
    expect(button(violet)).to_be_enabled()
    click("Back")
    expect(button("Remove")).to_have_attribute("aria-pressed","false")
    click("Blue","Swatches","Store","11","Back","Cancel")
    load(line_art(lines))
    original = export()
    click("Edit","Box","Select all","Bucket","Red")
    drag(190,320,840,320)
    button("Bucket color").fill("#0a8a37")
    page.mouse.click(350,320)
    click("Swatches")
    expect(button("Apply")).to_be_hidden()
    drag(190,320,840,320)
    expect_red((245,320,209,211),(350,320,9,11),(620,320,209,211))
    page.keyboard.press("Escape")
    expect(button("Same")).to_be_enabled()
    click("Swatches")
    page.evaluate("""() => {
        const key="moxi.preference.vector-editor.";
        localStorage.setItem(key+"14",localStorage.getItem(key+"13"));
    }""")
    click("Swatch 11 · RGB 52, 99, 216")
    expect(page.get_by_text("Swatch changed · Choose again",exact=True)).to_be_visible()
    click("Clear","Swatch 11 · RGB 134, 73, 162",violet)
    expect(button("Bucket color")).to_have_value("#0a8a37")
    click("Same")
    page.mouse.click(245,320)
    expect_red((245,320,133,135),(350,320,9,11),(620,320,133,135))
    capture("bucket-same")
    click("Remove")
    page.mouse.click(620,320)
    expect_red((245,320,245,255),(350,320,9,11),(620,320,245,255))
    click("Red")
    page.mouse.click(245,320)
    expect(page.get_by_text("Tap a painted area",exact=True)).to_be_visible()
    click("Same")
    for x in (245,620):
        page.mouse.click(x,320)
    click("Same","Swatches",violet)
    drag(245,320,405,320)
    expect_red((245,320,133,135),(350,320,133,135),(620,320,133,135))
    click("Swatches","Clear",violet,"Back","Apply")
    matched = export("bucket-same")
    assert len(paths(matched)) == 9 and paths(matched)[3:] == paths(original)
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == matched
    load(export(title=EDITABLE))
    assert export() == matched
    print("Passed saved Bucket paints, stale slot, Same, removal, multiple colors and recovery")

    # Two samples can cross nine panes, including a previously blue one.
    load(line_art(["M150 120H870","M150 490H870"]+[f"M{200+i*65} 80V540" for i in range(10)]))
    original = export()
    click("Edit","Box","Select all","Bucket","Blue")
    page.mouse.click(240,310)
    click("Red")
    page.mouse.move(180,310)
    page.mouse.down()
    page.mouse.move(815,310)
    page.mouse.up()
    expect(page.get_by_text("Bucket · 9 / 9",exact=True)).to_be_visible()
    expect_red(*[(230+65*i,310,209,211) for i in range(9)])
    click("Cancel")
    assert export() == original

    # Sweep every row of the largest supported grid. The last pane must
    # participate in Same, clearing, refilling and both forms of recovery.
    load(line_art([f"M200 {100+i*48}H808" for i in range(9)] +
                  [f"M{200+i*76} 100V484" for i in range(9)]))
    original = export()
    click("Edit","Box","Select all","Bucket","Red")
    centers = [(238+76*x,180+48*y) for y in range(8) for x in range(8)]
    for row in range(8):
        y = centers[row*8][1]
        page.mouse.move(170,y)
        page.mouse.down()
        page.mouse.move(840,y)
        page.mouse.up()
        expect(page.get_by_text(f"Bucket · {(row+1)*8} / 64",exact=True)).to_be_visible()
    expect_red(*[(x,y,209,211) for x,y in centers])
    click("Blue","Same")
    page.mouse.click(*centers[0])
    expect_red(*[(x,y,51,53) for x,y in centers])
    click("Same","Remove")
    page.mouse.click(*centers[-1])
    expect_red((*centers[-1],245,255),(*centers[-2],51,53))
    click("Gold")
    page.mouse.click(*centers[-1])
    expect(page.get_by_text("Bucket · 64 / 64",exact=True)).to_be_visible()
    expect_red((*centers[-1],229,231))
    capture("bucket-full-preview")
    click("Apply")
    filled = export("bucket-full")
    assert len(paths(filled)) == 82 and paths(filled)[64:] == paths(original)
    assert len(set(paths(filled)[:64])) == 64
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == filled
    click("Undo")
    assert export() == original
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == filled
    print("Passed nine-pane sweep, 64 fills, Same, removal, stacking, single undo and both reopen paths")

    load(line_art(lines))
    page.set_viewport_size(dict(width=320,height=680))
    expect(page.locator("canvas")).to_have_attribute("width","320")
    click("Edit","Box","All","Bucket","Red")
    drag(50,340,270,340)
    expect(page.get_by_text("Bucket · 3 / 3",exact=True)).to_be_visible()
    for name in ("Colors","Same","Gaps off","Remove","Bucket color","Apply"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    click("Same","Colors")
    capture("bucket-library-compact")
    click("Back")
    expect(button("Same")).to_have_attribute("aria-pressed","true")
    click("Same")
    capture("bucket-sweep-compact")
    click("Apply")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    assert len(paths(export())) == 9
    print("Passed compact Bucket sweep and color library")

    # Bridge a five-unit gap in screen space. Lock the threshold until Reset.
    for zoom in (1,2):
        load(line_art(["M400 240H650V415H400V245"]))
        before = export()
        if zoom == 2:
            click("2×")
        click("Edit","Box","Select all","Bucket","Gold","Gap 2")
        page.mouse.click(512,382)
        expect(button("Apply")).to_be_disabled()
        click("Gap 6")
        if zoom == 2:
            page.mouse.click(512,382)
            expect(button("Apply")).to_be_disabled()
            click("Gap 12")
        expect(page.get_by_text("Links · 1   Areas · 1",exact=True)).to_be_visible()
        page.evaluate("""() => {
            const canvas = document.querySelector("canvas");
            for (const type of ["pointerdown","pointerup"])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"touch",pointerId:29,
                    clientX:512,clientY:382,button:0,buttons:type==="pointerdown"?1:0}));
        }""")
        expect_red((512,382,229,231))
        expect(button("Gaps off")).to_be_disabled()
        capture(f"bucket-gap-{zoom}")
        click("Reset","Gaps off")
        page.mouse.click(512,382)
        expect(button("Apply")).to_be_disabled()
        click("Gap 12")
        page.mouse.click(512,382)
        click("Apply")
        patch = export("bucket-gap")
        assert len(paths(patch)) == 2 and paths(patch)[1:] == paths(before)
        click("Undo")
        assert export() == before
    load(line_art(["M250 350C250 80 740 80 740 350","M215 350H770"]))
    click("Edit","Box","Select all","Bucket","Jade")
    page.mouse.click(450,320)
    click("Apply")
    assert len(numbers(paths(export())[0])) > 20
    print("Passed bucket projected scale, gap reset, touch taps and curved boundaries")

    # Keep a colored background below repeated fills, and keep the lines selected.
    for opacity in (100,50):
        art = SVG+f'<g opacity="{opacity/100}">'.encode()
        art += b'<rect fill="#138665" x="30" y="30" width="950" height="560"/>'
        load(art+line_art(lines)[len(SVG):-6]+b"</g></svg>")
        base = export()
        click("Edit","Box","Select all","Subtract")
        drag(40,110,90,136)
        expect(button("Apply · 6")).to_be_visible()
        click("Bucket","Red")
        page.mouse.click(245,320)
        red = (209,211) if opacity == 100 else (230,235)
        green = (18,20) if opacity == 100 else (134,139)
        expect_red((245,320,*red),(350,320,*green))
        click("Apply")
        first = export()
        assert paths(first)[:1]+paths(first)[2:] == paths(base)
        click("Bucket","Blue")
        page.mouse.click(620,330)
        click("Apply")
        second = export()
        assert paths(second)[:2]+paths(second)[3:] == paths(first)
        reload()
        assert export() == second
        click("Undo")
        assert export() == first
        click("Undo")
        assert export() == base
        click("Redo","Redo")
        assert export() == second
    print("Passed repeated bucket insertions over a background in opaque and translucent layers")

    # A bow smaller than the nominal visual tolerance still divides two large cells.
    load(line_art(["M100 100H900V500H100Z","M100 300C100 300.1 900 300.1 900 300",
                   "M500 300.04V500"]))
    click("Edit","Box","Select all","Bucket","Red")
    page.mouse.click(350,445)
    expect_red((350,445,209,211),(640,445,245,255))
    click("Apply")
    assert len(paths(export())) == 4
    print("Passed bucket division at subpixel curve contact")

    # The clipped layer owns both line art and the new paint.
    load(SVG+b'<defs><clipPath id="box"><rect x="100" y="80" width="320" height="500"/></clipPath></defs>'
         b'<g clip-path="url(#box)">'+line_art(["M200 120H820V490H200Z"])[len(SVG):-6]+b'</g></svg>')
    click("Edit","Box","Select all","Bucket","Red")
    drag(185,320,835,320)
    expect_red((245,320,209,211),(550,320,245,255))
    click("Apply")
    clipped = export()
    assert b"clipPath" in clipped
    reload()
    expect_red((245,320,209,211),(550,320,245,255))
    print("Passed Bucket on a clipped layer before and after recovery")

    # Carve out a hole, then branch to a through cut across the same fill.
    plate = SVG+b'<rect fill="#1C8875" x="200" y="150" width="400" height="300"/></svg>'
    load(plate)
    intact = export()
    click("Edit")
    page.mouse.click(200,206)
    click("Path","Knife","Erase")
    page.mouse.click(400,356)
    expect(button("Apply")).to_be_enabled()
    expect_red((400,356,244,255),(400,374,26,30))
    click("Original")
    expect_red((400,356,26,30))
    expect(button("Apply")).to_be_disabled()
    click("Preview")
    slider("Cut diameter",0.9)
    expect_red((400,374,244,255))
    click("Cancel","Done")
    assert export() == intact
    click("Path","Knife","Erase")
    page.mouse.click(400,356)
    capture("erase-hole")
    click("Apply","Done")
    hole = export("erase-hole")
    assert len(paths(hole)) == 1 and paths(hole)[0].count("M") == 2
    reload()
    assert export() == hole
    click("Undo")
    assert export() == intact
    click("Edit")
    page.mouse.click(200,206)
    click("Path","Knife","Erase")
    page.mouse.click(750,356)
    expect(button("Apply")).to_be_disabled()
    drag(140,356,680,356)
    expect_red((250,356,244,255),(400,356,244,255),(400,376,26,30))
    def carve_pen(stop):
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,p] of [["pointerdown",140,.2],["pointermove",400,.6],[stop,680,1]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:72,
                    clientX:x,clientY:306,button:0,buttons:type===stop?0:1,pressure:p}));
        }""",stop)
    carve_pen("pointercancel")
    expect_red((400,356,244,255),(400,306,26,30))
    click("Straight","Apply","Done")
    expect(button("Redo")).to_be_disabled()
    channel = export("erase-channel")
    assert len(paths(channel)) == 1 and paths(channel)[0].count("M") == 2
    click("Undo")
    assert export() == intact
    click("Redo")
    reload()
    assert export() == channel
    load(export(title=EDITABLE))
    assert export() == channel
    load(plate)
    click("Edit")
    page.mouse.click(200,206)
    click("Path","Knife","Erase","Pressure")
    carve_pen("pointerup")
    expect_red((230,313,26,30),(555,313,244,255))
    click("Pressure")
    expect_red((230,313,244,255))
    page.set_viewport_size(dict(width=360,height=700))
    expect(page.locator("canvas")).to_have_attribute("width","360")
    # Resizing drops an uncommitted preview and returns to the Path panel.
    click("Knife","Erase")
    for name in ("Cut diameter","Pressure","Erase","Freehand","Straight","Apply"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    capture("erase-phone")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    print("Passed Knife eraser hole, channel, pressure, cancel, branch, editable reload and narrow controls")

    # Reopen a fill with a hole and remove more material in the same object.
    load(SVG+b'<rect fill="#1c8875" x="200" y="150" width="400" height="300"/></svg>')
    click("Edit")
    page.mouse.click(200,206)
    click("Path","Knife","Erase")
    page.mouse.click(400,356)
    click("Apply","Done")
    first_hole = export()
    click("Path","Knife")
    expect(button("Erase")).to_be_disabled()
    slider("Cut diameter",0)
    page.mouse.click(400,356)
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Knife")
    page.mouse.click(500,356)
    expect(button("Apply")).to_be_enabled()
    expect_red((400,356,245,255),(450,356,26,30),(500,356,245,255))
    click("Original")
    expect_red((400,356,245,255),(500,356,26,30))
    click("Preview","Apply","Done")
    holes = export("erase-pair")
    assert [d.count("M") for d in paths(holes)] == [3], paths(holes)
    click("Undo")
    assert export() == first_hole
    click("Redo")
    reload()
    assert export() == holes
    load(export(title=EDITABLE))
    assert export() == holes
    click("Edit")
    page.mouse.click(200,206)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    expect(page.locator("canvas")).to_have_attribute("width","360")
    for label in ("Reverse loop","Break apart","Knife"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("compound-path-phone")
    click("Knife")
    expect(button("Erase")).to_be_disabled()
    expect(button("Pressure")).to_be_enabled()
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    print("Passed repeated erasure, empty sweep, preview, compound phone controls and recovery")

    # A batch produces the same pair of holes with one history entry.
    load(plate)
    click("Edit")
    page.mouse.click(200,206)
    click("Path","Knife","Erase")
    expect(button("Next cut")).to_be_disabled()
    page.mouse.click(400,356)
    click("Next cut")
    expect(button("Next cut")).to_be_disabled()
    expect(button("Apply")).to_be_enabled()
    expect_red((400,356,244,255))
    page.mouse.click(750,356)
    expect(button("Apply")).to_be_disabled()
    expect_red((400,356,244,255))
    click("Undo cut")
    expect(button("Apply")).to_be_enabled()
    page.mouse.click(315,356)
    page.mouse.click(500,356)
    expect_red((315,356,26,30),(400,356,244,255),(500,356,244,255))
    slider("Cut diameter",0.9)
    expect_red((400,375,26,30),(500,375,244,255))
    carve_pen("pointercancel")
    expect_red((400,356,244,255),(500,375,244,255),(400,306,26,30))
    click("Original")
    expect_red((400,356,26,30),(500,356,26,30))
    for label in ("Undo cut","Next cut","Apply"):
        expect(button(label)).to_be_disabled()
    click("Preview","Undo cut")
    expect_red((400,356,244,255),(500,356,26,30))
    drag(140,302,680,302)
    expect_red((400,302,244,255),(400,356,244,255))
    click("Next cut","Undo cut")
    expect_red((400,302,26,30),(400,356,244,255))
    page.keyboard.press("Escape")
    expect(button("Knife")).to_be_visible()
    click("Done")
    assert export() == intact
    click("Path","Knife","Erase")
    page.mouse.click(400,356)
    click("Next cut")
    page.mouse.click(500,356)
    click("Next cut","Apply","Done")
    assert export() == holes
    reload()
    assert export() == holes
    click("Undo")
    assert export() == intact
    click("Redo")
    assert export() == holes
    load(export(title=EDITABLE))
    assert export() == holes
    load(plate)
    click("Edit")
    page.mouse.click(200,206)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    expect(page.locator("canvas")).to_have_attribute("width","360")
    click("Knife","Erase")
    page.mouse.click(110,340)
    click("Next cut")
    page.mouse.click(175,340)
    for label in ("Next cut","Undo cut","Freehand","Straight","Pressure","Apply"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    expect_red((110,340,244,255),(140,340,26,30),(175,340,244,255))
    capture("erase-batch-phone")
    click("Apply","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    phone_holes = export()
    assert [d.count("M") for d in paths(phone_holes)] == [3]
    reload()
    assert export() == phone_holes
    click("Undo")
    assert export() == intact
    print("Passed batch erase, miss, replace, pressure cancel, compare, local undo, Escape, replay and phone")

    # Tip changes apply to the latest cut, even while the tip editor is open.
    load(plate)
    click("Edit")
    page.mouse.click(200,206)
    click("Path","Knife","Erase","Tip")
    nib_value("Nib angle",0.5)
    nib_value("Nib roundness",0.25)
    page.mouse.move(300,356)
    page.mouse.down()
    page.mouse.move(520,356,steps=4)
    expect_red((292,356,125,150),(422,356,125,150),(422,363,26,30))
    capture("erase-tip-live")
    page.mouse.up()
    expect_red((292,356,240,255),(422,356,240,255),(422,363,26,30))
    click("Back")
    page.mouse.move(300,356)
    page.mouse.down()
    page.mouse.move(400,306,steps=4)
    page.mouse.move(520,356,steps=4)
    page.mouse.up()
    expect_red((400,306,240,255),(400,356,26,30))
    click("Straight")
    expect_red((400,306,26,30),(400,356,240,255))
    click("Freehand","Tip")
    page.mouse.click(400,356)
    expect_red((408,356,240,255),(400,363,26,30))
    click("Reset")
    expect_red((400,363,240,255))
    nib_value("Nib angle",0.75)
    nib_value("Nib roundness",0.25)
    expect_red((406,362,240,255),(406,350,26,30))
    click("Back","Next cut")
    page.mouse.click(500,356)
    expect_red((506,362,240,255),(506,350,26,30))
    click("Tip")
    nib_value("Nib angle",0.5)
    expect_red((406,362,240,255),(406,350,26,30),(508,356,240,255),(500,363,26,30))
    click("Back","Undo cut","Tip")
    expect(button("Nib angle")).to_have_value("0.5")
    page.mouse.click(500,356)
    click("Apply","Done")
    tips = export("erase-tips")
    assert [d.count("M") for d in paths(tips)] == [3]
    click("Undo")
    assert export() == intact
    click("Redo")
    reload()
    assert export() == tips
    load(export(title=EDITABLE))
    assert export() == tips
    click("Edit")
    page.mouse.click(200,206)
    click("Path","Knife","Tip")
    expect(button("Nib roundness")).to_have_value("1")
    click("Cancel")
    page.set_viewport_size(dict(width=360,height=700))
    expect(page.locator("canvas")).to_have_attribute("width","360")
    click("Knife","Tip")
    nib_value("Nib angle",0.75)
    nib_value("Nib roundness",0.25)
    for label in ("Nib angle","Nib roundness","Back","Reset","Apply","Cancel"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    page.mouse.click(110,340)
    expect(button("Apply")).to_be_enabled()
    capture("erase-tip-phone")
    click("Back","Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    print("Passed angled eraser, live width, reset, rotate, batch, recovery and phone")

    # Knife keeps both halves editable. Cancelling a new pen swipe restores the preview.
    load(ART)
    original = export()
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Knife")
    drag(140,316,290,316)
    expect(button("Apply")).to_be_disabled()
    drag(140,316,570,316)
    expect(page.get_by_text("Knife · 2 pieces",exact=True)).to_be_visible()
    expect_red((350,316,160,225))
    click("Original")
    expect_red((350,316,26,30))
    expect(button("Apply")).to_be_disabled()
    click("Pieces","Cancel","Done")
    assert export() == original
    click("Path","Knife")
    def knife_swipe(stop, pointer="pen"):
        page.evaluate("""([stop,pointerType]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,y] of [["pointerdown",140,316],["pointermove",310,316],
                ["pointermove",350,346],["pointermove",390,316],[stop,570,316]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType,pointerId:52,
                    clientX:x,clientY:y,button:0,buttons:type===stop?0:1,pressure:.4}));
        }""",[stop,pointer])
    knife_swipe("pointerup")
    expect(button("Apply")).to_be_enabled()
    expect_red((350,316,26,30))
    capture("knife-freehand")
    click("Straight")
    expect_red((350,316,160,225))
    knife_swipe("pointercancel")
    expect(button("Apply")).to_be_enabled()
    expect_red((350,316,160,225))
    capture("knife-straight")
    click("Apply","Done")
    cut = export("knife")
    assert len(paths(cut)) == 4 and paths(cut)[2:] == paths(original)[1:]
    page.mouse.click(350,176)
    drag(350,176,350,140)
    edited = export()
    assert sum(a != b for a,b in zip(paths(edited),paths(cut))) == 1
    click("Undo")
    assert export() == cut
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == cut
    click("Undo")
    assert export() == original
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Knife")
    knife_swipe("pointerup","touch")
    click("Apply","Done")
    free = export("knife-freehand")
    assert len(paths(free)) == 4 and all(290 in numbers(d) for d in paths(free)[:2])
    reload()
    assert export() == free
    print("Passed freehand and straight Knife, pointer cancellation, single-piece edit, undo and reload")

    # Repeat a two-part motif along a path. The seam of a loop appears only once.
    motif = (b'<path fill="#EB7740" d="M75 375L105 350L135 375L105 400Z"/>'
             b'<path fill="#1C8875" d="M90 378H120V390H90Z"/></svg>')
    guide = b'<path fill="none" stroke="#125e98" stroke-width="3" stroke-linejoin="round" stroke-linecap="round" '
    load(SVG+guide+b'd="M180 285C180 35 844 35 844 285"/>'+motif)
    original = export()
    click("Edit","Box","Select all","Transform","Along")
    expect(button("Add copies")).to_be_enabled()
    capture("along-arch")
    click("Guide 1/3","Follow","More copies")
    slider("Motif angle",0.75)
    slider("Motif size",0.0)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    expect(button("Guide 2/3")).to_be_enabled()
    expect(button("Add copies")).to_be_enabled()
    capture("along-compact")
    button("Cancel").press("Escape")
    expect(button("Add copies")).to_be_hidden()
    page.set_viewport_size(dict(width=1024,height=768))
    assert export() == original
    load(SVG+guide+b'd="M200 100H600V400"/>'+motif)
    original = export()
    click("Edit","Box","Select all","Transform","Along","Fewer copies","More copies")
    expect_red([300,148,233,237])
    click("Add copies")
    added = export("along")
    assert len(paths(added)) == 19 and paths(added)[:3] == paths(original)
    check_close(numbers(paths(added)[3])[:2],[170,100])
    check_close(numbers(paths(added)[-2])[:2],[600,370])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == added
    load(SVG+b'<rect x="200" y="100" width="400" height="300" fill="#aaccee"/>'+motif)
    click("Edit","Box","Select all","Transform","Along","Follow","Add copies")
    loop = paths(export())
    assert len(loop) == 19
    check_close(numbers(loop[3])[:2],[170,100])
    check_close(numbers(loop[-2])[:2],[170,275])
    # Use a known two-unit outline to distinguish painted and geometric edges.
    outlined = motif.replace(b'fill="#EB7740"',b'fill="#EB7740" stroke="#441100" stroke-width="2" '
                             b'stroke-linejoin="round" stroke-linecap="round"')
    load(SVG+guide+b'd="M200 100H900"/>'+outlined)
    original = export()
    click("Edit","Box","Select all","Transform","Along","Placement")
    expect(button("Copies along path")).to_be_hidden()
    expect(button("Along shift")).to_be_disabled()
    click("X · Center","Y · Middle")
    nib_value("Along spacing",0.5)  # 55% of the original 100-unit step
    nib_value("Along shift",0.4)    # 18% of the 700-unit guide
    click("Placement","Follow","Placement")
    expect(button("X · Left")).to_be_visible()
    expect(button("Y · Top")).to_be_visible()
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    capture("along-placement")
    click("Add copies")
    page.set_viewport_size(dict(width=1024,height=768))
    placed = export("along-placement")
    copies = paths(placed)
    assert len(copies) == 19 and copies[:3] == paths(original)
    for i in range(8):
        check_close(numbers(copies[3+2*i])[:2],[327+55*i,126])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == placed

    load(SVG+b'<rect x="200" y="100" width="400" height="300" fill="#aaccee"/>'+motif)
    click("Edit","Box","Select all","Transform","Along","Follow","Placement")
    nib_value("Along shift",0.5)
    click("Add copies")
    shifted = paths(export())
    assert len(shifted) == 19
    for i in range(8):
        check_close(numbers(shifted[3+2*i]),numbers(loop[3+2*((i+4)%8)]))

    load(SVG+guide+b'd="M200 100H900"/>'+motif)
    original = export()
    click("Edit","Box","Select all","Transform","Along","Placement","Guide 1/3")
    nib_value("Along shift",0.75)
    click("Guide 2/3","Guide 3/3")
    expect(button("Along shift")).to_be_disabled()
    nib_value("Along spacing",0.5)
    check_close([float(button("Along shift").input_value())],[0])
    button("Cancel").press("Escape")
    assert export() == original
    print("Passed Along placement, painted corner, spacing, shift, wrap and guide change")
    print("Passed Follow, guide switch, open and closed repeat, escape, undo and reload")

    # Keep Inkscape layers and composite overlapping children as one group.
    layered = (SVG + b'<g xmlns:i="http://www.inkscape.org/namespaces/inkscape" i:groupmode="layer">'
               b'<path fill="#1C8875" d="M100 100H600V400H100Z"/></g>'
               b'<g opacity=".5"><rect fill="red" x="180" y="125" width="200" height="200"/>'
               b'<g fill="blue"><rect x="265" y="180" width="220" height="140"/></g></g></svg>')
    load(layered)
    expect(button("Layers, layer 2")).to_be_enabled()
    expect_red((210,260,140,143),(320,260,13,15),(430,260,13,15),(520,260,28,28))
    imported_layers = export("import-layers")
    groups = ET.fromstring(imported_layers).findall("{*}g")
    assert [float(g.get("opacity")) for g in groups] == [1,.5]
    assert [len(g.findall("{*}path")) for g in groups] == [1,2]
    load(imported_layers)
    assert export() == imported_layers
    click("Layers, layer 2","Hide","Layers, layer 2")
    expect_red((210,260,28,28),(320,260,28,28))
    click("Undo")
    expect_red((320,260,13,15))
    load(export(title=EDITABLE))
    assert export() == imported_layers
    click("Edit","Box","Select all")
    expect(button("Apply · 2")).to_be_visible()
    click("Clear")
    print("Passed Inkscape layers, group compositing, plain and editable reopen and hide")

    # Paint across tile boundaries on a separate layer over a vector shape.
    load(SVG+b'<rect x="100" y="100" width="250" height="260" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels")
    expect(button("Move layer")).to_be_enabled()
    expect(button("Pixel brush")).to_be_enabled()
    click("Red")
    drag(130,236,474,236)
    expect_red((132,236,210,210),(256,236,210,210),(390,236,210,210))
    click("Undo")
    expect_red((256,236,32,32),(390,236,253,255))
    click("Redo","Eraser")
    drag(256,202,256,270)
    expect_red((256,236,32,32),(390,236,210,210))
    click("Pixel brush","Blue","Pixel brush","Sample pixel")
    expect(button("Cancel")).to_be_visible()
    page.mouse.click(390,236)
    expect(button("Red")).to_have_attribute("aria-pressed","true")
    click("Pixel brush")
    drag(200,302,382,302)
    expect_red((256,302,210,210))
    page.mouse.move(145,340)
    page.mouse.down()
    page.mouse.move(390,340)
    expect_red((256,340,210,210))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((256,340,32,32))
    def pixel_pen(stop):
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,pressure] of [["pointerdown",150,.2],["pointermove",324,1],[stop,324,0]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:63,
                    clientX:x,clientY:366,button:0,buttons:type===stop?0:1,pressure}));
        }""",stop)
    pixel_pen("pointercancel")
    expect_red((280,366,32,32))
    pixel_pen("pointerup")
    expect_red((160,366,210,210),(160,370,32,32),(310,370,210,210))
    click("Pixel brush")
    slider("Pixel brush opacity",.5)
    capture("pixel-tools")
    drag(184,400,444,400)
    expect_red((260,400,118,125))
    click("Layers, layer 2","Lock","Layers, layer 2")
    expect(button("Move layer")).to_be_disabled()
    drag(140,193,300,193)
    expect_red((242,193,32,32))
    click("Layers, layer 2","Unlock","+ Layer","Layers, layer 3")
    expect(button("Edit")).to_be_enabled()
    click("Blue")
    drag(245,200,245,264)
    expect_red((245,236,52,52))
    reload()
    expect_red((245,236,52,52),(256,236,32,32),(310,370,210,210),(260,400,118,125))
    click("Undo")
    expect_red((245,236,210,210))
    click("Undo")
    expect(button("Pixel brush")).to_be_enabled()
    click("Redo","Redo")
    expect_red((245,236,52,52))
    print("Passed new pixel layer, paint, erase, sample, preview, cancel, pressure, opacity, lock, mixed undo and reopen")

    # A pixel pencil should land in exactly one row even across two seams.
    load(SVG+b'<rect x="100" y="100" width="450" height="340" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush")
    nib_value("Brush hardness",0)
    click("Pencil")
    expect(button("Brush hardness")).to_be_disabled()
    nib_value("Brush diameter",0)
    drag(181,240,420,240)
    expect_red((255,240,210,210),(256,240,210,210),(384,240,210,210),
               (256,239,32,32),(256,241,32,32))
    click("Pencil")
    expect(button("Brush hardness")).to_be_enabled()
    assert float(button("Brush hardness").input_value()) == 0
    nib_value("Brush diameter",math.sqrt(10/255))
    drag(181,290,420,290)
    expect_red((256,290,190,204),(256,292,133,139),(256,296,32,32))
    nib_value("Brush diameter",1)
    # Preview the broad soft tip before committing anything. Cancellation
    # restores both the vector backdrop and untouched empty pixel tiles.
    page.mouse.move(180,395)
    page.mouse.down()
    page.mouse.move(410,395,steps=6)
    expect_red((256,395,208,210),(384,395,208,210),(256,332,121,126))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((256,395,32,32),(384,395,32,32),(256,332,32,32))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(page.get_by_text("Hardness",exact=True)).to_be_visible()
    capture("pixel-hardness-compact")
    click("Pencil")
    expect(button("Brush hardness")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    capture("pixel-pencil")
    reload()
    expect_red((256,240,210,210),(256,241,32,32),(256,292,133,139))
    click("Undo")
    expect_red((256,240,210,210),(256,292,32,32))
    click("Undo")
    expect_red((256,240,32,32))
    click("Redo","Redo")
    expect_red((256,240,210,210),(256,292,133,139))
    print("Passed single pixel pencil, brush hardness, size, compact controls and replay")

    # Pixel symmetry reflects quantized taps, including mask and eraser.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(page.get_by_text("Hard",exact=True)).to_be_visible()
    capture("pixel-mirror-brush-compact")
    click("Stroke","Both","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect(button("Both")).to_have_attribute("aria-pressed","true")
    quartet = [(x,y) for x in (211,812) for y in (270,493)]
    def quartet_red(red):
        expect_red(*[(x,y,red,red) for x,y in quartet])
    page.mouse.move(211,270)
    page.mouse.down()
    quartet_red(210)
    page.keyboard.press("Escape")
    page.mouse.up()
    quartet_red(32)
    page.mouse.click(211,270)
    quartet_red(210)
    expect_red((813,270,32,32),(211,494,32,32))
    click("Undo")
    quartet_red(32)
    click("Redo","Eraser")
    page.mouse.click(211,270)
    quartet_red(32)
    click("Undo")
    quartet_red(210)
    click("Layers, layer 2","White","Paint mask")
    expect(button("Both")).to_have_attribute("aria-pressed","true")
    page.mouse.click(211,270)
    quartet_red(32)
    click("Reveal")
    page.mouse.click(211,270)
    quartet_red(210)
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("pixel-mirror-mask-compact")
    click("Both","Radial","Pair 4×")
    expect(button("Pair 8×")).to_have_attribute("aria-pressed","true")
    capture("pixel-mirror-radial-compact")
    click("Pair 8×","Done","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    reload()
    quartet_red(210)
    click("Undo")
    quartet_red(32)
    click("Redo")
    quartet_red(210)

    # A custom pivot is in page coordinates and placing it leaves no mark.
    click("Move layer")
    drag(160,240,197,266)
    expect_red((248,296,210,210),(211,270,32,32))
    click("Move layer","Red","Pixel brush","Stroke","Radial","Place")
    page.mouse.click(340,310)
    expect(button("Reset")).to_be_enabled()
    click("Done","Pixel brush")
    page.mouse.click(430,350)
    spin = [(430,350),(300,400),(250,270),(380,220)]
    expect_red(*[(x,y,210,210) for x,y in spin])
    capture("pixel-mirror-pivot")
    click("Pixel brush","4×","Off","Done")
    expect_red((340,310,32,32))
    reload()
    expect_red(*[(x,y,210,210) for x,y in spin])
    click("Undo")
    expect_red(*[(x,y,32,32) for x,y in spin])
    click("Undo")
    quartet_red(210)
    print("Passed pixel mirrors, grid ties, live cancel, eraser, mask, pivot, radial, compact controls and replay")

    # Equally spaced dabs keep their pitch across multiple pointer events.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(10/255))
    expect(button("Brush spacing")).to_have_value("0")
    nib_value("Brush spacing",1)
    expect(page.get_by_text("Spacing 200%",exact=True)).to_be_visible()
    drag(190,240,301,240)
    def dots(y,ink,background):
        expect_red(*[(x,y,ink,ink) for x in range(190,301,22)],
                   *[(x,y,background,background) for x in range(201,301,22)])
    dots(240,210,32)
    click("Stroke","Flip X","Done")
    drag(190,290,301,290)
    dots(290,210,32)
    expect_red((833,290,210,210),(822,290,32,32),(811,290,210,210))
    capture("pixel-dabs")
    click("Flip X","Off","Done")
    nib_value("Brush spacing",0)
    drag(190,340,301,340)
    dots(340,210,210)
    click("Layers, layer 2","White","Paint mask")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    nib_value("Brush spacing",1)
    expect(page.get_by_text("Spacing 200%",exact=True)).to_be_visible()
    capture("pixel-mask-dabs-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    drag(190,340,301,340)
    dots(340,32,210)
    # The live mask can be visible while its multi-tile edit is still
    # cancellable. Wait for the brush panel before checking persistence.
    click("Done")
    reload()
    dots(240,210,32)
    dots(290,210,32)
    dots(340,32,210)
    click("Undo")
    dots(340,210,210)
    click("Redo")
    dots(340,32,210)
    # A pen flipped over while Retouch is selected still draws with
    # the eraser. Exercise it separately from switching tools by hand.
    click("Eraser")
    nib_value("Eraser diameter",0)
    click("Eraser","Red","Pixel brush")
    nib_value("Brush diameter",math.sqrt(10/255))
    drag(190,390,301,390)
    expect_red((206,390,210,210),(210,390,210,210))
    nib_value("Brush spacing",1)
    click("Retouch")
    expect(button("Brush spacing")).to_be_hidden()
    def invert_eraser(stop):
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            for (const [type,x] of [["pointerdown",190],["pointermove",300],[stop,300]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:72,
                    clientX:x,clientY:390,button:5,buttons:type===stop?0:32,pressure:1}));
        }""",stop)
    invert_eraser("pointercancel")
    expect_red((206,390,210,210),(210,390,210,210))
    invert_eraser("pointerup")
    expect_red((206,390,32,32),(210,390,210,210),(214,390,32,32))
    click("Undo")
    expect_red((206,390,210,210),(210,390,210,210))
    click("Pixel brush","Retouch","Eraser")
    drag(190,390,300,390)
    expect_red((206,390,32,32),(210,390,210,210),(214,390,32,32))
    print("Passed brush spacing, mirror copies, continuous reset, mask, compact controls, undo and recovery")

    # The stabilized tip waits out small wobbles and travels the
    # remaining screen distance on release, including on layer masks.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil","Stroke")
    expect(button("Stroke stabilization")).to_have_value("0")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    nib_value("Stroke stabilization",.5)
    expect(page.get_by_text("Steady 16 pt",exact=True)).to_be_visible()
    capture("pixel-steady-compact")
    click("Done")
    expect(button("Steady")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    nib_value("Brush diameter",0)
    def wobble():
        page.mouse.move(180,240)
        page.mouse.down()
        page.mouse.move(180,252)
        page.mouse.move(300,240)
    wobble()
    expect_red((180,252,32,32),(284,240,210,210),(285,240,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((180,240,32,32),(284,240,32,32))
    wobble()
    page.mouse.up()
    expect_red((180,252,32,32),(284,240,210,210),(300,240,210,210))
    click("Layers, layer 2","White","Paint mask","Steady")
    expect(page.get_by_text("Steady 16 pt",exact=True)).to_be_visible()
    click("Done")
    wobble()
    expect_red((284,240,32,32),(285,240,210,210))
    page.mouse.up()
    expect_red((300,240,32,32))
    click("Done")
    reload()
    expect_red((300,240,32,32))
    click("Undo")
    expect_red((180,252,32,32),(300,240,210,210))
    click("Undo")  # Remove the white mask without erasing the stroke.
    expect_red((180,240,210,210),(300,240,210,210))
    click("Undo")
    expect_red((180,240,32,32),(300,240,32,32))
    click("Redo","Redo")
    expect_red((180,240,210,210),(300,240,210,210))
    click("Redo")
    expect_red((180,240,32,32),(300,240,32,32))

    # A sixteen-point trail spans eight layer pixels at double zoom.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("2×","Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil","Stroke")
    nib_value("Stroke stabilization",.5)
    click("Done")
    nib_value("Brush diameter",0)
    wobble()
    expect_red((180,252,32,32),(284,240,210,210),(286,240,32,32))
    page.mouse.up()
    expect_red((300,240,210,210))
    click("Eraser")
    nib_value("Eraser diameter",0)
    wobble()
    expect_red((242,240,32,32),(292,240,210,210))
    page.mouse.up()
    expect_red((292,240,32,32))
    click("Undo")
    expect_red((242,240,210,210),(292,240,210,210))
    print("Passed pixel stabilization, lag, lift, cancel, compact controls, mask, replay and zoomed eraser")

    # Half-pressure strokes have predictable widths on the pixel grid.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(15/255))
    click("Stroke")
    expect(button("Linear")).to_have_attribute("aria-pressed","true")
    expect(button("Minimum brush size")).to_have_value("0")
    click("Done")
    def half_pressure(y,stop="pointerup"):
        page.evaluate("""([y,stop]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x] of [["pointerdown",196],["pointermove",324],[stop,324]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:74,
                    clientX:x,clientY:y,button:0,buttons:type===stop?0:1,pressure:type===stop?0:.5}));
        }""",[y,stop])
    def brush_width(y,r):
        expect_red((260,y+r-1,210,210),(260,y+r,32,32),(260,y-r,210,210),(260,y-r-1,32,32))
    half_pressure(200)
    brush_width(200,4)
    click("Stroke","Soft","Done")
    half_pressure(230)
    brush_width(230,6)
    click("Stroke","Firm")
    capture("pixel-pressure")
    click("Done")
    half_pressure(260,"pointercancel")
    half_pressure(290)
    expect_red((260,260,32,32))
    brush_width(290,2)
    click("Stroke")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    nib_value("Minimum brush size",.5)
    click("Flip X")
    expect(page.get_by_text("0°",exact=True)).to_be_visible()
    expect(page.get_by_text("Min size 50%",exact=True)).to_be_visible()
    capture("pixel-pressure-compact")
    click("Off")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done")
    half_pressure(320)
    brush_width(320,5)
    click("Stroke")
    nib_value("Minimum brush size",1)
    click("Done")
    half_pressure(350)
    brush_width(350,8)
    click("Layers, layer 2","White","Paint mask","Stroke")
    expect(button("Firm")).to_have_attribute("aria-pressed","true")
    nib_value("Minimum brush size",0)
    click("Done")
    half_pressure(350)
    expect_red((260,351,32,32),(260,352,210,210))
    click("Done")
    reload()
    expect_red((260,351,32,32),(260,352,210,210))
    click("Undo")
    for row,radius in [(200,4),(230,6),(290,2),(320,5),(350,8)]:
        brush_width(row,radius)
    print("Passed size pressure curves, minimum, fixed width, compact controls, mask, cancel and replay")

    # Replay the same 2400 pt/s movement in both directions of the
    # speed slider. A 20 px tip leaves a 4 px or 16 px line.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(19/255))
    click("Stroke")
    expect(button("Neutral")).to_be_disabled()
    nib_value("Brush speed response",1)
    expect(page.get_by_text("Fast · Thin 100%",exact=True)).to_be_visible()
    capture("pixel-speed")
    click("Done")
    def moving_pencil(y,stop="pointerup"):
        page.evaluate("""([y,stop]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,ms] of [["pointerdown",196,2000],["pointermove",316,2050],
                ["pointermove",436,2100],[stop,436,3100]]) {
                const e = new PointerEvent(type,{pointerType:"pen",pointerId:75,
                    clientX:x,clientY:y,button:0,buttons:type===stop?0:1,pressure:1});
                Object.defineProperty(e,"timeStamp",{value:ms});
                canvas.dispatchEvent(e);
            }
        }""",[y,stop])
    def speed_width(y,r):
        expect_red((376,y+r-1,210,210),(376,y+r,32,32),(376,y-r,210,210),
                   (376,y-r-1,32,32),(436,y+r,32,32))
    moving_pencil(180)
    speed_width(180,2)
    click("Stroke")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    nib_value("Brush speed response",0)
    expect(page.get_by_text("Fast · Bold 100%",exact=True)).to_be_visible()
    click("Flip X")
    expect(button("Flip X")).to_have_attribute("aria-pressed","true")
    capture("pixel-speed-compact")
    click("Off")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done")
    moving_pencil(230,"pointercancel")
    moving_pencil(280)
    expect_red((376,230,32,32))
    speed_width(280,8)
    click("Stroke","Neutral")
    expect(button("Brush speed response")).to_have_value("0.5")
    click("Done")
    moving_pencil(330)
    speed_width(330,10)
    click("Undo")
    expect_red((376,330,32,32))
    click("Redo")
    reload()
    for row,radius in [(180,2),(280,8),(330,10)]:
        speed_width(row,radius)
    print("Passed pixel speed, stationary lift, compact controls, cancel, undo and replay")

    # Save two 20 px pencils with different dynamics. A later read must
    # notice a changed record even if the button still has the same title.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(19/255))
    click("Stroke","Firm")
    nib_value("Brush speed response",1)
    click("Presets")
    expect(button("1 · Empty")).to_be_disabled()
    expect(button("Clear")).to_be_disabled()
    click("Store","1 · Empty")
    expect(page.get_by_text("Saved brush 1",exact=True)).to_be_visible()
    key = "moxi.preference.vector-editor.26"
    last_key = "moxi.preference.vector-editor.31"
    def stored_brush(k):
        return page.evaluate("k=>localStorage.getItem(k)",k)
    first_brush = stored_brush(key)
    assert first_brush and len(base64.b64decode(first_brush)) == 34
    click("Back","Soft","Neutral","Tip","Follow")
    nib_value("Brush jitter",.25)
    nib_value("Minimum brush opacity",.5)
    click("Fade","Both","Repeat","Back","Back","Spray","Airbrush")
    nib_value("Airbrush flow",24/99)
    nib_value("Airbrush rate",1)
    click("Motion only","Back","Presets","Store","6 · Empty")
    other_brush = stored_brush(last_key)
    assert other_brush and other_brush != first_brush
    click("Clear")
    expect(button("Clear")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Clear")).to_have_attribute("aria-pressed","false")
    for title in ("1 · Pencil 20 px","2 · Empty","6 · Pencil 20 px","Store","Clear","Back","Done"):
        expect(button(title)).to_be_in_viewport()
        bounds = button(title).bounding_box()
        assert min(bounds["width"],bounds["height"]) >= 44
    capture("pixel-presets-compact")
    click("Back")
    for title in ("Off","Flip X","Flip Y","Both","Presets","Done"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Presets","Store")
    expect(button("Store")).to_have_attribute("aria-pressed","true")
    page.keyboard.press("h")
    expect(button("Previous")).to_be_visible()
    page.keyboard.press("h")
    click("Presets")
    expect(button("Store")).to_have_attribute("aria-pressed","false")
    click("Done")
    reload()
    click("Red","Pixel brush","Stroke","Flip X","Texture","Weave","Back","Presets","6 · Pencil 20 px")
    for title in ("Soft","Flip X","Texture","Spray","Tip"):
        expect(button(title)).to_have_attribute("aria-pressed","true")
    click("Spray")
    expect(button("Motion only")).to_have_attribute("aria-pressed","true")
    expect(button("Airbrush rate")).to_have_value("1")
    assert math.isclose(float(button("Airbrush flow").input_value()),24/99,abs_tol=1e-6)
    click("Back","Tip")
    expect(button("Follow")).to_have_attribute("aria-pressed","true")
    expect(button("Minimum brush opacity")).to_have_value("0.5")
    expect(button("Brush jitter")).to_have_value("0.25")
    click("Fade")
    for title in ("Both","Repeat"):
        expect(button(title)).to_have_attribute("aria-pressed","true")
    click("Back","Back","Texture","Solid","Back","Off","Presets","1 · Pencil 20 px")
    expect(button("Brush speed response")).to_have_value("1")
    expect(button("Firm")).to_have_attribute("aria-pressed","true")
    click("Done")
    expect(button("Pencil")).to_have_attribute("aria-pressed","true")
    moving_pencil(200)
    speed_width(200,2)
    # A single undo removes the paint, a second the layer itself.
    click("Undo")
    expect_red((376,200,32,32))
    click("Undo")
    expect(button("Layers, layer 1")).to_be_visible()
    click("Redo","Redo")
    speed_width(200,2)
    click("Layers, layer 2","Quick Mask","Remove","Stroke","Presets","6 · Pencil 20 px","Done")
    expect(button("Remove")).to_have_attribute("aria-pressed","true")
    click("Add","Spray","Presets","1 · Pencil 20 px","Done")
    moving_pencil(300)
    # Quick Mask filters the overlay edge. Check its center and the excluded area.
    expect_red((376,300,32,32),(376,303,141,146))
    click("Cancel","Layers, layer 2","White","Paint mask","Reveal","Stroke","Presets","1 · Pencil 20 px","Done")
    expect(button("Reveal")).to_have_attribute("aria-pressed","true")
    click("Hide")
    moving_pencil(200)
    expect_red((376,200,32,32))
    click("Done","Undo")
    speed_width(200,2)
    load(LEAF)
    page.evaluate("() => localStorage.setItem('moxi.preference.vector-editor.27','AAAA')")
    click("Layers, layer 1","+ Pixels","Pixel brush","Stroke","Presets","Store")
    expect(button("2 · Damaged")).to_be_disabled()
    page.evaluate("([k,v])=>localStorage.setItem(k,v)",[key,other_brush])
    click("1 · Pencil 20 px")
    expect(page.get_by_text("Brush changed · Try again",exact=True)).to_be_visible()
    assert stored_brush(key) == other_brush
    expect(button("Store")).to_have_attribute("aria-pressed","false")
    page.evaluate("""() => {
        window.writeBrush=Storage.prototype.setItem;
        Storage.prototype.setItem=function(k,v) {
            if (k.startsWith("moxi.preference.")) throw new Error("quota");
            return window.writeBrush.call(this,k,v);
        };
    }""")
    click("Store","1 · Pencil 20 px")
    expect(page.get_by_text("Cannot save brushes",exact=True)).to_be_visible()
    assert stored_brush(key) == other_brush
    page.evaluate("Storage.prototype.setItem=window.writeBrush; delete window.writeBrush")
    click("Store","1 · Pencil 20 px")
    expect(button("1 · Brush 12 px")).to_be_enabled()
    assert stored_brush(key) not in (None,other_brush) and stored_brush(last_key) == other_brush
    page.evaluate("""() => {
        window.clearBrush=Storage.prototype.removeItem;
        Storage.prototype.removeItem=function(k) {
            if (k.startsWith("moxi.preference.")) throw new Error("offline");
            return window.clearBrush.call(this,k);
        };
    }""")
    click("Clear","6 · Pencil 20 px")
    expect(page.get_by_text("Cannot save brushes",exact=True)).to_be_visible()
    assert stored_brush(last_key) == other_brush
    page.evaluate("Storage.prototype.removeItem=window.clearBrush; delete window.clearBrush")
    click("Clear","2 · Damaged","Clear","6 · Pencil 20 px","Clear","1 · Brush 12 px")
    expect(button("Clear")).to_be_disabled()
    for slot in (key,"moxi.preference.vector-editor.27",last_key):
        assert stored_brush(slot) is None
    click("Done")
    print("Passed brush presets, dynamics, reload, painted width, undo, masks, stale slots and write failure")

    # A one-pixel pencil isolates the fade from neighboring dab coverage.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    click("Stroke","Tip","Fade")
    expect(button("Off")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Opacity","Triangle")
    nib_value("Fade length",math.sqrt(63/4095))
    expect(page.get_by_text("Length 64 px",exact=True)).to_be_visible()
    assert button("Triangle").bounding_box()["height"] >= 44
    capture("fade-compact")
    click("Back")
    expect(button("Fade")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done")
    expect(page.get_by_text("Auto spacing",exact=True)).to_be_visible()
    drag(600,156,920,156)
    triangle = [(600+x,156,v-1,v+1) for x,v in
                [(0,32),(32,121),(64,210),(96,121),(128,32),(192,210)]]
    expect_red(*triangle)
    click("Stroke","Tip","Fade","Fade out","Repeat","Done")
    drag(600,212,920,212)
    repeat = [(600,212,210,210),(632,212,120,122),(663,212,34,36),(664,212,210,210)]
    expect_red(*repeat)
    nib_value("Brush diameter",math.sqrt(7/255))
    click("Stroke","Tip","Fade","Size","Once","Done")
    drag(600,268,920,268)
    width = [(600,271,210,210),(632,269,210,210),(632,270,32,32),
             (700,268,210,210),(700,269,32,32)]
    expect_red(*width)
    click("Stroke","Tip","Fade","Both","Done")
    drag(600,324,920,324)
    both = [(600,327,210,210),(700,324,32,32)]
    expect_red(*both)
    click("Undo")
    expect_red((600,327,32,32),*width)
    click("Redo")
    reload()
    expect_red(*triangle,*repeat,*width,*both)
    capture("brush-fades")
    print("Passed compact fade, triangle opacity, reverse repeat, size, combined fade, history and reload")

    # Scatter is frozen per gesture and repeated exactly by pixel history.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(11/255))
    click("Stroke","Tip")
    expect(button("Brush jitter")).to_have_value("0")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    nib_value("Brush jitter",1)
    expect(page.get_by_text("Jitter 200%",exact=True)).to_be_visible()
    assert button("Brush jitter").bounding_box()["height"] >= 44
    capture("jitter-compact")
    click("Back")
    expect(button("Tip")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done")
    expect(page.get_by_text("Auto spacing",exact=True)).to_be_visible()

    def scatter(row):
        return page.evaluate("""async row => {
            await new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)));
            const canvas = document.querySelector('canvas');
            const data = canvas.getContext('2d').getImageData(560,row-36,400,72).data;
            const points = [];
            for (let i=0; i<data.length; i+=4)
                if (data[i]===210) points.push(i/4);
            return points;
        }""",row)

    page.mouse.move(600,156)
    page.mouse.down()
    page.mouse.move(920,156,steps=4)
    assert scatter(156)
    page.keyboard.press("Escape")
    page.mouse.up()
    assert not scatter(156)
    drag(600,156,920,156)
    expect(button("Undo")).to_be_enabled()
    capture("jitter-first")
    dots = scatter(156)
    assert dots and 5 <= dots[0]//400 < 24 and 48 <= dots[-1]//400 <= 66
    drag(600,244,920,244)
    capture("jitter-pair")
    other = scatter(244)
    assert other and dots != other
    click("Undo")
    expect(button("Redo")).to_be_enabled()
    assert not scatter(244) and scatter(156) == dots
    click("Redo","Eraser")
    assert scatter(244) == other
    drag(600,244,920,244)
    erased = scatter(244)
    assert 0 < len(erased) < len(other)
    click("Undo")
    assert scatter(244) == other
    click("Pixel brush","Pixel brush","Stroke","Tip")
    nib_value("Brush jitter",0)
    click("Done")
    expect(page.get_by_text("Spacing off",exact=True)).to_be_visible()
    drag(600,332,920,332)
    expect_red((760,332,210,210),(760,340,32,32))
    reload()
    expect_red((760,332,210,210))
    assert scatter(156) == dots and scatter(244) == other
    capture("jitter-restored")
    print("Passed compact brush jitter, bounded spread, distinct strokes, cancel, eraser, zero, history and reload")

    # Isolate pen opacity from brush size, including compact controls.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(15/255))
    click("Stroke")
    nib_value("Minimum brush size",1)
    click("Firm","Tip")
    expect(button("Minimum brush opacity")).to_have_value("1")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    nib_value("Minimum brush opacity",0)
    expect(page.get_by_text("Min opacity 0%",exact=True)).to_be_visible()
    assert button("Minimum brush opacity").bounding_box()["height"] >= 44
    capture("pen-opacity-compact")
    click("Back")
    expect(button("Tip")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done")
    expect(page.get_by_text("Auto spacing",exact=True)).to_be_visible()
    half_pressure(200)
    half_pressure(230,"pointercancel")
    expect_red((260,200,120,122),(260,207,120,122),(260,208,32,32),(260,230,32,32))
    click("Stroke","Tip")
    nib_value("Minimum brush opacity",.5)
    click("Done")
    half_pressure(260)
    expect_red((260,260,164,166))
    click("Stroke","Tip")
    nib_value("Minimum brush opacity",1)
    click("Done")
    expect(page.get_by_text("Spacing off",exact=True)).to_be_visible()
    half_pressure(320)
    brush_width(320,8)
    click("Layers, layer 2","White","Paint mask","Stroke","Tip")
    nib_value("Minimum brush opacity",0)
    click("Done")
    half_pressure(320)
    expect_red((260,320,120,122))
    click("Done")
    reload()
    expect_red((260,200,120,122),(260,260,164,166),(260,320,120,122))
    click("Undo")
    brush_width(320,8)
    click("Redo")
    expect_red((260,320,120,122))
    capture("pen-opacity")
    print("Passed independent pen opacity, fixed size, mask, cancellation, compact controls, history and reload")

    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush")
    nib_value("Brush diameter",math.sqrt(15/255))
    click("Stroke","Flip X")
    nib_value("Minimum brush size",1)
    click("Tip")
    nib_value("Minimum brush opacity",0)
    click("Done")
    half_pressure(200)
    expect_red((260,200,120,122),(764,200,120,122))
    drag(196,280,324,280)
    expect_red((260,280,210,210),(764,280,210,210))
    click("Eraser")
    nib_value("Eraser diameter",.25)
    half_pressure(280)
    expect_red((260,280,120,122),(764,280,120,122))
    click("Undo")
    expect_red((260,280,210,210),(764,280,210,210))
    click("Layers, layer 2","Quick Mask")
    half_pressure(330)
    expect_red((260,330,85,91),(764,330,85,91),(764,360,141,146))
    click("Cancel")
    expect_red((764,330,32,32))
    print("Passed mirrored smooth pressure paint, erase and Quick Mask")

    # The first mark straddles a tile boundary at document x=640.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(16/255))
    click("Layers, layer 2","Zoom")
    field = button("Zoom percent")
    expect(field).to_have_value("100")
    for invalid in ("0","6400.01","1..5"):
        field.fill(invalid)
        expect(button("Apply")).to_be_disabled()
    field.fill("37.5")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    page.mouse.click(560,382)
    expect_red((560,382,210,210),(570,382,32,32))
    capture("zoom-below-fit")
    click("Layers, layer 2","Zoom")
    expect(field).to_have_value("37.5")
    click("1:1")
    expect_red((640,382,210,210),(560,382,32,32))
    saved = export(title=MIXED_EDITABLE)
    click("Layers, layer 2","Zoom")
    field.fill("125,5")
    click("Apply")
    expect_red((673,382,210,210),(640,382,32,32))
    assert export(title=MIXED_EDITABLE) == saved
    page.mouse.click(351,382)
    expect_red((351,382,210,210))
    click("Undo")
    expect_red((351,382,32,32),(673,382,210,210))
    click("Redo")
    expect_red((351,382,210,210))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Layers, layer 2","Zoom")
    expect(field).to_have_value("125.5")
    for name in ("Back","Zoom percent","Apply","1:1"):
        expect(button(name)).to_be_in_viewport()
    capture("zoom-compact")
    click("1:1")
    expect_red((288,348,210,210),(32,348,210,210))
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Layers, layer 2","+90°","Zoom")
    field.fill("150")
    click("Apply")
    expect_red((512,574,210,210),(512,190,210,210))
    page.mouse.click(608,382)
    click("Fit")
    expect_red((512,318,210,210),(384,382,210,210),(640,382,210,210))
    reload()
    expect_red((512,318,210,210),(384,382,210,210),(640,382,210,210))
    print("Passed fractional bitmap zoom, rotation, compact 100%, undo, replay and export")

    # A one-pixel edit stays addressable after moving its layer at 6400%.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    click("Layers, layer 2","Zoom")
    button("Zoom percent").fill("6400")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    page.mouse.click(544,414)
    expect_red((544,414,210,210),(608,414,32,32))
    click("Move layer")
    drag(544,414,608,414)
    expect_red((544,414,32,32),(608,414,210,210))
    capture("zoom-one-pixel")
    click("Move layer","Layers, layer 2","White","Paint mask")
    expect(button("Reveal")).to_be_visible()
    page.mouse.click(608,414)
    expect_red((608,414,32,32))
    click("Undo")
    expect_red((608,414,210,210))
    click("Fit")
    expect_red((513,382,210,210),(512,382,32,32))
    print("Passed single-pixel painting, layer movement and masks at 6400%")

    # Pan and inspect without handing any contacts to the active pencil.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(12/255))
    page.mouse.click(512,382)
    expect_red((512,382,210,210))
    before_pan = export(title=MIXED_EDITABLE)
    click("Layers, layer 2","Zoom","Pan","+")
    expect(page.get_by_text("200%",exact=True)).to_be_visible()
    drag(500,300,580,340)
    expect_red((592,422,210,210),(512,382,32,32))
    click("+")
    expect_red((672,462,210,210))
    click("−")
    expect_red((592,422,210,210))
    def pan_contact(device, events):
        page.evaluate("""([device,events])=>{
            const c=document.querySelector("canvas");
            for (const [id,kind,x,y] of events)
                c.dispatchEvent(new PointerEvent("pointer"+kind,{pointerType:device,pointerId:id,
                    clientX:x,clientY:y,button:0,buttons:kind==="up"||kind==="cancel"?0:1,pressure:.5}));
        }""",[device,events])
    pan_contact("pen",[[79,"down",300,380],[79,"move",220,340],[79,"cancel",0,0]])
    expect_red((512,382,210,210))
    pan_contact("touch",[[71,"down",412,382],[72,"down",612,382],
                         [71,"move",312,382],[72,"move",712,382],[71,"up",312,382],
                         [72,"move",760,362],[72,"up",760,362]])
    expect(page.get_by_text("400%",exact=True)).to_be_visible()
    expect_red((560,362,210,210),(512,382,32,32))
    capture("zoom-pan")
    click("Done")
    expect(button("Layers, layer 2")).to_be_visible()
    assert export(title=MIXED_EDITABLE) == before_pan
    page.mouse.click(432,362)
    expect_red((432,362,210,210))
    click("Fit")
    expect_red((480,382,210,210),(512,382,210,210))
    click("Undo")
    assert export(title=MIXED_EDITABLE) == before_pan
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Layers, layer 2","Zoom")
    capture("pan-entry-compact")
    click("Pan","1:1")
    expect(page.get_by_text("100%",exact=True)).to_be_visible()
    for name in ("−","+","Fit","Done","1:1"):
        expect(button(name)).to_be_in_viewport()
    capture("pan-compact")
    page.keyboard.press("Escape")
    expect(button("Layers, layer 2")).to_be_visible()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    print("Passed mouse pan, stylus cancel, pinch to drag, compact controls and edit after pan")

    # High zoom exposes pixel edges while the pencil still edits whole cells.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    click("Layers, layer 2","Zoom","Pan","+","+","+","+","+","Done")
    expect(button("Fit")).to_be_visible()
    page.mouse.click(528,398)
    expect_red((528,398,210,210),(544,398,32,32))
    clean_png = export(title="PNG  2048×1304")
    clean_svg = export(title=MIXED_EDITABLE)
    click("Layers, layer 2","Zoom","Pan","Pixel grid","Done")
    expect_red((528,398,210,210),(544,398,22,30),(560,398,32,32),(575,398,80,100),
               (560,413,80,100),(560,414,22,30))
    capture("pixel-grid")
    assert export(title="PNG  2048×1304") == clean_png
    assert export(title=MIXED_EDITABLE) == clean_svg
    page.mouse.click(544,398)
    expect_red((560,398,210,210),(592,398,32,32))
    click("Undo")
    expect_red((560,398,32,32))
    click("Layers, layer 2","↓","Layers, layer 1")
    expect_red((575,398,32,32))
    click("Layers, layer 1","↑","+90°","Zoom","Pan")
    expect_red((496,398,210,210),(528,413,80,100),(528,398,32,32))
    click("−","−")
    expect_red((508,386,210,210),(516,389,80,100))
    drag(500,300,503,305)
    expect_red((511,391,210,210),(516,394,80,100))
    drag(503,305,500,300)
    click("−")
    expect_red((510,384,210,210),(515,384,32,32))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Box zoom")).to_be_in_viewport()
    expect(button("Grid at 800%+")).to_be_in_viewport()
    capture("grid-compact")
    click("+","Pixel grid","Done")
    expect_red((156,352,210,210),(167,352,32,32))
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Fit")
    print("Passed pixel grid edges, pencil, rotation, threshold, compact view and clean downloads")

    load(SVG+b'<path fill="#EB7740" d="M 0 0 H 1024 V 652 H 0 Z"/></svg>')
    click("Edit","Box","Select all","Fit selection")
    expect(button("Fit")).to_be_enabled()
    capture("fit-vector-edges")
    expect_red((410,562,235,235),(410,590,0,80))
    click("Fit")
    load(SVG+b'<path fill="#EB7740" d="M 100 20 H 480 V 652 H 100 Z"/></svg>')
    click("Edit")
    page.mouse.click(100,76)
    click("Path")
    page.set_viewport_size(dict(width=1024,height=316))
    page.wait_for_function("document.querySelector('canvas').height===316")
    expect(button("2×")).to_be_visible()
    page.keyboard.press("3")
    expect(button("Fit")).to_have_count(0)
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').height===768")
    click("Fit selection")
    expect(button("Fit")).to_be_enabled()
    capture("fit-vector-path")
    expect_red((410,520,235,235),(410,546,0,80))
    click("Fit")
    print("Passed framing full-page selection and path controls")
    # The active layer and the whole drawing have independent bounds.
    load(PAIR)
    before_extent = export()
    click("Layers, layer 1","Zoom","Fit drawing")
    expect_red((200,220,28,28),(745,305,235,235))
    click("Layers, layer 1","Zoom")
    expect(button("Zoom percent")).to_have_value("227.56")
    click("Fit page")
    assert export() == before_extent
    click("Layers, layer 1","+ Layer","Zoom")
    expect(button("Fit layer")).to_be_disabled()
    expect(button("Fit drawing")).to_be_enabled()
    click("Back","Layers, layer 2")
    drag(810,230,910,230)
    expect_red((860,230,31,33))
    click("Layers, layer 2","Zoom","Fit layer")
    expect_red((512,382,31,33))
    click("Layers, layer 2","Zoom")
    field = button("Zoom percent")
    assert float(field.input_value()) > 800
    click("Fit drawing","Layers, layer 2","Zoom")
    assert 115 < float(field.input_value()) < 130
    click("Hide")
    expect(button("Fit layer")).to_be_disabled()
    click("Fit drawing","Layers, layer 2","Zoom")
    expect(field).to_have_value("227.56")
    click("↓","Hide")
    expect(button("Fit drawing")).to_be_disabled()
    click("Show","Fit page")
    expect_red((310,220,235,235),(860,230,253,255))
    click("Layers, layer 1","+ Pixels","Layers, layer 3","Zoom","Fit drawing")
    click("Layers, layer 3","Zoom")
    expect(field).to_have_value("227.56")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ("Fit page","Fit layer","Fit drawing","Fit selection"):
        expect(button(label)).to_be_in_viewport()
    capture("drawing-extent-compact")
    click("Fit page")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    page.mouse.click(860,235)
    click("Layers, layer 3","Zoom","Fit drawing")
    click("Layers, layer 3","Zoom")
    expect(field).to_have_value("100")
    click("Fit page")
    print("Passed drawing and layer framing, hidden, empty, mixed and compact controls")

    # Framing from Nodes or Box must preserve the editing target, not
    # reopen the Layers controls (which would dismiss vector selection).
    load(PAIR)
    before_focus = export()
    page.keyboard.press("3")
    expect(button("2×")).to_be_visible()
    click("Edit")
    page.mouse.click(550,176)
    click("Fit selection")
    expect(button("Path")).to_be_enabled()
    expect_red((740,300,235,235))
    capture("fit-vector-node")
    click("Fit","Box","Select all")
    expect(button("Fit selection")).to_be_enabled()
    page.keyboard.press("3")
    expect(button("Fit")).to_be_enabled()
    expect(button("Align")).to_be_enabled()
    expect_red((220,320,28,28),(754,300,235,235))
    capture("fit-vector-box")
    page.keyboard.press("h")
    click("Previous","Done")
    expect_red((754,300,253,255))
    expect(button("Fit selection")).to_be_enabled()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Fit selection")
    expect(button("Fit")).to_be_enabled()
    capture("fit-vector-compact")
    click("Fit")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Fit selection","Delete selection")
    expect(button("Undo")).to_be_enabled()
    click("Undo")
    assert export() == before_focus
    load(PAIR)
    click("Layers, layer 1","+ Pixels","Pixel brush","Rectangle")
    drag(315,245,405,295)
    expect(button("Invert")).to_be_enabled()
    page.keyboard.press("3")
    expect(button("Fit")).to_be_visible()
    capture("fit-pixel-shortcut")
    expect_red((620,195,235,235))
    click("Fit","Layers, layer 2","Zoom")
    field = button("Zoom percent")
    field.fill("")
    field.press_sequentially("333")
    expect(field).to_have_value("333")
    click("Apply")
    print("Passed node and box framing, selection retention, compact controls, edit, undo and shortcut gates")


    # Navigation shortcuts leave the pencil, history and numeric entry alone.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    pan_contact("touch",[[42,"down",544,398],[42,"up",544,398]])
    expect_red((544,398,210,210))
    page.keyboard.press("=")
    expect_red((577,415,210,210),(544,398,32,32))
    page.keyboard.press("h")
    expect(page.get_by_text("200%",exact=True)).to_be_visible()
    drag(500,300,532,316)
    expect_red((609,431,210,210))
    expect(button("−")).to_be_enabled()
    page.keyboard.press("-")
    expect(page.get_by_text("100%",exact=True)).to_be_visible()
    # At 100% the full page fits and the camera clamps its offset to zero.
    expect_red((544,398,210,210))
    page.keyboard.press("h")
    expect(button("Layers, layer 2")).to_be_visible()
    page.keyboard.press("=")
    expect_red((577,415,210,210))
    page.keyboard.press("1")
    expect_red((544,398,210,210))
    page.mouse.click(528,390)
    expect_red((528,390,210,210))
    click("Undo","Fit")
    expect_red((528,390,32,32),(544,398,210,210))
    click("Layers, layer 2","Zoom")
    field = button("Zoom percent")
    field.fill("")
    field.press_sequentially("1000")
    expect(field).to_have_value("1000")
    click("Apply")
    expect_red((837,547,210,210))
    click("Fit")
    print("Passed navigation keys after touch, pan handoff, edit history and zoom field focus")

    # Preserve exact source pixels at fractional magnification. Touching
    # the displayed cell again must update the same pixel after undo.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    page.mouse.click(544,398)
    expect_red((544,398,210,210))
    click("Layers, layer 2","Zoom")
    button("Zoom percent").fill("125")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    expect_red((552,403,210,210),(551,403,32,32),(553,403,32,32),
               (552,401,32,32),(552,402,210,210),(552,404,32,32))
    click("Undo")
    expect_red((552,403,32,32))
    page.mouse.click(552,403)
    expect_red((552,403,210,210))
    click("Fit")
    expect_red((544,398,210,210),(545,398,32,32),(544,399,32,32))
    print("Passed fractional zoom sampling and one-pixel repaint")

    # Box zoom operates in screen space without changing the active pencil.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    page.mouse.click(640,300)
    expect_red((640,300,210,210))
    before_box = export(title=MIXED_EDITABLE)
    click("Layers, layer 2","Zoom","Pan","Box zoom")
    page.mouse.move(768,360)
    page.mouse.down()
    page.mouse.move(512,240,steps=5)
    expect(button("Done")).to_be_disabled()
    expect_red((528,260,34,45),(500,260,32,32))
    capture("zoom-box")
    page.mouse.up()
    expect(page.get_by_text("400%",exact=True)).to_be_visible()
    expect_red((512,382,210,210),(640,300,32,32))
    click("Box zoom")
    pan_contact("pen",[[79,"down",468,320],[79,"move",520,400],[79,"cancel",0,0]])
    expect(button("Box zoom")).to_be_visible()
    expect_red((512,382,210,210))
    click("Fit","Box zoom")
    pan_contact("touch",[[41,"down",640,300],[41,"up",640,300]])
    expect(page.get_by_text("200%",exact=True)).to_be_visible()
    expect_red((512,382,210,210))
    click("Fit","Box zoom")
    pan_contact("pen",[[58,"down",512,240],[58,"move",768,360],[58,"up",768,360]])
    expect(page.get_by_text("400%",exact=True)).to_be_visible()
    expect_red((512,382,210,210))
    click("Fit","Box zoom")
    pan_contact("touch",[[51,"down",412,382],[51,"move",432,382],[52,"down",592,382],
                         [51,"move",352,382],[52,"move",672,382],[52,"up",672,382],[51,"up",352,382]])
    expect(page.get_by_text("200%",exact=True)).to_be_visible()
    expect_red((768,218,210,210))
    click("Fit","Box zoom")
    page.mouse.move(512,240)
    page.mouse.down()
    page.mouse.move(768,360)
    expect_red((528,260,34,45))
    page.keyboard.press("Escape")
    expect(button("Box zoom")).to_be_visible()
    page.mouse.up()
    expect_red((528,260,32,32),(640,300,210,210))
    click("Box zoom")
    pan_contact("pen",[[34,"down",512,240],[34,"move",768,360]])
    expect_red((528,260,34,45))
    page.set_viewport_size(dict(width=1040,height=768))
    expect(button("Box zoom")).to_be_visible()
    pan_contact("pen",[[34,"up",768,360]])
    expect_red((648,300,210,210),(528,260,32,32))
    page.set_viewport_size(dict(width=1024,height=768))
    expect_red((640,300,210,210))
    click("Done","Layers, layer 2","+90°","Zoom","Pan","Box zoom")
    drag(466,450,722,570)
    expect(page.get_by_text("400%",exact=True)).to_be_visible()
    expect_red((509,383,210,210),(512,382,32,32))
    click("Fit")
    expect(page.get_by_text("100%",exact=True)).to_be_visible()
    click("Done")
    expect(button("Layers, layer 2")).to_be_visible()
    assert export(title=MIXED_EDITABLE) == before_box
    page.mouse.click(632,315)
    expect_red((632,315,210,210))
    click("Undo")
    assert export(title=MIXED_EDITABLE) == before_box
    print("Passed reverse box zoom, tap, pen, cancel, pinch handoff and unchanged artwork")

    # Switch between the last two views without creating drawing history.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",0)
    page.mouse.click(640,300)
    expect_red((640,300,210,210))
    before_view = export(title=MIXED_EDITABLE)
    page.keyboard.press("h")
    expect(button("Previous")).to_be_disabled()
    drag(450,210,600,240)
    expect(button("Previous")).to_be_disabled()
    click("1:1")
    expect(button("Previous")).to_be_enabled()
    page.set_viewport_size(dict(width=512,height=768))
    page.wait_for_function("document.querySelector('canvas').width===512")
    expect(page.get_by_text("100%",exact=True)).to_be_visible()
    click("Previous")
    expect(page.get_by_text("50%",exact=True)).to_be_visible()
    page.set_viewport_size(dict(width=1024,height=768))
    expect_red((640,300,210,210))
    click("Box zoom")
    drag(512,240,768,360)
    expect_red((512,382,210,210))
    click("Previous")
    expect_red((640,300,210,210))
    drag(450,210,600,240)
    click("Previous")
    expect_red((512,382,210,210))
    drag(512,382,608,414)
    expect_red((608,414,210,210))
    click("Previous")
    expect_red((512,382,210,210))
    click("Previous")
    expect_red((608,414,210,210))
    click("Fit")
    expect_red((640,300,210,210))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Previous")).to_be_in_viewport()
    click("Previous")
    expect(page.get_by_text("400%",exact=True)).to_be_visible()
    expect_red((256,380,210,210))
    capture("zoom-previous")
    click("Previous")
    expect(page.get_by_text("31.25%",exact=True)).to_be_visible()
    page.set_viewport_size(dict(width=1024,height=768))
    expect_red((640,300,210,210))
    click("Done","Layers, layer 2")
    nib_value("View angle",0.625)
    nib_value("View angle",0.75)
    click("Zoom","Back")
    nib_value("View angle",0.5)
    click("Zoom","Pan","Previous")
    expect_red((593,510,210,210))
    click("Previous")
    expect_red((640,300,210,210))
    click("Done","Layers, layer 2","+90°","Zoom","Pan")
    expect_red((593,510,210,210))
    click("Previous")
    expect_red((640,300,210,210))
    click("Previous")
    expect_red((593,510,210,210))
    click("Fit","Done")
    assert export(title=MIXED_EDITABLE) == before_view
    click("Undo")
    expect_red((640,300,32,32))
    click("Redo")
    expect_red((640,300,210,210))
    print("Passed previous view after box, blocked pan, drag, rotation, resize and artwork undo")

    # A narrow tip follows the stroke even without pen axes. A right
    # angle turns the long axis at the corner without changing spacing.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(31/255))
    click("Stroke","Tip","Follow")
    nib_value("Tip roundness",0)
    nib_value("Tip angle",0)
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for mode in ("Round","Fixed","Pen tilt","Follow"):
        expect(button(mode)).to_be_in_viewport()
    expect(button("Follow")).to_have_attribute("aria-pressed","true")
    capture("pixel-follow-compact")
    click("Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    def corner_stroke():
        page.mouse.move(200,200)
        page.mouse.down()
        page.mouse.move(200,320)
        page.mouse.move(320,320)
    thin = [(212,200,210,210),(212,260,32,32),(200,260,210,210),
            (260,332,32,32),(330,320,210,210)]
    corner_stroke()
    expect_red(*thin)
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((200,260,32,32),(260,320,32,32))
    corner_stroke()
    page.mouse.up()
    expect_red(*thin)
    click("Stroke","Tip")
    expect(button("Follow")).to_have_attribute("aria-pressed","true")
    nib_value("Tip angle",.5)
    click("Done")
    drag(400,200,400,320)
    broad = [(412,260,210,210),(400,330,32,32)]
    expect_red(*broad)
    capture("pixel-follow-corner")
    click("Undo")
    expect_red(*thin,(412,260,32,32))
    click("Redo")
    reload()
    expect_red(*thin,*broad)
    print("Passed direction-following tip, offset, compact, cancellation, undo and replay")

    # Check both axes on canvas. A mouse has no tilt and stays round in Pen tilt.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(31/255))
    click("Stroke","Tip")
    expect(button("Tip roundness")).to_be_disabled()
    expect(button("Tip angle")).to_be_disabled()
    click("Fixed")
    nib_value("Tip roundness",0)
    nib_value("Tip angle",.5)
    capture("pixel-tip")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("pixel-tip-compact")
    click("Back")
    expect(button("Tip")).to_have_attribute("aria-pressed","true")
    capture("pixel-tip-stroke")
    click("Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    page.mouse.click(228,210)
    expect_red((228,222,210,210),(240,210,32,32))
    click("Stroke","Tip","Pen tilt")
    expect(button("Tip angle")).to_be_disabled()
    click("Done")
    page.mouse.click(314,210)
    expect_red((314,222,210,210),(326,210,210,210))
    def tilted_pen(y,stop="pointerup"):
        page.evaluate("""([y,stop]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x] of [["pointerdown",400],["pointermove",480],[stop,480]]) {
                const end = type === stop;
                const start = type === "pointerdown";
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:76,
                    clientX:x,clientY:y,button:0,buttons:end?0:1,pressure:end?0:1,
                    altitudeAngle:Math.PI/4,azimuthAngle:start?0:Math.PI/2,
                    tiltX:start?45:0,tiltY:start?0:45}));
            }
        }""",[y,stop])
    tilted_pen(290,"pointercancel")
    tilted_pen(350)
    expect_red((400,290,32,32),(388,350,210,210),(400,362,32,32),(480,362,210,210),(492,350,32,32))
    capture("pixel-tip-ink")
    click("Undo")
    expect_red((400,350,32,32))
    click("Redo")
    click("Layers, layer 2","White","Paint mask","Stroke","Tip","Fixed")
    nib_value("Tip roundness",0)
    nib_value("Tip angle",0)
    click("Done")
    page.mouse.click(314,210)
    expect_red((326,210,32,32),(314,222,210,210))
    click("Undo")
    expect_red((326,210,210,210))
    click("Done","Layers, layer 2","Quick Mask","Stroke","Flip X","Done")
    page.mouse.click(200,300)
    expect_red((210,300,32,32),(200,310,141,146),(814,300,32,32),(824,310,141,146))
    click("Cancel")
    expect_red((824,310,32,32))
    print("Passed shaped layer masks and mirrored Quick Mask")
    reload()
    expect_red((228,222,210,210),(240,210,32,32),(388,350,210,210),(480,362,210,210))
    print("Passed fixed tip, mouse fallback, simulated tilt rotation, compact controls, cancel and replay")

    # Check the live result before release so a final input event cannot
    # stand in for stationary frame scheduling.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(31/255))
    click("Stroke","Spray")
    expect(button("Airbrush flow")).to_be_disabled()
    click("Airbrush")
    nib_value("Airbrush flow",24/99)
    nib_value("Airbrush rate",1)
    capture("pixel-air")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("pixel-air-compact")
    click("Back")
    expect(button("Spray")).to_have_attribute("aria-pressed","true")
    capture("pixel-stroke-compact")
    click("Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    page.mouse.move(256,210)
    page.mouse.down()
    expect_red((256,210,196,210))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((256,210,32,32))
    page.mouse.down()
    expect_red((256,210,210,210))
    page.mouse.up()
    click("Undo")
    expect_red((256,210,32,32))
    click("Redo","Pixel brush","Spray","Spray","Motion only")
    expect(button("Airbrush rate")).to_be_disabled()
    click("Done")
    page.mouse.move(256,280)
    page.mouse.down()
    expect_red((256,280,75,79))
    page.wait_for_timeout(200)
    page.mouse.up()
    drag(182,345,360,345)
    expect_red((256,280,75,79),(256,345,185,210))
    click("Layers, layer 2","White","Paint mask","Spray","Spray","Airbrush","Done")
    page.mouse.move(256,210)
    page.mouse.down()
    expect_red((256,210,32,32))
    page.mouse.up()
    click("Done")
    reload()
    expect_red((256,210,32,32),(256,280,75,79),(256,345,185,210))
    click("Undo")
    expect_red((256,210,210,210))
    click("Redo")
    expect_red((256,210,32,32))
    click("Layers, layer 2","Quick Mask","Stroke","Spray","Airbrush","Done")
    page.mouse.move(410,210)
    page.mouse.down()
    expect_red((410,210,32,32))
    page.mouse.up()
    click("Undo")
    expect_red((410,210,141,146))
    click("Cancel")
    expect_red((410,210,32,32))
    print("Passed timed and motion-only spray, masks, compact controls, cancel, undo and replay")

    # Texture lives on the layer grid and stays put across the x=256 tile edge.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(47/255))
    click("Stroke","Texture")
    expect(button("Texture depth")).to_be_disabled()
    click("Grain","Weave","Dots","2 px")
    expect(button("Dots")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("2 px")).to_have_attribute("aria-pressed","true")
    nib_value("Texture depth",.5)
    capture("pixel-texture-compact")
    click("Back")
    expect(button("Texture")).to_have_attribute("aria-pressed","true")
    click("Texture","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    drag(172,222,432,222)
    expect_red((246,222,210,210),(256,222,119,123),(262,222,210,210))
    click("Stroke","Texture")
    nib_value("Texture depth",1)
    click("Done")
    drag(172,286,432,286)
    expect_red((246,286,210,210),(256,286,32,32),(262,286,210,210))
    click("Stroke","Texture","Weave","Done")
    drag(172,350,432,350)
    click("Stroke","Texture","Grain","Done")
    drag(172,414,432,414)
    click("Stroke","Texture")
    capture("pixel-texture")
    click("Dots","Done","Layers, layer 2","White","Paint mask","Stroke","Texture")
    expect(button("Dots")).to_have_attribute("aria-pressed","true")
    click("Done")
    drag(172,222,432,222)
    expect_red((246,222,32,32),(256,222,119,123))
    click("Done")
    reload()
    expect_red((246,222,32,32),(256,222,119,123),(262,286,210,210))
    click("Undo")
    expect_red((246,222,210,210),(256,222,119,123))
    click("Redo")
    expect_red((246,222,32,32),(256,222,119,123))
    print("Passed brush textures, depth, scale, tile phase, compact controls, mask and replay")

    # Open an independent PNG as artwork and paint over it without changing the source.
    import zlib

    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    with page.expect_navigation():
        chooser.value.set_files(dict(name="Before image.svg",mimeType="image/svg+xml",buffer=PAIR))
    before_image = export()

    def png_chunk(tag, data=b""):
        return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data))

    header = struct.pack(">IIBBBBB",1024,652,8,6,0,0,0)
    bg = bytes.fromhex("204080ff")
    stripe = bytes.fromhex("e0204080")
    row = b"\0"+bg*256+stripe*128+bytes(4)*640
    image = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
             +png_chunk(b"IDAT",zlib.compress(row*652))+png_chunk(b"IEND"))

    def place_png(data):
        with page.expect_file_chooser() as chooser:
            click("+ Image")
        chooser.value.set_files(dict(name="Placed.png",mimeType="image/png",buffer=data))

    click("Layers, layer 1")
    capture("image-layer-controls")
    from jpeg_fixtures import srgb_bytes
    profile = png_chunk(b"iCCP",b"Display RGB\0\0"+zlib.compress(srgb_bytes()))
    place_png(image[:33]+profile+image[33:])
    expect(button("Pixel brush")).to_be_enabled()
    expect_red((180,240,32,32),(320,240,228,231),(420,240,235,235))
    # Fractional zoom and tilted views must not expose either vector
    # artwork or the page at the edges of adjacent opaque image tiles.
    def solid_tile_area(x,y,w,h):
        page.wait_for_function("""([x,y,w,h]) => {
            const ctx=document.querySelector("canvas").getContext("2d");
            const data=ctx.getImageData(x,y,w,h).data;
            for (let i=0;i<data.length;i+=4) {
                if (data[i]!==32 || data[i+1]!==64 || data[i+2]!==128) return false;
            }
            return true;
        }""",arg=[x,y,w,h],timeout=5000)

    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    solid_tile_area(4,261,80,118)
    capture("png-fit")
    click("Layers, layer 2")
    slider("View angle",.625)
    click("Layers, layer 2")
    expect(button("Fit")).to_be_visible()
    expect_red((145,186,32,32))
    solid_tile_area(30,257,54,47)
    capture("png-tilted")
    click("Fit")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,32,32),(320,240,228,231),(420,240,235,235))
    # Measure actual 64px source uploads, including preview rollback.
    page.evaluate("""() => {
        const proto=CanvasRenderingContext2D.prototype, original=proto.putImageData;
        window.pixelUploads=0;
        proto.putImageData=function(data,...args) {
            if (data.width===64 && data.height===64) pixelUploads++;
            return original.call(this,data,...args);
        };
        const c=document.querySelector("canvas");
        window.tilePen=(type,x)=>c.dispatchEvent(new PointerEvent(type,
            {pointerType:"pen",pointerId:63,clientX:x,clientY:220,button:0,
             buttons:type==="pointerup"?0:1,pressure:1}));
    }""")
    def uploads():
        return page.evaluate("""async () => {
            await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)));
            const count=pixelUploads;
            pixelUploads=0;
            return count;
        }""")
    uploads()
    click("Red")
    idle_uploads = uploads()
    page.evaluate("tilePen('pointerdown',160)")
    expect_red((160,220,210,210),(320,220,228,231))
    dab_uploads = uploads()
    page.evaluate("tilePen('pointermove',270)")
    expect_red((260,220,210,210),(320,220,228,231))
    drag_uploads = uploads()
    page.evaluate("tilePen('pointercancel',270)")
    expect_red((160,220,32,32),(260,220,228,231),(320,220,228,231))
    cancel_uploads = uploads()
    measured = (idle_uploads,dab_uploads,drag_uploads,cancel_uploads)
    print("Pixel tile uploads for controls, dab, sweep and cancel",measured)
    assert idle_uploads == 0 and dab_uploads == 1 and 2 <= drag_uploads <= 3 and cancel_uploads == 3, measured
    click("Red")
    drag(160,240,460,240)
    expect_red((180,240,210,210),(420,240,210,210))
    reload()
    expect_red((180,240,210,210),(420,240,210,210))
    click("Undo")
    expect_red((180,240,32,32),(420,240,235,235))
    click("Undo")
    assert export() == before_image
    click("Layers, layer 1")
    place_png(image[:-1])
    expect(page.get_by_text("Could not add this image.",exact=False)).to_be_visible()
    page.reload()
    expect(button("Redo")).to_be_enabled()
    click("Redo","Redo")
    expect_red((180,240,210,210),(420,240,210,210))
    click("Layers, layer 2")
    place_png(image)
    expect_red((180,240,32,32),(420,240,210,210))
    click("Layers, layer 3","Lower","Layers, layer 3")
    expect_red((180,240,210,210))
    reload()
    expect_red((180,240,210,210))
    capture("placed-png")
    click("Undo","Undo","Undo","Undo")
    assert export() == before_image
    print("Passed placing two PNG layers, paint, rejection, reorder, undo, redo and reopen")

    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    with page.expect_navigation():
        chooser.value.set_files(dict(name="Bands.png",mimeType="image/png",buffer=image))
    expect(button("Pixel brush")).to_be_enabled()
    expect(button("Undo")).to_be_disabled()
    pixel_svg = export("pixels-only")
    assert not paths(pixel_svg)
    assert len(ET.fromstring(pixel_svg).findall(".//{*}image")) == 1
    expect(button("Undo")).to_be_disabled()
    expect_red((180,240,32,32),(320,240,236,242),(420,240,253,255))
    click("Red")
    drag(160,240,460,240)
    expect_red((180,240,210,210),(320,240,210,210),(420,240,210,210))
    click("Undo")
    expect_red((180,240,32,32),(420,240,253,255))
    click("Redo")
    reload()
    expect_red((180,240,210,210),(320,240,210,210),(420,240,210,210))
    click("Layers, layer 2","↓","Layers, layer 1")
    expect(button("Edit")).to_be_enabled()
    click("Blue")
    drag(140,320,450,320)
    expect_red((180,320,32,32),(420,320,0,100))
    capture("png-open")
    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    chooser.value.set_files(dict(name="Torn.png",mimeType="image/png",buffer=image[:-1]))
    expect(page.get_by_text("Cannot import this image.",exact=False)).to_be_visible()
    expect_red((180,320,32,32),(420,320,0,100))
    page.reload()
    expect(button("Undo")).to_be_enabled()
    expect_red((180,320,32,32),(420,320,0,100))
    click("Undo")
    expect_red((420,320,253,255),(420,240,210,210))
    expect(page.locator("canvas")).to_have_attribute("aria-busy","false")
    click(FILES,"Drawings")
    with page.expect_navigation():
        page.get_by_role("button",name="Before image.svg",exact=True).click()
    expect(button("Edit")).to_be_enabled()
    assert export() == before_image
    click(FILES,"Drawings")
    with page.expect_navigation():
        page.get_by_role("button",name="Bands.png",exact=True).click()
    expect(button("Redo")).to_be_enabled()
    expect_red((420,320,253,255),(420,240,210,210))
    print("Passed PNG open, alpha, pixel and vector edits, replay, torn import and library switching")

    click(FILES,"Drawings")
    with page.expect_navigation():
        page.get_by_role("button",name="Before image.svg",exact=True).click()
    click("Layers, layer 1")
    place_png(image)
    expect(button("Pixel brush")).to_be_enabled()
    click("Layers, layer 2","Lock alpha","Layers, layer 2")
    expect(button("Eraser")).to_be_disabled()
    click("Blue")
    drag(160,240,460,240)
    expect_red((180,240,52,52),(320,240,142,145),(420,240,235,235))
    reload()
    expect(button("Eraser")).to_be_disabled()
    expect_red((180,240,52,52),(320,240,142,145),(420,240,235,235))
    click("Undo","Undo")
    expect(button("Eraser")).to_be_enabled()
    expect_red((180,240,32,32),(320,240,228,231),(420,240,235,235))
    click("Redo","Redo")
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    expect(button("Eraser")).to_be_disabled()
    expect_red((180,240,52,52),(320,240,142,145),(420,240,235,235))
    click("Layers, layer 2")
    expect(button("Unlock alpha")).to_be_enabled()
    capture("alpha-lock")
    click("+ Pixels")
    expect(button("Eraser")).to_be_enabled()
    click("Eraser","Layers, layer 3","↓")
    expect(button("Eraser")).to_be_disabled()
    expect(button("Unlock alpha")).to_be_enabled()
    page.set_viewport_size(dict(width=360,height=700))
    expect(button("Alpha")).to_be_enabled()
    capture("alpha-compact")
    click("Alpha","Layers, layer 2")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect(button("Eraser")).to_be_enabled()
    click("Red")
    drag(160,240,460,240)
    expect_red((180,240,210,210),(320,240,210,210),(420,240,210,210))
    print("Passed alpha lock, transparent and partial coverage, history, replay and copy")

    # Two opaque columns in each group of eight. The hidden
    # green must not contaminate the visible pink in the reduced preview.
    overview_header = struct.pack(">IIBBBBB",1024,1024,8,6,0,0,0)
    overview_clear = bytes.fromhex("00ff0000")
    overview_pink = bytes.fromhex("ec2080ff")
    overview_rows = (b"\0"+(overview_pink*2+overview_clear*6)*128)*2
    overview_grid = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",overview_header)
                     +png_chunk(b"IDAT",zlib.compress(overview_rows*512))+png_chunk(b"IEND"))
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1")
    place_png(overview_grid)
    expect(button("Move layer")).to_be_visible()
    page.evaluate("""() => {
      const proto=CanvasRenderingContext2D.prototype, put=proto.putImageData;
      window.uploads={};
      window.restoreUploads=()=>{proto.putImageData=put;delete window.uploads;delete window.restoreUploads};
      proto.putImageData=function(src,...args) {
        window.uploads[src.width]=(window.uploads[src.width]||0)+1;
        return put.call(this,src,...args);
      };
    }""")
    def overview_zoom(text):
        click("Layers, layer 2","Zoom")
        field = button("Zoom percent")
        field.fill(text)
        expect(field).to_have_value(text)
        page.evaluate("window.uploads={}")
        click("Apply")
        expect(button("Fit")).to_be_visible()
        page.evaluate("new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r())))")
        data = page.evaluate("""() => {
            const ctx=document.querySelector('canvas').getContext('2d');
            const rgba=ctx.getImageData(512,382,1,1).data;
            return [window.uploads,Array.from(rgba)];
        }""")
        return data

    before_overview = export(title=MIXED_EDITABLE)
    for text, side, red in (("25",32,134),("12.5",16,83),("6.25",8,83),
                            ("3.12",4,83),("1",2,83),("100",64,236),("6.25",8,83)):
        uploads, rgba = overview_zoom(text)
        assert set(uploads)=={str(side)} and abs(rgba[0]-red)<=1 and rgba[2:] == [128,255], (text, uploads, rgba)
    page.evaluate("window.restoreUploads()")
    click("Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(40/255))
    page.mouse.click(512,382)
    expect_red((512,382,210,210))
    click("Undo")
    expect_red((512,382,82,84))
    assert export(title=MIXED_EDITABLE) == before_overview

    print("Passed reduced bitmap uploads, transparent stripes, painting and exact undo")

    # Rebuild at a different zoom with the same sample size. The new
    # view must reflect both incremental drawing and effects history.
    def refresh_overview(text, lo, hi):
        click("Layers, layer 2","Zoom")
        button("Zoom percent").fill(text)
        expect(button("Apply")).to_have_count(1)
        expect(button("Paint mask")).to_be_hidden()
        click("Apply")
        expect(button("Fit")).to_be_visible()
        expect_red((512,382,lo,hi))

    click("Redo")
    refresh_overview("5",210,210)
    click("Undo")
    refresh_overview("6.25",82,84)
    click("Layers, layer 2","Effects","Invert RGB")
    expect_red((512,382,28,30))
    click("Cancel")
    expect_red((512,382,82,84))
    click("Layers, layer 2","Effects","Invert RGB","Apply")
    refresh_overview("5",28,30)
    click("Undo")
    refresh_overview("6.25",82,84)
    assert export(title=MIXED_EDITABLE) == before_overview
    print("Passed redraws after brush, effects preview, apply and undo at low zoom")

    click("Move layer")
    drag(512,382,536,382)
    expect_red((490,382,32,32),(512,382,82,84))
    click("Move layer")
    refresh_overview("5",82,84)
    expect_red((496,382,32,32),(519,382,82,84))
    capture("overview-moved")
    click("Undo")
    expect_red((496,382,82,84))
    refresh_overview("6.25",82,84)
    assert export(title=MIXED_EDITABLE) == before_overview
    print("Passed reduced image placement across zoom and undo")

    # Hide two disjoint regions. Rebuild each view at the same reduction
    # level so a stale tile in either region survives long enough to detect.
    click("Layers, layer 2","White","Paint mask")
    nib_value("Brush diameter",math.sqrt(111/255))
    page.mouse.click(500,382)
    expect_red((500,382,32,32),(524,382,82,84))
    click("Done","Layers, layer 2","Zoom")
    expect(button("Apply")).to_have_count(1)
    expect(button("Paint mask")).to_be_hidden()
    expect(button("Quick Mask")).to_be_hidden()
    capture("overview-mask-zoom")
    click("Back")
    expect(button("Quick Mask")).to_be_enabled()
    expect(button("Paint mask")).to_be_enabled()
    click("Layers, layer 2")
    refresh_overview("5",82,84)
    expect_red((502,382,32,32),(522,382,82,84))
    click("Layers, layer 2","Paint mask")
    page.mouse.click(522,382)
    expect_red((502,382,32,32),(522,382,32,32))
    click("Done")
    refresh_overview("6.25",82,84)
    expect_red((500,382,32,32),(524,382,32,32))
    click("Undo")
    refresh_overview("5",82,84)
    expect_red((502,382,32,32),(522,382,82,84))
    click("Redo")
    refresh_overview("6.25",82,84)
    expect_red((500,382,32,32),(524,382,32,32))
    click("Undo","Undo","Undo")
    refresh_overview("5",82,84)
    expect_red((502,382,82,84),(522,382,82,84))
    assert export(title=MIXED_EDITABLE) == before_overview
    print("Passed separate mask strokes, undo and redo across reduced bitmap redraws")

    # Moving a pixel layer should never resample its tiles or its vector backdrop.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    expect(button("Reset")).to_be_disabled()
    original = [(180,240,32,32),(420,240,235,235)]
    shifted = [(180,240,28,28),(420,240,32,32),(510,240,228,231)]
    page.mouse.move(160,240)
    page.mouse.down()
    page.mouse.move(360,195,steps=4)
    expect_red(*shifted)
    capture("move-preview")
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red(*original)
    expect(button("Move layer")).to_have_attribute("aria-pressed","true")
    page.mouse.click(160,240)
    drag(160,240,360,195)
    expect_red(*shifted)
    click("Reset")
    expect_red(*original)
    click("Undo")
    expect_red(*shifted)
    click("Undo")
    expect_red(*original)
    click("Redo")
    reload()
    expect_red(*shifted)
    click("Red")
    drag(360,240,480,240)
    expect_red((390,240,210,210),(180,240,28,28),(390,195,32,32))
    click("Blue","Pixel brush","Sample pixel")
    page.mouse.click(390,240)
    expect(button("Red")).to_have_attribute("aria-pressed","true")
    click("Pixel brush","Eraser")
    drag(420,210,420,268)
    expect_red((420,240,235,235),(390,240,210,210))
    click("Undo")
    expect_red((420,240,210,210))
    reload()
    expect_red((420,240,210,210),(180,240,28,28))
    moved_png = export(title="PNG  2048×1304")
    colors = page.evaluate("""async data => {
        const source=new Image();
        source.src="data:image/png;base64,"+data;
        await source.decode();
        const canvas=document.createElement("canvas");
        canvas.width=source.width;
        canvas.height=source.height;
        const ctx=canvas.getContext("2d");
        ctx.drawImage(source,0,0);
        return [[360,364],[840,364],[840,500],[1020,500],[840,1260]].map(
            ([x,y])=>ctx.getImageData(x,y,1,1).data[0]);
    }""",base64.b64encode(moved_png).decode())
    assert colors[:3]==[28,210,32] and 228<=colors[3]<=231 and colors[4]==0,colors
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    expect_red((420,240,210,210),(180,240,28,28))
    click("Move layer")
    page.set_viewport_size(dict(width=360,height=700))
    expect(button("Reset")).to_be_enabled()
    capture("move-compact")
    click("Center")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((220,285,210,210),(180,240,32,32),(420,240,235,235))
    expect(button("Reset")).to_be_disabled()
    print("Passed moving a pixel layer, cancellation, local tools, undo, replay, PNG, copy and centering")

    # A seed is local to the moved plane. Only connected pixels should change.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Red","Pixel brush","Fill")
    expect(button("Fill threshold")).to_be_visible()
    expect(button("Fill opacity")).to_be_visible()
    page.mouse.click(320,240)
    expect_red((120,240,210,210),(350,240,210,210),(360,240,228,231),(510,240,235,235))
    expect(button("Fill threshold")).to_be_enabled()
    capture("pixel-fill")
    reload()
    expect_red((120,240,210,210),(350,240,210,210),(360,240,228,231))
    click("Undo")
    expect_red((120,240,32,32),(350,240,32,32),(360,240,228,231))
    click("Red","Pixel brush","Fill")

    def cancel_fill(phase):
        # Cancel as soon as the host publishes the requested stage. Avoid
        # racing a fast machine by handling the control in the same frame.
        page.evaluate("""phase => {
            window.stoppedFill=false;
            const observer=new MutationObserver(() => {
                const stop=document.querySelector('[title="Cancel fill"]');
                if (stop && document.body.textContent.includes(phase)) {
                    observer.disconnect();
                    stop.click();
                    window.stoppedFill=true;
                }
            });
            observer.observe(document.body,{childList:true,subtree:true,characterData:true});
        }""",phase)
        page.mouse.click(640,240)
        page.wait_for_function("window.stoppedFill")
        expect(button("Redo")).to_be_enabled()
        expect_red((120,240,32,32),(510,240,235,235),(640,240,253,255))

    cancel_fill("Filling…")
    cancel_fill("Saving fill…")
    click("Redo")
    expect_red((120,240,210,210))
    click("Undo","Layers, layer 2","Lock alpha","Layers, layer 2","Blue","Pixel brush","Fill")
    # A tolerance of 255 connects both kinds of visible pixels. Alpha lock
    # preserves the half-transparent stripe and excludes the clear region.
    nib_value("Fill threshold",1)
    page.mouse.click(180,240)
    expect_red((180,240,52,52),(410,240,141,145),(510,240,235,235))
    click("Undo")
    expect_red((180,240,32,32),(410,240,228,231))
    click("Layers, layer 2","Unlock alpha","Layers, layer 2","Red","Pixel brush","Fill")
    nib_value("Fill threshold",0)
    slider("Fill opacity",.5)
    # Hold the next scheduled frame during filling. Resize between frames,
    # before the edit has finished, even on a fast browser.
    page.evaluate("""() => {
        const frame = window.requestAnimationFrame;
        window.requestAnimationFrame = callback => frame.call(window,time => {
            if (document.querySelector('[title="Cancel fill"]')) {
                window.requestAnimationFrame = frame;
                window.resumeFill = () => requestAnimationFrame(callback);
            } else callback(time);
        });
    }""")
    page.mouse.click(640,240)
    page.wait_for_function("!!window.resumeFill",polling=10)
    page.set_viewport_size(dict(width=360,height=700))
    page.evaluate("window.resumeFill()")
    expect(button("Fill threshold")).to_be_enabled()
    capture("pixel-fill-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    reload()
    expect_red((640,240,230,235))
    print("Passed pixel fill, offset, threshold, locked alpha, opacity, cancellation, redo and replay")

    # A stripe captured on one layer controls a different ink on another.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(7/255))
    drag(196,165,196,265)
    expect_red((196,205,210,210),(204,205,32,32))
    click("Rectangle")
    drag(192,200,208,216)
    click("Stroke","Texture")
    expect(button("Alpha")).to_be_disabled()
    expect(button("Darkness")).to_be_disabled()
    click("Capture")
    expect(button("Alpha")).to_have_attribute("aria-pressed","true")
    expect(page.get_by_text("16 × 16",exact=True)).to_be_visible()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for name in ("Capture","Alpha","Darkness","Texture depth","Done"):
        expect(button(name)).to_be_in_viewport()
    click("Darkness")
    capture("pixel-captured-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done","Deselect","Stroke","Texture","Capture")
    expect(page.get_by_text("Select a plain rectangle inside the pixel layer",exact=True)).to_be_visible()
    expect(button("Darkness")).to_have_attribute("aria-pressed","true")
    click("Solid","Alpha","Done","Layers, layer 2","+ Pixels","Blue","Pixel brush")
    nib_value("Brush diameter",math.sqrt(31/255))
    drag(224,224,370,224)
    expect_red((244,224,52,52),(252,224,32,32),(260,224,52,52))
    click("Stroke","Texture","Darkness","Done")
    drag(224,300,370,300)
    expect_red((244,300,43,45),(252,300,32,32),(260,300,43,45))
    click("Layers, layer 3","White","Paint mask","Stroke","Texture")
    expect(button("Capture")).to_be_disabled()
    expect(button("Darkness")).to_have_attribute("aria-pressed","true")
    click("Alpha","Done")
    drag(224,224,370,224)
    expect_red((244,224,32,32),(244,300,43,45))
    # Undo the mask stroke and the separate creation of the white mask.
    click("Done","Undo","Undo")
    expect_red((244,224,52,52),(244,300,43,45))
    click("Pixel brush","Fill")
    expect(button("Pattern")).to_be_disabled()
    click("Fill","Stroke","Texture","Darkness","Done")
    click("Layers, layer 3","Quick Mask","Stroke","Texture")
    expect(button("Capture")).to_be_disabled()
    expect(button("Darkness")).to_have_attribute("aria-pressed","true")
    click("Done","Cancel")
    reload()
    expect_red((244,224,52,52),(244,300,43,45),(252,300,32,32))
    click("Undo")
    expect_red((244,224,52,52),(244,300,32,32))
    click("Redo")
    expect_red((244,300,43,45))
    click("Pixel brush","Stroke","Texture")
    expect(button("Alpha")).to_be_disabled()
    expect(button("Darkness")).to_be_disabled()
    click("Done")
    print("Passed captured brush alpha and darkness, failure retention, compact controls, cross-layer ink and replay")

    # Use the left half of a captured square as a traveling brush tip.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(7/255))
    drag(196,165,196,265)
    expect_red((196,205,210,210),(204,205,32,32))
    click("Rectangle")
    drag(192,200,208,216)
    click("Stroke","Texture","Capture","Stamp")
    expect(button("Stamp")).to_have_attribute("aria-pressed","true")
    expect(button("Texture depth")).to_be_hidden()
    expect(page.get_by_text("Auto spacing",exact=True)).to_be_visible()
    nib_value("Brush spacing",1)
    click("Darkness","Alpha","Capture")
    expect(button("Stamp")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for name in ("Stamp","Brush spacing","Darkness","Back","Done"):
        expect(button(name)).to_be_in_viewport()
    capture("pixel-stamp-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done","Deselect","Layers, layer 2","+ Pixels","Blue","Pixel brush")
    click("Pencil")
    expect(button("Brush hardness")).to_be_disabled()
    click("Pencil")
    nib_value("Brush diameter",math.sqrt(31/255))
    drag(256,224,384,224)
    def check_stamps(y,lo,hi):
        expect_red(*[(x,y,lo,hi) for x in (241,254,306,369)],
                   *[(x,y,32,32) for x in (239,260,280,331,390)])
    check_stamps(224,52,52)
    click("Stroke","Texture","Darkness","Done")
    drag(256,284,384,284)
    check_stamps(284,43,45)
    capture("pixel-stamp-rows")
    click("Layers, layer 3","White","Paint mask","Stroke","Texture")
    expect(button("Stamp")).to_have_attribute("aria-pressed","true")
    click("Alpha","Done")
    drag(256,224,384,224)
    check_stamps(224,32,32)
    check_stamps(284,43,45)
    click("Done","Undo","Undo")
    check_stamps(224,52,52)
    # At 37.5% the stamp is six screen pixels wide. Returning to 1:1
    # reveals all 16 layer pixels to the left of the input point.
    click("Layers, layer 3","Zoom")
    button("Zoom percent").fill("37.5")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    page.mouse.click(560,382)
    expect_red((557,382,52,52),(563,382,32,32))
    click("Layers, layer 3","Zoom","1:1")
    expect_red((623,382,32,32),(624,382,52,52),(639,382,52,52),(640,382,32,32))
    click("Undo")
    expect_red((632,382,32,32))
    click("Pixel brush","Stroke","Texture","Stamp")
    expect(button("Texture depth")).to_be_enabled()
    click("Stamp","Solid")
    expect(button("Stamp")).to_be_disabled()
    click("Alpha")
    expect(button("Stamp")).to_have_attribute("aria-pressed","false")
    click("Done")
    reload()
    check_stamps(224,52,52)
    check_stamps(284,43,45)
    click("Undo")
    check_stamps(284,32,32)
    click("Redo")
    check_stamps(284,43,45)
    print("Passed sampled tip spacing, resizing, capture modes, masks, compact controls and reload")

    # Freeze a two-color sample. Changing ink and layer must leave both halves intact.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(7/255))
    drag(196,165,196,265)
    click("Blue","Pixel brush")
    drag(204,165,204,265)
    expect_red((196,205,210,210),(204,205,52,52))
    click("Rectangle")
    drag(192,200,208,216)
    click("Stroke","Texture","Capture")
    expect(button("Color")).to_be_hidden()
    click("Stamp","Darkness","Color","Capture")
    expect(button("Color")).to_have_attribute("aria-pressed","true")
    expect(button("Alpha")).to_have_attribute("aria-pressed","false")
    expect(button("Darkness")).to_have_attribute("aria-pressed","false")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for name in ("Capture","Alpha","Darkness","Color","Stamp","Done"):
        expect(button(name)).to_be_in_viewport()
    capture("pixel-stamp-color")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done","Deselect","Layers, layer 2","+ Pixels","Gold","Pixel brush")
    nib_value("Brush diameter",math.sqrt(31/255))
    page.mouse.click(320,224)
    def check_color_tip():
        expect_red((303,224,32,32),(305,224,210,210),(318,224,210,210),
                   (321,224,52,52),(334,224,52,52),(336,224,32,32))
        assert page.evaluate("""() => {
            const ctx = document.querySelector('canvas').getContext('2d');
            return [310,328].map(x => Array.from(ctx.getImageData(x,224,1,1).data));
        }""") == [[210,78,57,255],[52,99,216,255]]
    check_color_tip()
    click("Stroke","Texture","Darkness")
    expect(button("Color")).to_have_attribute("aria-pressed","false")
    click("Done")
    page.mouse.click(400,224)
    expect_red((390,224,147,151),(408,224,153,157))
    click("Undo","Pixel brush","Stroke","Texture","Color","Alpha")
    expect(button("Color")).to_have_attribute("aria-pressed","false")
    click("Done")
    page.mouse.click(400,224)
    expect_red((390,224,230,230),(408,224,230,230))
    click("Undo","Pixel brush","Stroke","Texture","Color","Done","Layers, layer 3","White","Paint mask","Stroke","Texture")
    expect(button("Color")).to_be_hidden()
    expect(button("Alpha")).to_have_attribute("aria-pressed","true")
    click("Done")
    page.mouse.click(320,224)
    expect_red((310,224,32,32),(328,224,32,32))
    click("Done","Undo","Undo")
    check_color_tip()
    click("Layers, layer 3","Quick Mask","Stroke","Texture")
    expect(button("Color")).to_be_hidden()
    expect(button("Alpha")).to_have_attribute("aria-pressed","true")
    click("Done")
    page.mouse.click(400,224)
    expect_red((390,224,32,32),(408,224,32,32),(418,224,141,146))
    click("Cancel")
    reload()
    check_color_tip()
    click("Undo")
    expect_red((310,224,32,32),(328,224,32,32))
    click("Redo")
    check_color_tip()
    print("Passed colored stamp capture, preview controls, mask alpha, undo, redo and reload")


    # Copy a 16px repeat from a stroke, then tile another layer.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(7/255))
    drag(196,165,196,265)
    expect_red((196,205,210,210),(204,205,32,32))
    click("Rectangle")
    drag(192,200,208,216)
    click("Fill")
    expect(button("Pattern")).to_be_disabled()
    click("Capture")
    expect(button("Pattern")).to_have_attribute("aria-pressed","true")
    click("Deselect","Capture")
    expect(page.get_by_text("Select a plain rectangle inside the pixel layer",exact=True)).to_be_visible()
    expect(button("Pattern")).to_have_attribute("aria-pressed","true")
    click("Layers, layer 2","+ Pixels","Blue","Pixel brush","Fill","Pattern")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Capture")).to_be_in_viewport()
    capture("pixel-pattern-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Solid","Gradient","Gradient","Pattern","Rectangle")
    drag(145,172,404,338)
    page.mouse.click(252,224)
    expect_red((244,224,210,210),(252,224,32,32),(260,224,210,210),(420,224,32,32))
    expect(button("Fill threshold")).to_be_enabled()
    capture("pixel-pattern")
    click("Deselect")
    reload()
    expect_red((244,224,210,210),(252,224,32,32),(260,224,210,210))
    click("Undo")
    expect_red((196,205,210,210),(244,224,32,32),(260,224,32,32))
    click("Redo")
    expect_red((260,224,210,210))
    print("Passed pattern capture, refusal, cross-layer repeats, transparent gaps, compact controls and replay")

    # A duplicate keeps the source position and alpha lock but can be
    # painted, hidden, undone and saved independently.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Layers, layer 2","Lock")
    expect(button("Duplicate")).to_be_disabled()
    click("Unlock","Hide")
    expect(button("Duplicate")).to_be_disabled()
    click("Show","Lock alpha")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(page.get_by_text("Pixels 2 · 2/2 · Alpha locked",exact=True)).to_be_visible()
    capture("duplicate-pixels-compact")
    click("Duplicate")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect(button("Layers, layer 3")).to_be_enabled()
    expect_red((180,240,32,32),(310,240,32,32),(410,240,225,228))
    click("Undo")
    expect(button("Layers, layer 2")).to_be_enabled()
    expect_red((410,240,228,231))
    click("Redo","Layers, layer 3")
    expect(button("Unlock alpha")).to_be_enabled()
    click("Layers, layer 3","Red","Pixel brush","Fill")
    page.mouse.click(180,240)
    expect_red((180,240,210,210),(310,240,210,210))
    expect(button("Fill threshold")).to_be_enabled()
    reload()
    expect_red((310,240,210,210))
    click("Layers, layer 3","Hide","Layers, layer 3")
    expect_red((310,240,32,32),(410,240,228,231))
    click("Undo")
    expect_red((310,240,210,210))
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    expect_red((310,240,210,210))
    click("Layers, layer 3","Hide","Layers, layer 3")
    expect_red((310,240,32,32))
    print("Passed independent duplicate layers, alpha lock, placement, undo, replay and copy")

    # A rectangular selection stays in page space on an offset plane.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Red","Pixel brush")
    expect(button("Invert")).to_be_disabled()
    click("Rectangle")
    drag(255,285,155,195)
    expect(button("Invert")).to_be_enabled()
    click("Fill")
    page.mouse.click(180,240)
    expect_red((180,240,210,210),(136,240,32,32),(310,240,32,32))
    expect(button("Fill threshold")).to_be_enabled()
    capture("pixel-selection")
    click("Undo")
    expect_red((180,240,32,32))
    click("Pixel brush","Invert","Fill")
    page.mouse.click(130,240)
    expect_red((180,240,32,32),(136,240,210,210),(310,240,210,210))
    expect(button("Fill threshold")).to_be_enabled()
    click("Undo")
    expect_red((136,240,32,32))
    click("Pixel brush","Ellipse")
    drag(155,190,255,290)
    # Abandon a replacement and keep the previous ellipse.
    click("Rectangle")
    page.mouse.move(130,170)
    page.mouse.down()
    page.mouse.move(350,330)
    page.keyboard.press("Escape")
    page.mouse.up()
    click("Pixel brush")
    drag(110,204,332,204)
    expect_red((166,204,32,32),(200,204,210,210),(277,204,32,32))
    click("Eraser")
    drag(110,250,332,250)
    expect_red((135,250,32,32),(205,250,28,28),(282,250,32,32))
    click("Pixel brush","Pixel brush")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Deselect")).to_be_enabled()
    capture("pixel-selection-compact")
    click("Deselect")
    expect(button("Invert")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    drag(110,310,332,310)
    expect_red((135,310,210,210),(282,310,210,210))
    plain_png = export(title="PNG  2048×1304")
    click("Pixel brush","Rectangle")
    drag(130,180,245,290)
    expect(button("Deselect")).to_be_enabled()
    click("Layers, layer 2","↓","Layers, layer 1")
    expect(button("Edit")).to_be_enabled()
    click("Layers, layer 1","↑","Layers, layer 2","Pixel brush")
    expect(button("Deselect")).to_be_enabled()
    assert export(title="PNG  2048×1304") == plain_png
    # Move a duplicate after selecting. Its local coordinates now differ
    # from the source, but the same page-space stroke must still be clipped.
    click("Layers, layer 2","Duplicate","Move layer")
    drag(160,240,56,240)  # origin moves from +100 to -4
    click("Move layer","Red")
    drag(110,270,256,270)
    expect_red((115,270,32,32),(158,270,210,210),(250,270,32,32))
    click("Undo","Undo","Undo")
    expect(button("Layers, layer 2")).to_be_enabled()
    drag(110,270,286,270)
    expect_red((115,270,32,32),(158,270,210,210),(250,270,32,32))
    click("Undo")
    expect_red((158,270,32,32))
    page.keyboard.press("Escape")
    click("Pixel brush")
    expect(button("Deselect")).to_be_disabled()
    click("Rectangle")
    drag(130,180,245,290)
    expect(button("Deselect")).to_be_enabled()
    reload()
    click("Pixel brush")
    expect(button("Deselect")).to_be_disabled()
    expect_red((166,204,32,32),(200,204,210,210),(205,250,28,28),(282,310,210,210))
    print("Passed pixel rectangle, inverse fill, ellipse, cancellation, brush, eraser and replay")

    def gradient_contact(device,points):
        page.evaluate("""([device,points]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,y] of points)
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:device,pointerId:75,
                    clientX:x,clientY:y,button:0,buttons:type==="pointerup"||type==="pointercancel"?0:1,pressure:.5}));
        }""",[device,points])

    # Map the same gradient by brightness instead of canvas position.
    load(PAIR)
    bands = b"\0"+b"".join(bytes((c,c,c,255))*256 for c in (0,128,255,64))
    tones = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
             +png_chunk(b"IDAT",zlib.compress(bands*652))+png_chunk(b"IEND"))
    click("Layers, layer 1")
    place_png(tones)
    click("Pixel brush","Fill","Gradient","Blue","Set end","Stops","Gold","Add stop","Done","Red","Map")
    mapped = [(170,240,210,210),(380,240,228,230),(625,240,52,52)]
    original = [(170,240,0,0),(380,240,128,128),(625,240,255,255)]
    expect_red(*mapped)
    expect(button("Apply")).to_be_enabled()
    click("Original")
    expect(button("Apply")).to_be_disabled()
    expect_red(*original)
    click("Split")
    expect_red(original[0],original[1],mapped[2])
    click("Reverse")
    expect_red(original[0],original[1],(625,240,210,210))
    click("Reverse","Split")
    expect_red(*mapped)
    capture("gradient-map")
    click("Reverse")
    expect_red((170,240,52,52),(625,240,210,210))
    nib_value("Map strength",0.5)
    expect_red((170,240,26,26),(625,240,232,233))
    click("Reverse")
    nib_value("Map strength",1)
    click("Fade")
    expect_red((170,240,210,210),(625,240,255,255))
    click("Fade","HSV","Linear RGB")
    nib_value("Gradient midpoint",0.25)
    click("Center","Linear RGB")
    expect_red(*mapped)
    expect(button("Apply")).to_be_enabled()
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ("Reverse","Map strength","Linear RGB","HSV","Apply","Cancel",
                  "Original","Split","Split position"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        rect = button(label).bounding_box()
        assert min(rect["width"],rect["height"]) >= 44
    click("Split")
    expect_red((40,300,0,0),(120,300,128,128),(200,300,52,52))
    capture("gradient-map-compact")
    for label in ("Turn","Swap"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        rect = button(label).bounding_box()
        assert min(rect["width"],rect["height"]) >= 44
    click("Swap")
    expect_red((40,300,210,210),(200,300,255,255))
    click("Turn")
    expect_red((40,240,210,210),(40,350,0,0))
    capture("gradient-map-turned")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red(*original)
    click("Map","Apply")
    expect(button("Map")).to_be_enabled()
    reload()
    expect_red(*mapped)
    click("Undo")
    expect_red(*original)
    click("Redo")
    expect_red(*mapped)
    click("Undo","Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Fill","Gradient","Blue","Set end","Red","Map","Apply")
    expect(button("Map")).to_be_enabled()
    expect_red((170,240,210,210),(242,240,0,0),(380,240,128,128))
    reload()
    expect_red((170,240,210,210),(242,240,0,0),(380,240,128,128))
    print("Passed gradient map, stops, strength, cancellation, selection, compact controls and recovery")

    # Build a four-color fill. Sample away from the guide over an
    # opaque blue background to check both color and relative opacity.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Fill","Gradient","Blue","Set end","Stops")
    expect(button("Add stop")).to_be_enabled()
    expect(button("Delete")).to_be_disabled()
    click("Gold","Add stop","Jade","Set color")
    nib_value("Stop position",0.25)
    nib_value("Stop opacity",0.5)
    click("Gold","Add stop")
    nib_value("Stop position",0.75)
    click("Add stop","Delete","Prev")
    expect(button("Prev")).to_be_disabled()
    assert float(button("Stop opacity").input_value()) == 0.5
    page.set_viewport_size(dict(width=320,height=640))
    for option in ("Done","Add stop","Set color","Delete","Prev","Next","Stop position","Stop opacity"):
        expect(button(option)).to_be_in_viewport()
    capture("pixel-stops-compact")
    click("Next")
    expect(button("Next")).to_be_disabled()
    assert float(button("Stop position").input_value()) == 0.75
    assert float(button("Stop opacity").input_value()) == 1
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Done","Red")
    drag(160,240,260,240)
    expect(button("Apply")).to_be_enabled()
    stops = [(185,222,23,31),(235,222,224,232)]
    expect_red(*stops)
    capture("pixel-stops-preview")
    click("Reverse")
    expect_red((185,222,224,232),(235,222,23,31))
    click("Fade")
    expect_red((185,222,73,80),(235,222,162,170))
    click("Fade","Reverse")
    expect_red(*stops)
    # Changing a dot moves the guide immediately. Only a valid release
    # repaints the layer, with the same ordering as the stop editor.
    gradient_contact("pen",[("pointerdown",185,240),("pointermove",200,250)])
    expect(button("Apply")).to_be_disabled()
    expect(button("Reverse")).to_be_disabled()
    expect(button("Stop 1 · 40%")).to_be_visible()
    expect_red(*stops)
    capture("pixel-stop-drag")
    gradient_contact("pen",[("pointercancel",200,250)])
    expect(button("Apply")).to_be_enabled()
    expect_red(*stops)
    gradient_contact("touch",[("pointerdown",185,240),("pointermove",200,250),("pointerup",200,250)])
    expect(button("Apply")).to_be_enabled()
    expect_red((200,222,23,31),(235,222,224,232))
    click("Reverse")
    expect_red((185,222,224,232),(220,222,23,31))
    drag(185,240,200,240)
    expect(button("Apply")).to_be_enabled()
    expect_red((200,222,221,232),(220,222,23,31))
    click("Reverse")
    stops = [(200,222,23,33),(220,222,221,232)]
    expect_red(*stops)
    click("Apply")
    expect_red(*stops)
    click("Undo")
    expect_red((200,222,32,32),(220,222,32,32))
    click("Redo")
    reload()
    expect_red(*stops)
    print("Passed gradient stop editing, pen cancel, touch, opacity, reverse, fade, compact, undo and reload")

    # Follow both hue arcs on the same drag and preserve the selected
    # colors when swapping the stops. Sample off the on-canvas handle.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Fill","Gradient","Blue","Set end","Red")
    drag(160,240,260,240)
    expect(button("Apply")).to_be_enabled()
    click("Linear RGB","HSV")
    expect(button("Linear RGB")).to_have_attribute("aria-pressed","false")
    expect(button("HSV CCW")).to_have_attribute("aria-pressed","true")
    def expect_hues(*samples):
        page.wait_for_function("""samples => {
            const ctx = document.querySelector("canvas").getContext("2d");
            return samples.every(([x,...rgb]) => {
                const p = ctx.getImageData(x,222,1,1).data;
                return rgb.every((v,i) => Math.abs(v-p[i]) <= 6);
            });
        }""",arg=samples)
    expect_hues((185,206,212,56),(210,66,213,55),(235,53,214,185))
    click("Reverse")
    expect(button("HSV CW")).to_have_attribute("aria-pressed","true")
    expect_hues((185,53,214,185),(210,66,213,55),(235,206,212,56))
    click("Reverse","HSV CCW")
    purple = [(185,212,56,129),(210,201,55,213),(235,105,53,214)]
    expect_hues(*purple)
    click("HSV CW")
    expect(button("HSV")).to_have_attribute("aria-pressed","false")
    expect_red((210,222,128,133))
    click("HSV","Linear RGB")
    expect_red((210,222,154,160))
    click("HSV","HSV CCW","Fade")
    expect_red((210,222,118,123))
    click("Fade")
    expect_hues(*purple)
    page.set_viewport_size(dict(width=320,height=640))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("HSV CW","HSV")
    for option in ("Cancel","Linear RGB","HSV CCW","Apply"):
        expect(button(option)).to_be_in_viewport()
    capture("pixel-gradient-hsv-compact")
    click("HSV CCW")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_hues(*purple)
    expect(button("Apply")).to_be_enabled()
    capture("pixel-gradient-hsv")
    click("Apply")
    expect_hues(*purple)
    click("Undo")
    expect_red((210,222,32,32))
    click("Redo")
    reload()
    expect_hues(*purple)
    click("Red","Pixel brush","Fill","Gradient","Set end")
    drag(160,240,260,240)
    click("HSV")
    expect_hues((210,57,189,210))
    capture("pixel-gradient-rainbow")
    click("Cancel")
    expect_hues(*purple)
    print("Passed directional HSV, reverse, fade, compact, undo, reload and rainbow cancellation")

    # Keep the same axis while changing the transition for this paint.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Fill","Gradient","Blue","Set end","Red")
    drag(160,240,260,240)
    expect(button("Apply")).to_be_enabled()
    nib_value("Gradient midpoint",0.25)
    click("Straight")
    expect_red((210,222,95,101))
    click("Curved","Center")
    expect_red((185,222,183,189),(235,222,72,77))
    click("Sine")
    expect_red((210,222,70,75))
    click("Fast start")
    expect_red((210,222,186,191))
    page.set_viewport_size(dict(width=320,height=640))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for option in ("Slow start","Center","Gradient midpoint","Linear RGB","Apply","Cancel"):
        expect(button(option)).to_be_in_viewport()
    expect(button("Apply")).to_be_enabled()
    capture("pixel-gradient-transition-compact")
    click("Slow start","Linear RGB")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect(button("Step")).to_be_enabled()
    expect_red((205,222,210,210),(215,222,52,52))
    click("Step")
    expect_red((210,222,154,160))
    click("Straight","Curved","Sine","Fast start","Slow start","Extend","Repeat")
    nib_value("Gradient midpoint",0.75)
    bands = [(160,222,210,210),(230,222,210,210),(240,222,52,52),
             (280,222,52,52),(290,222,210,210)]
    expect_red(*bands)
    expect(button("Apply")).to_be_enabled()
    capture("pixel-gradient-step")
    click("Apply")
    expect_red(*bands)
    click("Undo")
    expect_red((160,222,32,32),(240,222,32,32))
    click("Redo")
    reload()
    expect_red(*bands)
    print("Passed pixel gradient transitions, hard reflected edges, compact, undo and reload")

    # A gradient uses the drag in layer space and the mask in page space.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Red","Pixel brush","Rectangle")
    drag(130,180,340,340)
    click("Fill","Gradient")
    expect(button("Fade")).to_have_attribute("aria-pressed","true")
    page.mouse.move(160,240)
    page.mouse.down()
    page.mouse.move(260,240)
    page.keyboard.press("Escape")
    page.mouse.up()
    expect(button("Apply")).to_have_count(0)
    expect_red((160,222,32,32))
    drag(160,240,260,240)
    expect(button("Apply")).to_be_enabled()
    expect_red((120,222,32,32),(140,222,210,210),(210,222,118,123),(300,222,32,32))
    click("Reverse")
    expect(button("Apply")).to_be_enabled()
    expect_red((140,222,32,32),(300,222,210,210))
    click("Reverse","Cancel")
    expect_red((140,222,32,32),(300,222,32,32))
    # Store blue at the end and choose red as the starting swatch.
    click("Blue","Set end","Red")
    expect(button("Fade")).to_have_attribute("aria-pressed","false")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    cycle = ("Linear","Radial","Bilinear","Square","Cone","Sweep")
    for shape in cycle:
        expect(button(shape)).to_be_in_viewport()
        if shape == "Bilinear":
            capture("pixel-bilinear-compact")
        click(shape)
    expect(button("Linear")).to_be_enabled()
    capture("pixel-gradient-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    drag(160,240,260,240)
    expect(button("Apply")).to_be_enabled()
    expect_red((140,222,210,210),(210,222,128,133),(300,222,52,52))
    expect(button("Center")).to_be_disabled()
    expect(button("Linear RGB")).to_have_attribute("aria-pressed","false")
    nib_value("Gradient midpoint",0.25)
    expect_red((185,222,127,133),(210,222,102,108))
    click("Reverse")
    expect_red((185,222,129,135),(210,222,154,160))
    click("Reverse","Center")
    expect_red((210,222,128,133))
    click("Linear RGB")
    expect(button("Linear RGB")).to_have_attribute("aria-pressed","true")
    expect_red((210,222,154,160))
    page.set_viewport_size(dict(width=320,height=640))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for option in ("Gradient midpoint","Center","Linear RGB","Apply"):
        expect(button(option)).to_be_in_viewport()
    nib_value("Gradient midpoint",0.75)
    capture("pixel-gradient-midpoint-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((210,222,173,179),(235,222,154,160))
    capture("pixel-gradient-midpoint")
    click("Center","Linear RGB")
    expect_red((210,222,128,133))
    # Grab just to the right of the end. Keep the old preview until release.
    page.mouse.move(270,240)
    page.mouse.down()
    page.mouse.move(320,240)
    expect(button("Apply")).to_be_disabled()
    expect(button("Linear")).to_be_disabled()
    expect(button("Gradient midpoint")).to_be_disabled()
    expect(button("Straight")).to_be_disabled()
    expect(button("HSV")).to_be_disabled()
    expect(button("Linear RGB")).to_be_disabled()
    expect_red((210,222,128,133),(300,222,52,52))
    page.mouse.up()
    expect(button("Apply")).to_be_enabled()
    expect_red((210,222,154,160),(300,222,59,65))
    # A cancelled pen stroke must restore both handles, even after moving one.
    gradient_contact("pen",[("pointerdown",160,240),("pointermove",230,240)])
    expect(button("Apply")).to_be_disabled()
    gradient_contact("pen",[("pointercancel",230,240)])
    expect(button("Apply")).to_be_enabled()
    gradient_contact("touch",[("pointerdown",210,240),("pointermove",230,240),("pointerup",230,240)])
    expect(button("Apply")).to_be_enabled()
    expect_red((210,222,175,181),(300,222,81,86))
    # Drag away from the line to replace the axis. Move it back with the pen.
    drag(160,320,260,320)
    expect(button("Apply")).to_be_enabled()
    expect_red((210,222,128,133),(300,222,52,52))
    gradient_contact("pen",[("pointerdown",210,320),("pointermove",210,240),("pointerup",210,240)])
    expect(button("Apply")).to_be_enabled()
    click("Linear")
    expect(button("Radial")).to_be_enabled()
    expect(button("Apply")).to_be_enabled()
    expect_red((160,290,128,133),(160,315,88,93))
    click("Radial")
    expect(button("Bilinear")).to_be_enabled()
    expect_red((140,222,176,182),(210,290,128,133),(300,222,52,52))
    click("Bilinear")
    expect(button("Square")).to_be_enabled()
    expect_red((210,290,128,133),(160,315,88,93))
    click("Square")
    expect(button("Cone")).to_be_enabled()
    expect_red((210,190,168,173),(210,290,168,173),(160,315,128,133))
    click("Cone")
    expect(button("Sweep")).to_be_enabled()
    sweep = [(210,190,188,193),(210,290,69,75),(160,315,89,95)]
    expect_red(*sweep)
    click("Sweep")
    expect(button("Linear")).to_be_enabled()
    expect_red((140,222,210,210),(210,222,128,133),(300,222,52,52))
    click(*cycle[:-1])
    expect_red(*sweep)
    capture("pixel-gradient-sweep")
    click("Reverse")
    expect_red((210,190,69,75),(210,290,188,193))
    click("Reverse")
    expect_red(*sweep)
    nib_value("Gradient midpoint",0.25)
    click("Linear RGB")
    sweep = [(210,190,181,188),(210,290,79,86),(160,315,100,106)]
    expect_red(*sweep)
    click("Apply")
    expect_red(*sweep)
    click("Undo")
    expect_red((210,290,32,32))
    click("Redo")
    reload()
    expect_red(*sweep)
    click("Undo")
    expect_red((210,290,32,32))
    click("Red","Pixel brush","Rectangle")
    drag(130,180,340,340)
    click("Fill","Gradient","Blue","Set end","Red")
    drag(160,240,260,240)
    expect(button("Apply")).to_be_enabled()
    click("Extend")
    expect(button("Apply")).to_be_enabled()
    expect_red((285,222,167,173),(140,222,80,86))
    click("Repeat")
    expect(button("Apply")).to_be_enabled()
    reflected = [(120,222,32,32),(140,222,176,182),(210,222,128,133),(285,222,89,96)]
    expect_red(*reflected)
    capture("pixel-gradient-preview")
    click("Apply")
    expect(button("Gradient")).to_be_enabled()
    expect_red(*reflected)
    click("Undo")
    expect_red((140,222,32,32),(285,222,32,32))
    click("Redo")
    reload()
    expect_red(*reflected)
    click("Layers, layer 2","Lock alpha","Layers, layer 2","Red","Pixel brush","Fill","Gradient")
    drag(600,240,300,240)
    expect(button("Apply")).to_be_enabled()
    expect_red((140,222,176,182),(340,222,54,58),(500,222,235,235),(600,222,255,255))
    click("Cancel")
    expect_red(*reflected)
    print("Passed gradient handles, touch, pen, fade, stops, six shapes, midpoint, linear RGB, reverse, repeats, offset, alpha lock, clip, cancel, undo and replay")

    # Two islands of identical blue, a slightly lighter third and a wall.
    # By color can cross the wall. A contiguous selection cannot.
    load(PAIR)
    similar = bytes.fromhex("244080ff")
    wall = bytes.fromhex("504080ff")
    islands = b"\0"+bg*192+wall*64+bg*192+similar*576
    sample_art = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
                  +png_chunk(b"IDAT",zlib.compress(islands*652))+png_chunk(b"IEND"))
    click("Layers, layer 1")
    place_png(sample_art)
    click("Red","Pixel brush","By color")
    nib_value("Selection threshold",0)
    page.mouse.click(140,240)
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    expect_red((140,240,32,32),(220,240,165,170),(320,240,32,32),(520,240,143,149))
    capture("selection-by-color")
    click("By color","Contiguous","Replace")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    capture("select-color-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    # Drag across the wall. The released point determines which island wins.
    drag(320,240,140,240)
    expect_red((140,240,32,32),(320,240,141,146))
    click("By color","Add")
    nib_value("Selection threshold",4/255)
    page.mouse.click(320,240)
    expect_red((140,240,32,32),(220,240,165,170),(320,240,32,32),(520,240,36,36))
    click("By color","Contiguous","Subtract")
    page.mouse.click(140,240)
    expect_red((140,240,141,146),(320,240,32,32),(520,240,36,36))
    click("By color","Replace")
    page.mouse.move(140,240)
    page.mouse.down()
    page.keyboard.press("Escape")
    page.mouse.up()
    click("Cancel")
    expect_red((140,240,141,146),(320,240,32,32))
    click("By color","Replace")
    page.evaluate("""() => {
        const frame = window.requestAnimationFrame;
        window.requestAnimationFrame = callback => frame.call(window,time => {
            if (document.querySelector('[title="Cancel search"]')) {
                window.requestAnimationFrame = frame;
                window.resumeSearch = () => requestAnimationFrame(callback);
            } else callback(time);
        });
    }""")
    page.mouse.click(140,240)
    page.wait_for_function("!!window.resumeSearch",polling=10)
    click("Cancel search")
    page.evaluate("window.resumeSearch()")
    page.keyboard.press("Escape")
    expect_red((140,240,141,146),(320,240,32,32))
    click("Mask","Pixel brush")
    drag(110,240,570,240)
    painted = [(140,240,32,32),(220,240,80,80),(320,240,210,210),(520,240,210,210)]
    expect_red(*painted)
    # Repainting a sampled color must not make the selection disappear.
    click("Pixel brush","Adjust","Invert RGB")
    expect_red((140,240,32,32),(320,240,45,45),(520,240,45,45))
    click("Cancel","Undo")
    expect_red((320,240,32,32),(520,240,36,36))
    click("Redo")
    reload()
    expect_red(*painted)
    print("Passed color and contiguous selection, tolerance, cancel, compact controls, clipping and replay")

    # A layer's alpha is independent of its display opacity and the color
    # threshold. Hide the source and apply the selection to a solid underlay.
    load(PAIR)
    solid = (image[:33]+png_chunk(b"IDAT",zlib.compress((b"\0"+bg*1024)*652))
             +png_chunk(b"IEND"))
    click("Layers, layer 1")
    place_png(solid)
    click("Layers, layer 2")
    place_png(image)
    click("Layers, layer 3","Adjust opacity")
    slider("Layer opacity",0.5)
    click("Apply","Layers, layer 3")
    expect_red((320,240,78,83))
    click("Pixel brush","By color")
    nib_value("Selection threshold",1)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    capture("select-alpha-compact")
    click("Select alpha")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    capture("select-alpha-mask")
    click("Mask","Pixel brush","Layers, layer 3","Hide","↓","Layers, layer 2")
    expect_red((140,240,32,32),(320,240,32,32),(520,240,32,32))
    click("Pixel brush","Adjust","Invert RGB")
    weighted = [(140,240,223,223),(320,240,128,128),(520,240,32,32)]
    expect_red(*weighted)
    capture("select-alpha-underlay")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red(*weighted)
    click("Undo")
    expect_red((140,240,32,32),(320,240,32,32),(520,240,32,32))
    click("Redo")
    expect_red(*weighted)
    print("Passed layer alpha selection, fractional cross-layer edit, compact controls and replay")

    # Layer masks affect the whole image independently of the selection.
    # The vector layer below is green (red=28) and the source blue (red=32).
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2")
    expect(button("From selection")).to_be_disabled()
    click("Black")
    expect_red((175,240,28,28),(320,240,235,235))
    click("Discard","White")
    expect_red((175,240,32,32),(320,240,228,231))
    click("Discard","Layers, layer 2","Pixel brush","Ellipse")
    drag(60,150,960,460)
    nib_value("Feather radius",1)
    click("Layers, layer 2")

    def cancel_mask(action, label="Cancel mask"):
        page.evaluate("""label => {
            delete window.resumeMask;
            const frame = window.requestAnimationFrame;
            window.requestAnimationFrame = callback => frame.call(window,time => {
                if (document.querySelector('[title="'+label+'"]')) {
                    window.requestAnimationFrame = frame;
                    window.resumeMask = () => requestAnimationFrame(callback);
                } else callback(time);
            });
        }""",label)
        click(action)
        page.wait_for_function("!!window.resumeMask",polling=10)
        click(label)
        page.evaluate("window.resumeMask()")

    cancel_mask("Save selection","Cancel save")
    expect(button("Recall")).to_be_disabled()
    cancel_mask("From selection")
    expect(button("From selection")).to_be_enabled()
    expect_red((175,240,32,32),(320,240,228,231))
    click("Layers, layer 2","Pixel brush","Deselect","Rectangle")
    drag(132,180,218,316)
    nib_value("Feather radius",0.25)
    click("Layers, layer 2","From selection")
    masked = [(80,240,253,255),(175,240,32,32),(240,240,28,28),(320,240,235,235)]
    unmasked = [(80,240,32,32),(175,240,32,32),(240,240,32,32),(320,240,228,231)]
    expect_red(*masked)
    click("Lock")
    for command in ("Disable","Replace","Invert","Apply","Discard","Paint mask"):
        expect(button(command)).to_be_disabled()
    click("Unlock")
    expect(page.get_by_text("Layer mask",exact=True)).to_be_visible()
    expect(page.get_by_text("Pixels 2 · 2/2",exact=True)).to_be_visible()
    capture("layer-mask")
    click("Lock alpha")
    expect(button("Apply")).to_be_disabled()
    expect(button("Paint mask")).to_be_enabled()
    click("Unlock alpha","Disable")
    expect(button("Apply")).to_be_disabled()
    expect(button("Paint mask")).to_be_disabled()
    expect_red(*unmasked)
    click("Invert")
    expect_red(*unmasked)
    click("Enable")
    inverted = [(80,240,32,32),(175,240,28,28),(240,240,32,32)]
    expect_red(*inverted)
    reload()
    expect_red(*inverted)
    click("Layers, layer 2","Invert")
    expect_red(*masked)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    capture("layer-mask-compact")
    click("Disable","Enable","Invert","Invert","Apply")
    expect(button("White")).to_be_enabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red(*masked)
    click("Layers, layer 2","Move layer")
    expect(button("Scale")).to_be_visible()
    click("Move layer")
    reload()
    expect_red(*masked)
    click("Undo","Layers, layer 2")
    expect(button("Apply")).to_be_enabled()
    click("Disable")
    expect_red(*unmasked)
    click("Enable")
    expect_red(*masked)
    # Reopening clears the working selection. Recover it from the mask.
    click("To selection","Mask","Invert","Layers, layer 2","Replace")
    expect_red((80,240,32,32),(175,240,28,28),(240,240,32,32))
    click("Undo")
    expect_red(*masked)
    reload()
    expect_red(*masked)
    click("Redo")
    expect_red((80,240,32,32),(175,240,28,28),(240,240,32,32))
    click("Undo")
    expect_red(*masked)
    saved_mask = export("layer-mask-editable",MIXED_EDITABLE)
    load(saved_mask,"Pixels · Layer 2")
    expect_red(*masked)
    assert export(title=MIXED_EDITABLE) == saved_mask
    click("Move layer")
    expect(button("Scale")).to_be_enabled()
    click("Scale")
    expect(button("Apply transform")).to_be_enabled()
    scaled_mask = [(175,240,28,28),(296,311,235,235),(343,311,32,32),(380,311,235,235)]
    expect_red(*scaled_mask)
    click("Apply transform")
    reload()
    expect_red(*scaled_mask)
    click("Undo","Move layer","Trim")
    expect(button("Apply transform")).to_be_enabled()
    expect_red(*masked)
    click("Apply transform","Center")
    expect_red((175,240,28,28),(512,382,32,32),(610,382,253,255))
    reload()
    expect_red((175,240,28,28),(512,382,32,32),(610,382,253,255))
    click("Undo","Undo","Move layer")
    expect_red(*masked)
    click("Flip X")
    expect(button("Apply transform")).to_be_enabled()
    flipped = [(175,240,28,28),(848,240,32,32),(944,240,253,255)]
    expect_red(*flipped)
    capture("layer-mask-flip")
    click("Cancel transform")
    expect_red(*masked)
    click("Rotate right")
    expect(button("Apply transform")).to_be_enabled()
    expect_red((650,68,32,32),(500,68,253,255),(650,145,253,255))
    click("Cancel transform","Move layer","Layers, layer 2","Disable","Layers, layer 2")
    click("Move layer","Flip X","Apply transform","Move layer")
    expect_red((848,240,32,32),(944,240,32,32))
    reload()
    click("Layers, layer 2","Enable","Layers, layer 2")
    expect_red(*flipped)
    turned_mask = export("layer-mask-flipped",MIXED_EDITABLE)
    reload()
    expect_red(*flipped)
    click("Undo","Undo","Undo")
    expect_red(*masked)
    load(turned_mask,"Pixels · Layer 2")
    expect_red(*flipped)
    assert export(title=MIXED_EDITABLE) == turned_mask
    load(saved_mask,"Pixels · Layer 2")
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer")
    expect_red((175,240,28,28),(242,240,31,32),(275,240,32,32))
    click("Layers, layer 2","To selection")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    click("Mask","Layers, layer 2","Discard","Layers, layer 2","Red")
    drag(150,240,350,240)
    expect_red((175,240,32,32),(232,240,100,150),(275,240,210,210),(340,240,32,32))
    reload()
    expect_red((175,240,32,32),(232,240,100,150),(275,240,210,210),(340,240,32,32))
    click("Undo","Undo","Undo")
    expect_red(*masked)
    # More than one frame of occupied tiles even on a fast host.
    load(PAIR)
    click("Layers, layer 1")
    full = (image[:33]+png_chunk(b"IDAT",zlib.compress((b"\0"+bg*1024)*652))+png_chunk(b"IEND"))
    place_png(full)
    click("Layers, layer 2","Black")
    cancel_mask("Apply")
    expect(button("Apply")).to_be_enabled()
    click("Discard")
    expect_red((175,240,32,32),(920,240,32,32))
    # Painting a mask never changes the source. Check the in-flight preview,
    # a cancelled stroke and fractional reveal after undo and recovery.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","White","Paint mask")
    expect(button("Hide")).to_have_attribute("aria-pressed","true")
    nib_value("Brush diameter",(48/255)**0.5)
    page.mouse.move(80,240)
    page.mouse.down()
    expect_red((80,240,253,255),(175,240,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red(*unmasked)
    page.mouse.click(80,240)
    expect_red((80,240,253,255),(175,240,32,32))
    click("Undo")
    expect_red(*unmasked)
    click("Redo","Reveal")
    nib_value("Mask opacity",0.5)
    expect(button("Reveal")).to_have_attribute("aria-pressed","true")
    expect(page.get_by_text("Opacity 50%",exact=True)).to_be_visible()
    capture("layer-mask-brush")
    page.mouse.click(80,240)
    painted = [(80,240,141,146),(175,240,32,32)]
    expect_red(*painted)
    click("Done")
    reload()
    expect_red(*painted)
    click("Layers, layer 2","Disable")
    expect_red(*unmasked)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Enable","Paint")
    expect(button("Hide")).to_have_attribute("aria-pressed","true")
    click("Pencil")
    expect(button("Brush hardness")).to_be_disabled()
    capture("layer-mask-brush-compact")
    click("Pencil")
    click("Reveal","Hide","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red(*painted)
    saved_brush = export("layer-mask-brush-editable",MIXED_EDITABLE)
    load(saved_brush,"Pixels · Layer 2")
    expect_red(*painted)
    assert export(title=MIXED_EDITABLE) == saved_brush
    # Two rapid taps should each publish their own undo step.
    click("Layers, layer 2","Paint mask")
    nib_value("Mask opacity",0.5)
    page.mouse.dblclick(80,240)
    expect_red((80,240,223,229))
    click("Undo")
    expect_red((80,240,197,203))
    click("Undo")
    expect_red(*painted)
    click("Done","Pixel brush","Rectangle")
    drag(132,180,218,316)
    click("Layers, layer 2","Paint mask")
    nib_value("Mask opacity",1)
    drag(80,240,175,240)
    expect_red((80,240,141,146),(175,240,28,28))
    click("Done","Layers, layer 2","Disable")
    expect_red(*unmasked)
    print("Passed layer masks, inversion, application, cancellation, replay, SVG, move and selection")

    # Quick Mask edits page coverage, even when the underlying layer is locked.
    load(SVG+b'<rect width="1024" height="652" fill="#204080"/></svg>')
    click("Layers, layer 1","+ Pixels","Move layer")
    drag(250,220,346,220)
    click("Move layer","Red","Layers, layer 2","Lock")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    capture("quick-layers-compact")
    click("Quick Mask")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect(button("Undo")).to_be_disabled()
    expect(button("Add")).to_have_attribute("aria-pressed","true")
    expect_red((230,220,141,146))
    nib_value("Brush diameter",math.sqrt(31/255))
    page.mouse.move(130,220)
    page.mouse.down()
    page.mouse.move(310,220)
    expect_red((230,220,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((230,220,141,146))
    expect(button("Undo")).to_be_disabled()
    def quick_pointer(device,stop,y):
        page.evaluate("""([device,stop,y]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,pressure] of [["pointerdown",130,.25],["pointermove",330,1],[stop,330,0]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:device,pointerId:63,
                    clientX:x,clientY:y,button:0,buttons:type===stop?0:1,pressure}));
        }""",[device,stop,y])
    quick_pointer("pen","pointercancel",220)
    expect_red((230,220,141,146))
    expect(button("Undo")).to_be_disabled()
    quick_pointer("pen","pointerup",220)
    expect_red((230,220,32,32),(146,230,141,146),(304,230,32,32))
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [id,kind,x] of [[64,"down",150],[65,"down",330],[64,"up",150],[65,"up",330]])
            canvas.dispatchEvent(new PointerEvent("pointer"+kind,{pointerType:"touch",pointerId:id,
                clientX:x,clientY:310,button:0,buttons:kind==="up"?0:1,pressure:.5}));
    }""")
    expect_red((230,220,141,146),(150,310,141,146))
    expect(button("Undo")).to_be_disabled()
    click("Redo","Remove")
    nib_value("Mask opacity",.5)
    drag(230,140,230,320)
    expect_red((230,220,85,91),(270,220,32,32))
    capture("pixel-quick")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("pixel-quick-compact")
    click("Undo","Redo")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Use")
    expect_red((230,220,85,91),(270,220,32,32))
    click("Mask","Layers, layer 2","Save selection","Unlock")
    expect_red((230,220,32,32),(270,220,32,32))
    reload()
    click("Layers, layer 2","Recall","Layers, layer 2","Quick Mask")
    expect_red((230,220,85,91),(270,220,32,32))
    nib_value("Mask opacity",.5)
    quick_pointer("touch","pointerup",300)
    expect_red((230,300,85,91))
    click("Cancel")
    expect_red((230,300,141,146))
    click("Mask")
    nib_value("Pixel brush opacity",1)
    click("Red")
    drag(130,220,340,220)
    expect_red((230,220,118,125),(270,220,210,210),(370,220,32,32))
    reload()
    expect_red((230,220,118,125),(270,220,210,210))
    click("Undo")
    expect_red((230,220,32,32),(270,220,32,32))
    original = export(title=MIXED_EDITABLE)
    click("Pixel brush","Rectangle")
    drag(170,170,280,310)
    nib_value("Feather radius",.25)
    click("Layers, layer 2","Quick Mask","Remove")
    drag(150,230,330,230)
    expect_red((220,230,141,146))
    page.keyboard.press("Escape")
    expect_red((220,230,32,32))
    assert float(button("Feather radius").input_value()) == .25
    click("Layers, layer 2","Quick Mask","Use")
    assert float(button("Feather radius").input_value()) == .25
    assert export(title=MIXED_EDITABLE) == original
    print("Passed Quick Mask live pen, touch, cancel, history, locked layer, saved coverage and replay")

    # Frozen slots stay on the page even if the layer that supplied the
    # selection moves. Recalling through a layer lock cannot change the art.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    original_pixels = export()
    click("Layers, layer 2")
    for command in ("Save selection","Recall","Clear slot","Set"):
        expect(button(command)).to_be_disabled()
    click("Layers, layer 2","Pixel brush","Rectangle")
    drag(132,180,218,316)
    nib_value("Feather radius",0.25)
    click("Layers, layer 2","Lock","Save selection")
    expect(button("Overwrite")).to_be_enabled()
    expect(button("Recall")).to_be_enabled()
    expect_red(*unmasked)
    click("Selection 1/8")
    expect(button("Recall")).to_be_disabled()
    click("Save selection","Clear slot")
    expect(button("Recall")).to_be_disabled()
    click("Undo")
    expect(button("Recall")).to_be_enabled()
    click("Redo")
    expect(button("Recall")).to_be_disabled()
    click("Unlock")
    reload()
    expect_red(*unmasked)
    assert export() == original_pixels
    saved_slots = export("saved-selections",MIXED_EDITABLE)
    load(saved_slots,"Pixels · Layer 2")
    assert export(title=MIXED_EDITABLE) == saved_slots
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Layers, layer 2","Recall")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    click("Mask","Pixel brush","Red")
    drag(110,240,350,240)
    expect_red((132,240,100,150),(175,240,210,210),(275,240,32,32))
    reload()
    expect_red((132,240,100,150),(175,240,210,210),(275,240,32,32))
    load(saved_slots,"Pixels · Layer 2")
    click("Pixel brush","Rectangle")
    drag(224,180,276,316)
    click("Layers, layer 2")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Set","Add","Subtract")
    expect(button("Intersect")).to_be_enabled()
    capture("saved-selections-compact")
    click("Intersect","Set")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    capture("saved-selections-add")
    click("Recall","Mask","Layers, layer 2","From selection")
    expect_red((80,240,253,255),(175,240,32,32),(240,240,32,32),(320,240,235,235))
    click("Discard","Overwrite")
    expect(page.get_by_text("Stored selection 1",exact=True)).to_be_visible()
    reload()
    click("Layers, layer 2","Recall","Mask","Layers, layer 2","From selection")
    expect_red((80,240,253,255),(175,240,32,32),(240,240,32,32),(320,240,235,235))
    # Use an overlapping box to distinguish subtraction from intersection.
    for cycle, left, right in [(("Set","Add"),28,32),(("Set","Add","Subtract"),32,28)]:
        load(saved_slots,"Pixels · Layer 2")
        click("Pixel brush","Rectangle")
        drag(160,180,276,316)
        click("Layers, layer 2",*cycle,"Recall","Mask","Layers, layer 2","From selection")
        expect_red((175,240,left,left),(240,240,right,right))
    print("Passed selection slots, locked save, recovery, SVG, page origin and all recall modes")

    # Keep a frozen guide after changing layers. Cancel and Apply share one preview.
    load(SVG + b'<g fill="none" stroke="#125E98" stroke-width="8" stroke-linejoin="round" stroke-linecap="round">'
         b'<path d="M120 320C120 80 440 80 440 320"/></g></svg>')
    before = paths(export("guide-original",EDITABLE))
    click("Edit")
    page.mouse.click(120,376)
    click("Path","Copy guide")
    expect(button("Undo")).to_be_disabled()
    click("+ Pixels","Red","Pixel brush","Pencil")
    nib_value("Brush diameter",math.sqrt(15/255))
    click("Stroke guide")
    expect(button("Apply")).to_be_enabled()
    expect_red((120,376,210,210),(280,196,210,210),(440,376,210,210),(280,376,245,255))
    capture("stroke-guide-arc")
    click("Cancel")
    expect_red((120,376,18,18),(280,196,18,18))
    click("Stroke guide","Apply")
    expect(button("Stroke guide")).to_be_enabled()
    expect_red((120,376,210,210),(280,196,210,210))
    click("Undo")
    expect_red((120,376,18,18),(280,196,18,18))
    click("Redo")
    expect_red((120,376,210,210),(280,196,210,210))
    click("Pixel brush","Clear guide")
    expect(button("Stroke guide")).to_be_hidden()
    click("Pixel brush")
    assert paths(export("guide-painted",MIXED_EDITABLE)) == before
    reload()
    expect_red((120,376,210,210),(440,376,210,210),(280,376,245,255))
    click("Pixel brush")
    expect(button("Stroke guide")).to_be_hidden()
    print("Passed open guide, preview, cancel, apply, clear, editable SVG and reload")

    load(SVG + b'<path fill="#1C8875" fill-rule="evenodd" d="M100 80H400V380H100Z M160 140H340V320H160Z"/></svg>')
    click("Edit")
    page.mouse.click(100,136)
    click("Path")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ["Copy guide","Select pixels"]:
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["height"] >= 44
    capture("copy-guide-compact")
    click("Copy guide","+ Pixels","Red","Pixel brush")
    expect(button("Stroke guide")).to_be_in_viewport()
    capture("stroke-guide-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Pencil","Stroke guide")
    expect(button("Apply")).to_be_enabled()
    expect_red((100,280,210,210),(160,280,210,210),(130,166,28,28),(240,280,245,255))
    click("Apply")
    expect(button("Stroke guide")).to_be_enabled()
    click("Undo")
    expect_red((102,280,28,28),(158,280,28,28))
    click("Pixel brush")
    expect(button("Stroke guide")).to_be_visible()
    reload()
    click("Pixel brush")
    expect(button("Stroke guide")).to_be_hidden()
    print("Passed compact guide controls and separate closed contours")

    # A page selection from a compound path must preserve its hole and leave the author path intact.
    load(SVG + b'<path fill="#1C8875" fill-rule="evenodd" d="M100 80H400V380H100Z M160 140H340V320H160Z"/></svg>')
    before = paths(export("select-pixels-original",EDITABLE))
    click("Edit")
    page.mouse.click(100,136)
    click("Path")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Select pixels")).to_be_in_viewport()
    assert button("Select pixels").bounding_box()["height"] >= 44
    capture("select-pixels-compact")
    click("Select pixels")
    expect(button("+ Pixels")).to_be_enabled()
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("+ Pixels")
    expect(page.get_by_text("Pixels · Inside selection",exact=True)).to_be_visible()
    capture("select-pixels-ring")
    click("Red","Pixel brush","Pencil")
    drag(64,280,458,280)
    expect_red((130,280,210,210),(240,280,245,255),(370,280,210,210),(430,280,245,255))
    click("Undo")
    expect_red((130,280,28,28),(370,280,28,28))
    click("Redo")
    expect_red((130,280,210,210),(370,280,210,210))
    click("Pixel brush")
    mixed = export("select-pixels-painted",MIXED_EDITABLE)
    assert paths(mixed) == before, (paths(mixed),before)
    reload()
    expect_red((130,280,210,210),(240,280,245,255),(370,280,210,210),(430,280,245,255))
    assert paths(export(None,MIXED_EDITABLE)) == before
    print("Passed compound path selection, clipped paint, undo and replay")

    # An open cubic closes with a chord. Refusing an empty path preserves this selection.
    load(SVG + b'<g fill="none" stroke="#125E98" stroke-width="8" stroke-linejoin="round" stroke-linecap="round">'
         b'<path d="M120 320C120 80 440 80 440 320"/><path d="M550 160L750 160"/></g></svg>')
    click("Layers, layer 1","+ Pixels","Layers, layer 2","↓","Layers, layer 1","Edit")
    page.mouse.click(120,376)
    click("Path","Select pixels","↑","Layers, layer 2")
    expect(page.get_by_text("Pixels · Inside selection",exact=True)).to_be_visible()
    capture("select-pixels-arc")
    click("Layers, layer 2","↓","Layers, layer 1","Edit")
    page.mouse.click(550,216)
    click("Path","Select pixels")
    expect(page.get_by_text("Choose a simpler path with an interior",exact=True)).to_be_visible()
    click("Done","Layers, layer 1","↑","Layers, layer 2","Red","Pixel brush","Pencil")
    drag(280,100,280,420)
    expect_red((280,160,245,255),(280,250,210,210),(280,350,210,210),(280,410,245,255))
    print("Passed open curve selection, existing layer and failed replacement")

    # Stroke a selection without promoting it to a new layer or losing a copied guide.
    load(PAIR)
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Copy guide","+ Pixels","Red","Pixel brush","Pencil")
    expect(button("Stroke selection")).to_be_hidden()
    nib_value("Brush diameter",math.sqrt(15/255))
    click("Rectangle")
    drag(64,156,238,302)
    click("Rectangle","Subtract")
    drag(119,210,181,265)
    expect(button("Stroke selection")).to_be_enabled()
    click("Mask","Stroke selection")
    expect(button("Apply")).to_be_enabled()
    # Test both sides of both contours, plus the untouched interior and hole.
    outline = [(x,240,210,210) for x in (60,68,115,123,177,185,234,242)]
    expect_red(*outline,(90,240,245,255),(154,240,28,28),(92,183,245,255))
    capture("stroke-selection-preview")
    page.keyboard.press("Escape")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    click("Mask")
    expect_red((60,240,245,255),(68,240,245,255),(123,240,28,28))
    for width in (612,320):
        page.set_viewport_size(dict(width=width,height=700))
        page.wait_for_function("width => document.querySelector('canvas').width===width",arg=width)
        for name in ("Stroke selection","To path","Copy to layer","Stroke guide","Clear guide","Deselect"):
            box = button(name).bounding_box()
            assert 0 <= box["x"] <= width-box["width"] and min(box["width"],box["height"]) >= 44
            button(name).click(trial=True)
    capture("stroke-selection-compact")
    click("Stroke selection")
    expect(button("Apply")).to_be_enabled()
    click("Apply")
    expect(button("Stroke selection")).to_be_enabled()
    expect(button("Stroke guide")).to_be_enabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red(*outline)
    click("Deselect")
    expect(button("Stroke selection")).to_be_hidden()
    click("Undo")
    expect_red((60,240,245,255),(123,240,28,28))
    click("Redo")
    expect_red(*outline)
    reload()
    expect(button("Layers, layer 2")).to_be_enabled()
    expect_red(*outline,(154,240,28,28))
    print("Passed centered brush outlines, holes, mask restore, compact actions, undo and reload")

    # A selection with a hole previews above the source and becomes editable.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Rectangle")
    drag(64,156,238,302)
    click("Rectangle","Subtract")
    drag(119,210,181,265)
    expect(button("To path")).to_be_enabled()
    click("To path")
    expect(button("Create path")).to_be_enabled()
    capture("path-preview")
    expect_red((80,180,210,210),(156,236,32,32))
    page.keyboard.press("Escape")
    expect_red((80,180,32,32),(156,236,32,32))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for name in ("To path","Copy to layer","Rectangle","Ellipse","Lasso","By color","Invert","Deselect"):
        box = button(name).bounding_box()
        assert 0 <= box["x"] <= 320-box["width"] and min(box["width"],box["height"]) >= 44
    capture("path-compact")
    click("To path")
    expect(button("Create path")).to_be_enabled()
    capture("path-preview-compact")
    click("Create path")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect(button("Layers, layer 3")).to_be_enabled()
    capture("path-applied")
    expect_red((80,180,210,210),(156,236,32,32))
    ring = "M64 100L238 100L238 246L64 246ZM119 154L119 209L181 209L181 154Z"
    drag(64,156,90,180)
    moved = export("path-node",MIXED_EDITABLE)
    assert paths(moved)[-1] == ring.replace("M64 100","M90 124")
    click("Undo")
    art = export("path-ring",MIXED_EDITABLE)
    assert paths(art)[-1] == ring
    reload()
    expect_red((80,180,210,210),(156,236,32,32))
    click("Undo")
    expect(button("Layers, layer 2")).to_be_enabled()
    expect_red((80,180,32,32),(156,236,32,32))
    click("Redo")
    expect_red((80,180,210,210),(156,236,32,32))
    load(art)
    expect_red((80,180,210,210),(156,236,32,32))
    assert paths(export(None,MIXED_EDITABLE))[-1] == ring

    # Try partial alpha, then recover from an empty trace without leaving the panel.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","By color","Select alpha")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    click("To path")
    expect(button("Create path")).to_be_enabled()
    expect_red((132,240,210,210),(320,240,210,210))
    nib_value("Selection threshold",1)
    expect_red((132,240,210,210),(320,240,228,231))
    click("Cancel")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    click("Mask","Rectangle")
    drag(128,170,142,180)
    nib_value("Feather radius",1)
    click("To path")
    expect(page.get_by_text("No pixels meet the selection threshold",exact=True)).to_be_visible()
    expect(button("Create path")).to_be_disabled()
    capture("path-empty")
    nib_value("Selection threshold",0)
    expect(button("Create path")).to_be_enabled()
    click("Create path")
    expect(button("Layers, layer 3")).to_be_enabled()
    print("Passed selection to path, threshold retry, holes, node editing, undo, reload and editable SVG")

    # Selection edges always restart from the original shape. Previewing,
    # canceling and applying the mask must never commit a pixel edit.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Rectangle")
    drag(132,180,218,316)
    click("Edges")
    expect(button("Keep page edge")).to_be_disabled()
    nib_value("Edge radius",1)
    expect(button("Apply")).to_be_enabled()
    expect_red((90,240,141,146),(110,240,32,32),(175,240,32,32),(240,240,32,32))
    click("Shrink","Keep page edge")
    expect(button("Keep page edge")).to_have_attribute("aria-pressed","true")
    expect(button("Apply")).to_be_enabled()
    expect_red((110,240,141,146),(150,240,141,146),(175,240,32,32),(195,240,141,146))
    click("Cancel")
    expect(button("Mask")).to_have_attribute("aria-pressed","false")
    expect_red((110,240,32,32))
    # Invert to cover the left page edge. Shrink trims that edge only
    # while the outside of the page counts as empty.
    click("Invert","Edges","Shrink")
    nib_value("Edge radius",1)
    expect_red((10,240,141,146),(80,240,32,32),(175,240,141,146))
    click("Keep page edge")
    expect_red((10,240,32,32),(80,240,32,32),(175,240,141,146))
    click("Cancel","Invert")
    nib_value("Feather radius",0.25)
    click("Edges")
    nib_value("Edge radius",1)
    expect_red((80,240,141,146),(100,240,78,98),(120,240,32,32))
    click("Cancel")
    expect(page.get_by_text("Feather 16 px",exact=True)).to_be_visible()
    nib_value("Feather radius",0)
    click("Mask","Edges","Border")
    nib_value("Edge radius",1)
    border = [(85,240,141,146),(110,240,32,32),(150,240,32,32),
              (175,240,141,146),(200,240,32,32),(240,240,32,32)]
    expect_red(*border)
    page.keyboard.press("Escape")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    expect_red((110,240,141,146),(175,240,32,32),(240,240,141,146))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    capture("selection-edges-entry")
    click("Edges","Border")
    nib_value("Edge radius",1)
    expect(button("Apply")).to_be_enabled()
    capture("selection-edges-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red(*border)
    capture("selection-edges")
    click("Apply")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    expect_red(*border)
    click("Mask","Pixel brush")
    drag(70,240,250,240)
    painted_border = [(85,240,32,32),(110,240,210,210),(150,240,210,210),
                      (175,240,32,32),(200,240,210,210),(240,240,210,210)]
    expect_red(*painted_border)
    reload()
    expect_red(*painted_border)
    click("Undo")
    expect_red((110,240,32,32),(175,240,32,32),(240,240,32,32))
    click("Undo")
    expect(button("Pixel brush")).to_be_hidden()
    click("Redo","Redo")
    expect_red(*painted_border)
    print("Passed grow, shrink, border, cancellation, compact controls, clipped paint and replay")

    # Polygon points stay provisional until Finish. Undo removes a point,
    # and an abandoned replacement must not alter the committed selection.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Lasso","Polygon")
    expect(button("Finish outline")).to_be_disabled()
    expect(button("Undo")).to_be_disabled()
    page.mouse.click(90,180)
    page.mouse.click(240,180)
    page.mouse.move(190,260)
    page.mouse.down()
    page.mouse.move(210,270)
    page.keyboard.press("Escape")
    page.mouse.up()
    expect(button("Finish outline")).to_be_disabled()
    expect(button("Remove point")).to_be_enabled()
    page.mouse.click(190,180)
    click("Finish outline")
    expect(button("Remove point")).to_be_enabled()
    click("Remove point")
    expect(button("Finish outline")).to_be_disabled()
    page.mouse.click(240,330)
    click("Undo")
    expect(button("Finish outline")).to_be_disabled()
    page.mouse.move(240,330)
    page.mouse.down()
    page.mouse.move(90,330)
    capture("pixel-polygon-drag")
    page.mouse.up()
    expect(button("Finish outline")).to_be_enabled()
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    capture("pixel-polygon-compact")
    click("Finish outline")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Lasso","Polygon","Replace")
    page.mouse.click(210,160)
    page.mouse.click(210,300)
    page.mouse.click(120,300)
    page.keyboard.press("Escape")
    expect(button("Feather radius")).to_be_enabled()
    click("Lasso","Polygon","Subtract")
    page.mouse.click(120,200)
    page.mouse.click(160,200)
    page.mouse.click(120,280)
    click("Finish outline","Lasso","Polygon")
    expect(button("Remove point")).to_be_disabled()
    page.mouse.click(190,200)
    click("Lasso","Polygon")
    expect(button("Remove point")).to_be_disabled()
    page.mouse.click(200,240)
    click("Cancel outline","Pixel brush")
    drag(72,230,242,230)
    polygon_clip = [(110,230,210,210),(130,230,32,32),(175,230,210,210),(213,230,32,32)]
    expect_red(*polygon_clip)
    click("Undo")
    expect_red((110,230,32,32),(175,230,32,32))
    click("Redo")
    reload()
    expect_red(*polygon_clip)
    print("Passed polygon placement, invalid outline recovery, point undo, compact finish, cancel and replay")

    # Lasso closes the diagonal from the last sample back to the start.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Lasso")
    page.mouse.move(230,180)
    page.mouse.down()
    page.mouse.move(90,180,steps=5)
    page.mouse.move(90,320,steps=5)
    capture("pixel-lasso-live")
    page.mouse.up()
    click("Mask")
    expect_red((115,230,32,32),(217,230,141,146))
    capture("pixel-lasso-mask")
    click("Mask","Lasso","Subtract")
    page.mouse.move(120,210)
    page.mouse.down()
    page.mouse.move(160,210)
    page.mouse.move(120,270)
    page.mouse.up()
    expect(button("Feather radius")).to_be_enabled()
    click("Lasso","Replace")
    page.mouse.click(201,239)
    expect(button("Feather radius")).to_be_enabled()
    click("Lasso")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Lasso")).to_have_attribute("aria-pressed","true")
    capture("pixel-lasso-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    # A collinear outline has no interior. Reject it and leave Lasso armed.
    drag(200,155,200,300)
    expect(button("Lasso")).to_have_attribute("aria-pressed","true")
    capture("pixel-lasso-rejected")
    page.mouse.move(80,155)
    page.mouse.down()
    page.mouse.move(205,160)
    page.mouse.move(165,300)
    page.keyboard.press("Escape")
    page.mouse.up()
    click("Pixel brush")
    drag(72,230,242,230)
    lasso_clip = [(110,230,210,210),(132,230,32,32),(162,230,210,210),(217,230,32,32)]
    expect_red(*lasso_clip)
    click("Undo")
    expect_red((110,230,32,32),(162,230,32,32))
    click("Redo")
    expect_red(*lasso_clip)
    reload()
    expect_red(*lasso_clip)
    print("Passed freehand mask, subtraction, tap, cancellation, clipped painting and replay")

    # Combine a box and an ellipse, cut a hole and limit both with a band.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Rectangle")
    drag(80,170,160,290)
    click("Ellipse")
    expect(button("Replace")).to_have_attribute("aria-pressed","true")
    click("Add")
    drag(140,180,240,300)
    click("Rectangle")
    expect(button("Add")).to_have_attribute("aria-pressed","true")
    click("Subtract")
    drag(115,200,145,280)
    click("Rectangle")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Intersect")
    expect(button("Intersect")).to_have_attribute("aria-pressed","true")
    capture("combined-selection-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    drag(95,215,226,256)
    expect(button("Feather radius")).to_be_enabled()
    capture("combined-selection")
    without_mask = export(title="PNG  2048×1304")
    click("Pixel brush","Mask")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    expect_red((87,240,141,146),(105,240,32,32),(130,240,141,146),(205,240,32,32))
    capture("selection-mask")
    assert export(title="PNG  2048×1304") == without_mask
    expect_red((130,240,32,32))
    click("Pixel brush","Mask","Invert")
    expect_red((87,240,32,32),(105,240,141,146),(130,240,32,32),(205,240,141,146))
    click("Invert")
    expect_red((105,240,32,32),(130,240,141,146))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    expect_red((20,310,141,146))
    capture("selection-mask-compact")
    click("Mask")
    expect_red((20,310,32,32))
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    # A canceled replacement must leave all four shapes intact.
    click("Ellipse","Replace")
    page.mouse.move(90,190)
    page.mouse.down()
    page.mouse.move(225,280)
    page.keyboard.press("Escape")
    page.mouse.up()
    click("Pixel brush")
    drag(65,240,248,240)
    clipped = [(87,240,32,32),(105,240,210,210),(130,240,32,32),
               (153,240,210,210),(205,240,210,210),(233,240,32,32)]
    expect_red(*clipped)
    drag(65,195,248,195)
    expect_red((105,195,32,32),(191,195,32,32))
    click("Undo")
    expect_red((105,240,32,32),(205,240,32,32))
    click("Redo")
    expect_red(*clipped)
    reload()
    expect_red(*clipped)
    click("Pixel brush")
    expect(button("Deselect")).to_be_disabled()
    print("Passed add, subtract, intersect, compact controls, cancellation, clipped painting and replay")

    # A 16-pixel feather extends across the hard bounds on both sides.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Rectangle")
    drag(132,180,218,316)
    expect(button("Feather radius")).to_be_enabled()
    nib_value("Feather radius",0.25)
    expect(page.get_by_text("Feather 16 px",exact=True)).to_be_visible()
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Feather radius")).to_be_enabled()
    capture("feather-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Fill")
    page.mouse.click(175,240)
    expect_red((110,240,32,32),(124,240,72,83),(140,240,161,172),
               (175,240,210,210),(226,240,72,83),(240,240,32,32))
    capture("feather-fill")
    click("Undo","Pixel brush","Invert","Fill")
    page.mouse.click(110,240)
    expect_red((110,240,210,210),(124,240,159,170),(140,240,70,81),(175,240,32,32))
    click("Undo","Pixel brush","Ellipse")
    drag(132,180,218,316)
    expect(page.get_by_text("Feather 16 px",exact=True)).to_be_visible()
    click("Fill")
    page.mouse.click(175,240)
    expect_red((110,240,32,32),(124,240,62,82),(140,240,150,172),(175,240,210,210))
    click("Deselect")
    expect(button("Feather radius")).to_have_count(0)
    reload()
    expect_red((110,240,32,32),(124,240,62,82),(140,240,150,172),(175,240,210,210))
    click("Undo")
    expect_red((140,240,32,32),(175,240,32,32))
    click("Redo")
    expect_red((140,240,150,172),(175,240,210,210))
    print("Passed feathered rectangle and ellipse, inversion, compact controls and replay")

    # At high zoom, check the preview here and committed pixels outside the view.
    load(PAIR)
    entire = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
              +png_chunk(b"IDAT",zlib.compress((b"\0"+bg*1024)*652))+png_chunk(b"IEND"))
    click("Layers, layer 1")
    place_png(entire)
    click("Layers, layer 2","Zoom")
    button("Zoom percent").fill("6400")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    expect_red((544,414,32,32))
    click("Pixel brush","Adjust")
    expect_red((544,414,77,77))
    click("Original")
    expect_red((544,414,32,32))
    expect(button("Apply")).to_be_disabled()
    click("Preview")
    expect_red((544,414,77,77))
    click("Split")
    expect_red((507,414,32,32),(517,414,77,77))
    nib_value("Split position",0.25)
    expect_red((277,414,32,32),(287,414,77,77))
    capture("adjust-split-zoom")
    # An off-center grab keeps its offset. Moving from elsewhere does nothing.
    drag(400,250,700,250)
    expect_red((277,250,32,32),(287,250,77,77))
    drag(290,250,590,250)
    expect_red((577,250,32,32),(587,250,77,77))

    def swipe_divider(tool,start,finish,stop="pointerup"):
        page.evaluate("""([pointerType,start,finish,stop]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x] of [["pointerdown",start],["pointermove",480],[stop,finish]])
                canvas.dispatchEvent(new PointerEvent(type,{pointerType,pointerId:63,
                    clientX:x,clientY:250,button:0,buttons:type===stop?0:1,pressure:type===stop?0:0.7}));
        }""",[tool,start,finish,stop])
    swipe_divider("pen",582,370,"pointercancel")
    expect_red((577,250,32,32),(587,250,77,77))
    swipe_divider("pen",582,370)
    expect_red((365,250,32,32),(375,250,77,77))
    swipe_divider("touch",370,665)
    expect_red((660,250,32,32),(670,250,77,77))
    capture("adjust-split-drag")
    click("Swap")
    expect_red((660,250,77,77),(670,250,32,32))
    nib_value("Split position",0.5)
    expect_red((504,250,77,77),(520,250,32,32))
    click("Turn")
    expect_red((504,370,77,77),(504,394,32,32))
    drag(214,387,214,257)
    expect_red((510,246,77,77),(510,258,32,32))
    click("Swap")
    expect_red((510,246,32,32),(510,258,77,77))
    capture("adjust-split-horizontal")
    click("Turn")
    expect_red((300,250,32,32),(318,250,77,77))
    click("Cancel")
    expect_red((544,414,32,32))
    click("Adjust","Original","Invert RGB")
    expect_red((544,414,223,223))
    click("Split")
    expect_red((507,414,32,32),(517,414,223,223))
    click("Turn","Swap")
    expect_red((504,370,223,223),(504,394,32,32))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    click("Fit")
    expect_red((544,414,223,223),(25,100,223,223),(991,675,223,223))
    reload()
    expect_red((544,414,223,223),(25,100,223,223),(991,675,223,223))
    click("Undo")
    expect_red((544,414,32,32),(25,100,32,32),(991,675,32,32))
    print("Passed high zoom preview, cancellation, offscreen adjustment, reload and undo")

    # The divider is exactly on a tile edge that cuts through a screen
    # sample. No stale column should remain after moving either way.
    click("Layers, layer 2","Zoom")
    button("Zoom percent").fill("88")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    click("Pixel brush","Adjust","Invert RGB")
    expect(button("Apply")).to_be_enabled()
    for cut,edge,position,value in [(0.25,286,0.99,32),(0.75,737,0.01,223)]:
        nib_value("Split position",(cut-0.05)/0.9)
        expect_red((edge-6,210,32,32),(edge+6,210,223,223))
        nib_value("Split position",position)
        expect_red(*[(x,210,value,value) for x in range(edge-6,edge+7)])
    click("Cancel","Pixel brush","Fit")

    # A rotated page turns the comparison axes with it.
    click("Layers, layer 2","+90°","Layers, layer 2")
    expect_red((512,200,32,32),(512,470,32,32))
    click("Pixel brush","Adjust","Invert RGB","Split")
    expect(button("Apply")).to_be_enabled()
    expect_red((512,370,32,32),(512,394,223,223))
    drag(512,388,512,268)
    expect_red((512,252,32,32),(512,272,223,223))
    click("Turn")
    nib_value("Split position",0.5)
    expect_red((501,250,223,223),(523,250,32,32))
    drag(518,250,618,250)
    expect_red((602,250,223,223),(622,250,32,32))
    click("Swap")
    expect_red((602,250,32,32),(622,250,223,223))
    capture("adjust-split-turned-page")
    click("Cancel","Pixel brush","Layers, layer 2","−90°","Layers, layer 2")

    # Compare with the current effects still applied to both versions.
    click("Layers, layer 2","Effects","Invert RGB","Apply")
    expect_red((180,240,223,223),(640,240,223,223))
    click("Pixel brush","Adjust","Invert RGB","Split")
    expect_red((180,240,223,223),(640,240,32,32))
    # Count tile uploads, excluding the host's composited layer image.
    # Once ready, a short sweep should only touch the columns it crosses.
    expect(button("Apply")).to_be_enabled()
    counts = button("Split position").evaluate("""async slider => {
        const proto = CanvasRenderingContext2D.prototype, upload = proto.putImageData;
        let tiles = 0;
        proto.putImageData = function(...args) {
            if (args[0].width <= 66) ++tiles;
            return upload.apply(this,args);
        };
        const runs = [];
        try {
            await new Promise(requestAnimationFrame);
            for (const position of [0.5,0.51,0.52,0.52,0.49]) {
                tiles = 0;
                slider.valueAsNumber = position;
                slider.dispatchEvent(new Event('input',{bubbles:true}));
                await new Promise(requestAnimationFrame);
                runs.push(tiles);
            }
        } finally {
            proto.putImageData = upload;
        }
        return runs;
    }""")
    assert counts == [0,22,11,0,22], counts
    expect_red((496,240,223,223),(507,240,32,32),(535,240,32,32))
    # A different adjustment must replace the cached right side.
    click("Brightness")
    expect(button("Apply")).to_be_enabled()
    expect_red((496,240,223,223),(507,240,178,178))
    click("Invert RGB")
    expect_red((496,240,223,223),(507,240,32,32))
    click("Original")
    expect_red((180,240,223,223),(640,240,223,223))
    click("Preview")
    expect_red((180,240,32,32),(640,240,32,32))
    click("Cancel")
    expect_red((180,240,223,223),(640,240,223,223))

    # Adjustments are previews until Apply. Change a slider and switch
    # effects without compounding the preview or touching other layers.
    # The opaque layer has 176 tiles, more than one patch encoding slice.
    load(PAIR)
    click("Layers, layer 1")
    place_png(entire)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust")
    expect(button("Apply")).to_be_enabled()
    expect_red((180,240,77,77),(242,240,32,32))
    nib_value("Adjustment amount",.75)
    expect_red((180,240,144,144))
    click("Contrast")
    nib_value("Adjustment amount",0)
    expect_red((180,240,128,128))
    click("Hue")
    expect_red((180,240,96,96),(242,240,32,32))
    nib_value("Adjustment amount",1)
    expect_red((180,240,128,128))
    click("Saturation")
    nib_value("Adjustment amount",0)
    expect_red((180,240,80,80))
    click("Threshold")
    expect_red((180,240,0,0),(242,240,32,32))
    nib_value("Adjustment amount",0)
    expect_red((180,240,255,255),(242,240,32,32))
    click("Grayscale")
    expect_red((180,240,62,62))
    click("Invert RGB")
    expect_red((180,240,223,223),(242,240,32,32))
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Apply")).to_be_enabled()
    capture("adjustment-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,223,223))
    click("Cancel")
    expect_red((180,240,32,32))
    click("Adjust","Clear")
    expect_red((180,240,28,28),(242,240,32,32))
    # The cleared half of a split must reveal the vector artwork below.
    nib_value("Split position",0.140625)
    expect_red((170,240,32,32),(193,240,28,28),(242,240,32,32))
    nib_value("Split position",0.22)
    expect_red((170,240,32,32),(193,240,32,32),(225,240,32,32))
    nib_value("Split position",0.1)
    expect_red((134,240,32,32),(170,240,28,28),(225,240,28,28))
    nib_value("Split position",0.140625)
    expect_red((170,240,32,32),(193,240,28,28),(242,240,32,32))
    capture("adjust-split-clear")
    click("Original")
    expect_red((193,240,32,32))
    click("Preview")
    expect_red((170,240,28,28),(193,240,28,28))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    click("Undo")
    expect_red((180,240,32,32))
    click("Pixel brush","Adjust","Grayscale")
    expect_red((180,240,62,62))
    page.keyboard.press("Escape")
    expect_red((180,240,32,32))
    expect(button("Redo")).to_be_enabled()
    click("Layers, layer 2","Lock alpha","Layers, layer 2","Pixel brush","Adjust")
    expect(button("Clear")).to_be_disabled()
    click("Invert RGB")
    expect_red((180,240,223,223),(242,240,32,32))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,223,223),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,223,223))
    # Interrupt an unmasked, layer-wide adjustment after Apply while
    # the journal record is being encoded. Hue still uses a pixel patch,
    # whereas a whole-layer Brightness command can publish immediately.
    # The redo branch must survive.
    click("Undo","Pixel brush","Adjust","Hue")
    expect(button("Apply")).to_be_enabled()
    expect_red((180,240,96,96),(242,240,96,96))
    page.evaluate("""() => {
        window.cancelledAdjustment=false;
        const watch=new MutationObserver(() => {
            if (document.body.textContent.includes("Saving Hue")) {
                watch.disconnect();
                document.querySelector('[title="Cancel"]').click();
                window.cancelledAdjustment=true;
            }
        });
        watch.observe(document.body,{subtree:true,childList:true,characterData:true});
    }""")
    click("Apply")
    page.wait_for_function("window.cancelledAdjustment")
    expect_red((180,240,32,32),(242,240,32,32))
    expect(button("Redo")).to_be_enabled()
    click("Redo")
    expect_red((180,240,223,223),(242,240,32,32))
    click("Undo","Pixel brush","Adjust","Hue")
    expect_red((180,240,96,96))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,96,96),(242,240,96,96))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,96,96))
    for effect, red in [("Saturation",80),("Threshold",255)]:
        click("Undo","Pixel brush","Adjust",effect)
        nib_value("Adjustment amount",0)
        expect_red((180,240,red,red))
        click("Apply")
        expect(button("Adjust")).to_be_enabled()
        reload()
        expect_red((180,240,red,red))
        click("Undo")
        expect_red((180,240,32,32))
        click("Redo")
        expect_red((180,240,red,red))
    print("Passed adjustment preview, amount, selection, cancel, alpha lock, clear, history and replay")

    # Swapping the two white points recomputes from original layer pixels.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Lock alpha","Layers, layer 2","Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Kelvin")
    expect(button("Intended 6500 K")).to_have_attribute("aria-pressed","true")
    expect(button("Swap")).to_be_disabled()
    click("3200 K")
    expect_red((180,240,24,24),(242,240,32,32))
    click("Swap")
    expect_red((180,240,42,42))
    click("Original 3200 K","+50")
    expect(button("Original 3250 K")).to_have_attribute("aria-pressed","true")
    nib_value("Original temperature",0)
    expect(button("−50")).to_be_disabled()
    click("Intended 6500 K")
    nib_value("Intended temperature",1)
    expect(button("+50")).to_be_disabled()
    expect_red((180,240,59,59))
    click("Reset")
    expect_red((180,240,32,32))
    expect(button("Reset")).to_be_disabled()
    click("5000 K","Cancel")
    expect_red((180,240,32,32))
    click("Adjust","Kelvin","3200 K")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("−50","+50")
    expect(button("Intended 3200 K")).to_have_attribute("aria-pressed","true")
    expect(button("Apply")).to_be_enabled()
    capture("pixel-kelvin-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    page.wait_for_function("""() => {
        const rgb=document.querySelector('canvas').getContext('2d').getImageData(180,240,1,1).data;
        return rgb[0]===24 && rgb[1]===68 && rgb[2]===216;
    }""")
    expect_red((242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,24,24))
    print("Passed Kelvin presets, both temperature controls, swap, clipping, selection, cancel and replay")

    # Mixer output rows all sample the same original channels. A red/blue
    # swap would turn both channels blue if the second row read a preview.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Lock alpha","Layers, layer 2","Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Mixer")
    expect(button("Red")).to_have_attribute("aria-pressed","true")
    expect(button("Reset all")).to_be_disabled()
    nib_value("Blue input",.75)
    expect_red((180,240,132,132),(242,240,32,32))
    click("Preserve luminosity")
    expect_red((180,240,95,95))
    click("Preserve luminosity")
    nib_value("Red input",.25)
    expect_red((180,240,124,124))
    click("Green")
    nib_value("Red input",.75)
    click("Red","Reset")
    expect_red((180,240,32,32))
    click("Green")
    expect(page.get_by_text("Red 100%",exact=True)).to_be_visible()
    click("Reset all")
    expect(button("Reset all")).to_be_disabled()
    page.keyboard.press("Escape")
    expect_red((180,240,32,32))
    click("Adjust","Mixer")
    nib_value("Red input",.5)
    nib_value("Blue input",.75)
    click("Blue")
    nib_value("Red input",.75)
    nib_value("Blue input",.5)
    def swapped():
        page.wait_for_function("""() => {
            const rgb=document.querySelector('canvas').getContext('2d').getImageData(180,240,1,1).data;
            return rgb[0]===128 && rgb[1]===64 && rgb[2]===32;
        }""")
        expect_red((242,240,32,32))
    swapped()
    capture("pixel-mixer")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Red","B−")
    expect(page.get_by_text("Blue 99%",exact=True)).to_be_visible()
    click("B+")
    expect(button("Apply")).to_be_enabled()
    capture("pixel-mixer-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    swapped()
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    swapped()
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    swapped()
    print("Passed mixer gains, luminosity, channel swaps, reset, selection, compact UI and history")

    # Exposure operates in linear light. Changing black level must restart
    # from the unadjusted image, even when the previous preview was clipped.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Lock alpha","Layers, layer 2","Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Exposure")
    expect_red((180,240,32,32),(242,240,32,32))
    expect(button("Reset")).to_be_disabled()
    click("+1 EV")
    expect_red((180,240,47,47),(242,240,32,32))
    nib_value("Black level",.75)
    expect(page.get_by_text("Black +0.050",exact=True)).to_be_visible()
    page.wait_for_function("""() => {
        const rgb=document.querySelector('canvas').getContext('2d').getImageData(180,240,1,1).data;
        return rgb[0]===0 && rgb[1]===9 && rgb[2]===163;
    }""")
    capture("pixel-exposure")
    click("Reset")
    expect_red((180,240,32,32))
    nib_value("Exposure stops",.525)
    expect_red((180,240,39,39))
    page.keyboard.press("Escape")
    expect_red((180,240,32,32))
    click("Adjust","Exposure")
    nib_value("Exposure stops",.45)
    expect_red((180,240,20,20))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("+0.01")
    expect(page.get_by_text("−0.99 EV",exact=True)).to_be_visible()
    click("−0.01","Reset","+1 EV")
    capture("pixel-exposure-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,47,47),(242,240,32,32))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,47,47),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,47,47),(242,240,32,32))
    print("Passed exposure stops, black level, reset, cancellation, selection and replay")

    # Combine the Red curve and RGB master before quantizing. The selection
    # stays in page space when switching channels and resizing the panel.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Levels")
    expect(button("RGB")).to_have_attribute("aria-pressed","true")
    expect_red((180,240,32,32))
    nib_value("Gamma",.5+.5*math.log10(2))
    expect_red((180,240,90,90))
    page.keyboard.press("Escape")
    expect_red((180,240,32,32))
    click("Adjust","Levels","Red")
    nib_value("Input black",16/255)
    nib_value("Input white",80/255)
    expect_red((180,240,64,64))
    nib_value("Output black",100/255)
    nib_value("Output white",200/255)
    expect_red((180,240,125,125))
    click("RGB")
    nib_value("Gamma",.5+.5*math.log10(2))
    expect_red((180,240,179,179),(242,240,32,32))
    expect(button("Apply")).to_be_enabled()
    capture("pixel-levels")
    click("Reset")
    expect_red((180,240,125,125))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Blue","Red")
    expect(button("Red")).to_have_attribute("aria-pressed","true")
    expect(page.get_by_text("Output white 200",exact=True)).to_be_visible()
    capture("pixel-levels-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("RGB")
    nib_value("Gamma",.5+.5*math.log10(2))
    expect_red((180,240,179,179),(242,240,32,32))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,179,179),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,179,179))
    print("Passed selected Levels, master gamma, channel ranges, reset, cancel and replay")

    # Each Levels dropper sees the original input, including after an
    # earlier pick has changed the pixel under the cursor.
    load(PAIR)
    ramps = b"\0"+bg*256+bytes.fromhex("7088b0ff")*256+bytes.fromhex("ddeeffff")*256+bytes(4)*256
    click("Layers, layer 1")
    place_png(b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
              +png_chunk(b"IDAT",zlib.compress(ramps*652))+png_chunk(b"IEND"))
    click("Pixel brush","Adjust","Levels","Red","Pick")
    expect(button("Apply")).to_be_hidden()
    page.mouse.click(902,240)
    expect(page.get_by_text("Try another pixel inside the range",exact=True)).to_be_visible()
    page.mouse.click(180,240)
    expect(page.get_by_text("Input black 32",exact=True)).to_be_visible()
    expect_red((180,240,0,0))
    click("Pick","White")
    page.mouse.click(180,240)
    expect(button("Back")).to_be_enabled()
    page.mouse.click(602,240)
    expect(page.get_by_text("Input white 221",exact=True)).to_be_visible()
    expect_red((602,240,255,255))
    click("Green")
    expect(page.get_by_text("Input black 64",exact=True)).to_be_visible()
    expect(page.get_by_text("Input white 238",exact=True)).to_be_visible()
    click("Pick","Gray")
    page.mouse.click(370,240)
    expect_red((370,240,127,129))
    click("Pick","Back","Pick")
    page.keyboard.press("Escape")
    expect(button("Pick")).to_be_enabled()
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("levels-dropper-compact")
    click("Pick","White")
    capture("levels-white-compact")
    click("Back")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,0,0),(370,240,127,129),(602,240,255,255))
    click("Undo")
    expect_red((180,240,32,32),(370,240,112,112),(602,240,221,221))
    click("Layers, layer 2","+90°","Zoom")
    button("Zoom percent").fill("6400")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    click("Pixel brush","Adjust","Levels","Split","Red","Pick")
    expect(button("Swap")).to_be_disabled()
    page.mouse.click(512,352)
    expect(page.get_by_text("Input black 112",exact=True)).to_be_visible()
    click("Cancel","Fit")
    expect_red((180,240,32,32))
    click("Layers, layer 2","Effects","Invert RGB","+ Add","Levels","Edit","Red","Pick","White")
    page.mouse.click(180,240)
    expect(page.get_by_text("Input white 223",exact=True)).to_be_visible()
    expect_red((180,240,255,255))
    click("Apply")
    reload()
    expect_red((180,240,255,255))
    click("Undo")
    expect_red((180,240,32,32))
    print("Passed RGB Levels samples, retry, cancellation, rotated split, effect order and replay")

    # Pick on the source even when another channel or the preview has changed.
    click("Pixel brush","Adjust","Curves","Red","Pick")
    expect(button("Apply")).to_be_hidden()
    page.mouse.click(902,240)
    expect(page.get_by_text("Try a pixel with color",exact=True)).to_be_visible()
    click("Green","Back")
    expect(button("Red")).to_have_attribute("aria-pressed","true")
    expect(button("Delete point")).to_be_disabled()
    click("Pick")
    page.locator("canvas").evaluate("""canvas => {
        for(const type of ["pointerdown","pointercancel"])
            canvas.dispatchEvent(new PointerEvent(type,{pointerId:75,pointerType:"pen",
                clientX:180,clientY:240,button:0,buttons:1,pressure:.4}));
    }""")
    expect(button("Back")).to_be_enabled()
    page.mouse.click(180,240)
    expect(page.get_by_text("Input 32",exact=True)).to_be_visible()
    nib_value("Curve output",160/255)
    expect_red((180,240,160,160))
    click("Next","Pick")
    page.mouse.click(180,240)
    expect(page.get_by_text("Output 160",exact=True)).to_be_visible()
    click("Pick","RGB")
    page.mouse.click(180,240)
    expect(page.get_by_text("Input 160",exact=True)).to_be_visible()
    nib_value("Curve output",92/255)
    expect_red((180,240,92,92))
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ["Prev","Next","Add point","Delete point","Smooth","Pick"]:
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("curve-pick-compact")
    click("Pick","Blue")
    capture("curve-sample-compact")
    page.keyboard.press("Escape")
    expect(button("RGB")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,92,92))
    click("Undo","Layers, layer 2","+90°","Zoom")
    button("Zoom percent").fill("6400")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    click("Pixel brush","Adjust","Curves","Split","Pick","Blue")
    expect(button("Swap")).to_be_disabled()
    page.mouse.click(512,352)
    expect(page.get_by_text("Input 176",exact=True)).to_be_visible()
    click("Cancel","Fit")
    click("Layers, layer 2","Effects","Invert RGB","+ Add","Curves","Edit","Pick","Red")
    page.mouse.click(180,240)
    expect(page.get_by_text("Input 223",exact=True)).to_be_visible()
    nib_value("Curve output",131/255)
    expect_red((180,240,131,131))
    click("Apply")
    reload()
    expect_red((180,240,131,131))
    click("Undo")
    expect_red((180,240,32,32))
    print("Passed source curve picking, selection, compact retry, rotated split and editable effect order")

    # Stretch reads the input distribution once, including translucent
    # pixels. Pooled RGB and individual channels have different extrema.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Adjust","Levels")
    expect(page.get_by_text("32–224",exact=True)).to_be_visible()
    click("Red","Stretch")
    expect_red((180,240,0,0))
    expect(page.get_by_text("Input black 32",exact=True)).to_be_visible()
    expect(page.get_by_text("Input white 224",exact=True)).to_be_visible()
    expect(page.get_by_text("32–224",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_enabled()
    capture("pixel-histogram")
    click("Green")
    expect(page.get_by_text("32–64",exact=True)).to_be_visible()
    click("Stretch")
    expect(page.get_by_text("Input white 64",exact=True)).to_be_visible()
    click("Reset","Red","Reset")
    expect_red((180,240,32,32))
    click("Cancel","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Levels","Red")
    expect(page.get_by_text("32",exact=True)).to_be_visible()
    expect(button("Stretch")).to_be_disabled()
    click("RGB")
    expect(page.get_by_text("32–128",exact=True)).to_be_visible()
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Stretch")
    expect(page.get_by_text("Input white 128",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_enabled()
    capture("pixel-histogram-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,0,0),(242,240,32,32))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,0,0),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    print("Passed Levels input histograms, flat ranges, selection, stretch, undo and replay")

    # Auto uses all three original distributions, even from a single
    # channel. Reset just one curve, then reconstruct it from the same data.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Adjust","Levels","Green","Auto")
    expect(button("Auto")).to_be_disabled()
    expect(page.get_by_text("Input black 32",exact=True)).to_be_visible()
    expect(page.get_by_text("Input white 64",exact=True)).to_be_visible()
    click("Blue")
    expect(page.get_by_text("Input black 64",exact=True)).to_be_visible()
    expect(page.get_by_text("Input white 128",exact=True)).to_be_visible()
    click("Red")
    expect(page.get_by_text("Input white 224",exact=True)).to_be_visible()
    expect_red((180,240,0,0))
    click("Reset")
    expect_red((180,240,32,32))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Auto")
    expect(button("Auto")).to_be_disabled()
    expect(button("Apply")).to_be_enabled()
    capture("pixel-auto-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    def expect_balanced():
        page.wait_for_function("""() => {
            const rgba = document.querySelector('canvas').getContext('2d').getImageData(180,240,1,1).data;
            return rgba[0]===0 && rgba[1]===255 && rgba[2]===255 && rgba[3]===255;
        }""")
    expect_balanced()
    click("Cancel")
    expect_red((180,240,32,32))
    click("Rectangle")
    drag(130,180,235,270)
    click("Adjust","Levels")
    expect(button("Apply")).to_be_enabled()
    expect(button("Auto")).to_be_disabled()
    click("Cancel")
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Adjust","Levels","Auto","Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_balanced()
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_balanced()
    print("Passed automatic white balance, per-channel refinement, flat selection, compact controls and replay")

    # Only the two spans at a corner should lose their shared tangent.
    # With a red control at (64,192), input 32 maps to 115 or exactly 96.
    def choose_corner():
        expect(button("Corner")).to_be_disabled()
        click("Add point")
        nib_value("Curve input",64/255)
        nib_value("Curve output",192/255)
        expect_red((180,240,115,115))
        expect(button("Corner")).to_have_attribute("aria-pressed","false")
        click("Corner")
        expect_red((180,240,96,96))
        expect(button("Corner")).to_have_attribute("aria-pressed","true")

    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Adjust","Curves","Red")
    choose_corner()
    click("Smooth")
    expect(button("Corner")).to_be_disabled()
    click("Smooth","Prev")
    expect(button("Corner")).to_be_disabled()
    click("Next")
    expect(button("Corner")).to_have_attribute("aria-pressed","true")
    capture("curve-corner")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ("Corner","Curve input","Curve output"):
        expect(button(label)).to_be_in_viewport()
        box = button(label).bounding_box()
        assert min(box["width"],box["height"]) >= 44
    click("Corner")
    expect(button("Corner")).to_have_attribute("aria-pressed","false")
    click("Corner")
    expect(button("Corner")).to_have_attribute("aria-pressed","true")
    capture("curve-corner-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,96,96))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,96,96))
    click("Undo")
    expect_red((180,240,32,32))
    click("Layers, layer 2","Effects","Curves","Edit","Red")
    choose_corner()
    click("Done","Apply")
    reload()
    expect_red((180,240,96,96))
    load(export("fx-corner",MIXED_EDITABLE),"Pixels · Layer 2")
    click("Layers, layer 2","Effects 1","Edit","Red","Next")
    expect(button("Corner")).to_have_attribute("aria-pressed","true")
    click("Corner")
    expect_red((180,240,115,115))
    click("Reset")
    expect(button("Corner")).to_be_disabled()
    expect_red((180,240,32,32))
    click("Cancel")
    expect_red((180,240,96,96))
    print("Passed individual curve corners, compact controls, adjustment, FX, undo and editable SVG")

    # The graph edits only its channel. Pen cancel restores both the selected
    # point and the previous preview. Apply stores exact pixels in the journal.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Curves","Red")
    expect(button("Smooth")).to_have_attribute("aria-pressed","true")
    expect(button("Curve input")).to_be_disabled()
    expect(button("Delete point")).to_be_disabled()

    def curve_drag(pointer,stop):
        page.locator("canvas").evaluate("""(canvas,[pointer,stop]) => {
            for (const [type,x,y] of [["pointerdown",311,611],["pointermove",283,553],[stop,283,553]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:pointer,pointerId:47,
                    clientX:x,clientY:y,button:0,buttons:type===stop?0:1,pressure:.5}));
            }
        }""",[pointer,stop])

    curve_drag("pen","pointercancel")
    expect(button("Delete point")).to_be_disabled()
    expect_red((180,240,32,32))
    curve_drag("touch","pointerup")
    expect(button("Delete point")).to_be_enabled()
    expect_red((180,240,86,86))
    click("Delete point")
    expect_red((180,240,32,32))
    curve_drag("pen","pointerup")
    expect(button("Delete point")).to_be_enabled()
    expect_red((180,240,86,86))
    click("Prev","Next")
    nib_value("Curve input",32/255)
    nib_value("Curve output",160/255)
    expect_red((180,240,160,160),(242,240,32,32))
    capture("pixel-curves")
    click("RGB","Smooth","Add point")
    expect(button("Smooth")).to_have_attribute("aria-pressed","false")
    nib_value("Curve input",160/255)
    nib_value("Curve output",80/255)
    expect_red((180,240,80,80),(242,240,32,32))
    click("Reset")
    expect_red((180,240,160,160))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Red","Next")
    expect(page.get_by_text("Output 160",exact=True)).to_be_visible()
    capture("pixel-curves-compact")
    click("Delete point","Add point")
    nib_value("Curve input",32/255)
    nib_value("Curve output",140/255)
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,140,140))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,140,140),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,140,140))
    click("Pixel brush","Adjust","Curves","Add point")
    nib_value("Curve output",0)
    expect_red((180,240,0,13))
    page.keyboard.press("Escape")
    expect_red((180,240,140,140))
    print("Passed Curves graph input, channel composition, selected pixels, cancellation, replay and undo")

    # Both filters read the committed layer across tile boundaries.
    # The opaque and translucent stripes meet at x=256.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Adjust","Blur")
    expect(button("Apply")).to_be_enabled()
    capture("blur-wide")
    expect_red((255,240,117,123),(250,240,32,32),(384,450,245,249))
    nib_value("Adjustment amount",0)
    expect_red((255,240,32,32),(384,450,253,255))
    nib_value("Adjustment amount",1)
    expect_red((250,240,86,108))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Apply")).to_be_enabled()
    capture("blur-compact")
    click("Sharpen")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((255,240,0,0),(254,240,10,12),(250,240,32,32))
    nib_value("Adjustment amount",1)
    expect_red((254,240,0,0))
    click("Cancel")
    expect_red((254,240,32,32))
    for effect, low, high in [("Blur",117,123),("Sharpen",0,0)]:
        click("Adjust",effect)
        expect_red((255,240,low,high))
        click("Apply")
        expect(button("Adjust")).to_be_enabled()
        reload()
        expect_red((255,240,low,high))
        click("Undo")
        expect_red((255,240,32,32))
        click("Redo")
        expect_red((255,240,low,high))
        click("Undo","Pixel brush")
    print("Passed blur and sharpen preview, compact controls, cancellation, undo and replay")

    # In the opaque stripe, widening the window reaches beyond the
    # original two-pixel halo. Changing one slider must retain the other.
    click("Adjust","Sharpen")
    expect_red((250,240,32,32),(254,240,10,12))
    nib_value("Sharpen radius",0)
    expect_red((254,240,32,32),(255,240,0,0))
    nib_value("Sharpen radius",1)
    expect_red((244,240,15,17),(250,240,0,0))
    nib_value("Adjustment amount",0.25)
    expect_red((244,240,23,25),(250,240,12,14))
    capture("sharpen-radius-wide")
    click("Original")
    expect_red((250,240,32,32))
    click("Preview")
    expect_red((250,240,12,14))
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ["Adjustment amount","Sharpen radius","Apply","Cancel"]:
        control = button(label)
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    nib_value("Sharpen radius",0)
    nib_value("Sharpen radius",1)
    capture("sharpen-radius-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((244,240,23,25),(250,240,12,14))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((244,240,23,25),(250,240,12,14))
    click("Undo")
    expect_red((250,240,32,32))
    click("Redo")
    expect_red((250,240,12,14))
    click("Undo","Pixel brush","Adjust","Sharpen")
    expect_red((250,240,32,32),(254,240,10,12))
    click("Blur")
    expect(button("Sharpen radius")).to_have_count(0)
    click("Cancel")
    expect_red((254,240,32,32))
    print("Passed independent sharpen strength and radius, comparison, compact controls and replay")

    # Same edge and same radius. More weight at the center narrows
    # the halo without changing opacity. Both sliders retain the kernel.
    click("Adjust","Sharpen")
    expect(button("Gaussian")).to_have_attribute("aria-pressed","false")
    click("Gaussian")
    expect_red((254,240,26,28),(255,240,0,0))
    nib_value("Sharpen radius",1)
    expect_red((250,240,14,16))
    nib_value("Adjustment amount",0.25)
    expect_red((244,240,30,32),(250,240,23,25))
    click("Gaussian")
    expect_red((244,240,23,25),(250,240,12,14))
    click("Gaussian","Original")
    expect_red((250,240,32,32))
    click("Preview")
    expect_red((250,240,23,25))
    capture("unsharp-wide")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ["Adjustment amount","Sharpen radius","Gaussian","Apply","Cancel"]:
        control = button(label)
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    expect(button("Gaussian")).to_have_attribute("aria-pressed","true")
    click("Gaussian","Gaussian")
    capture("unsharp-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((244,240,30,32),(250,240,23,25))
    click("Undo")
    expect_red((250,240,32,32))
    click("Redo")
    expect_red((250,240,23,25))
    click("Undo","Pixel brush")
    print("Passed Gaussian sharpening, strength, radius, comparison, compact controls, undo and replay")

    # Sample the Gaussian transition composited over the canvas.
    # Editing the radius must retain that choice.
    click("Adjust","Blur")
    expect(button("Gaussian")).to_have_attribute("aria-pressed","false")
    click("Gaussian")
    expect(button("Gaussian")).to_have_attribute("aria-pressed","true")
    expect_red((253,240,42,48),(254,240,66,72),(255,240,104,110))
    click("Original")
    expect_red((255,240,32,32))
    click("Preview")
    nib_value("Adjustment amount",1)
    expect_red((250,240,63,69),(255,240,120,126))
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Gaussian")).to_have_attribute("aria-pressed","true")
    for label in ["Adjustment amount","Gaussian","Apply","Cancel"]:
        control = button(label)
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    capture("gaussian-compact")
    click("Gaussian")
    expect(button("Gaussian")).to_have_attribute("aria-pressed","false")
    click("Gaussian")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    nib_value("Adjustment amount",0.25)
    expect_red((253,240,42,48),(254,240,66,72),(255,240,104,110))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((253,240,42,48),(254,240,66,72),(255,240,104,110))
    click("Undo")
    expect_red((255,240,32,32))
    click("Redo")
    expect_red((255,240,104,110))
    click("Undo","Pixel brush","Adjust","Blur")
    expect(button("Gaussian")).to_have_attribute("aria-pressed","false")
    click("Gaussian","Sharpen")
    expect(button("Gaussian")).to_have_attribute("aria-pressed","false")
    click("Cancel")
    expect_red((255,240,32,32))
    print("Passed Gaussian radius, cross-tile opacity, comparison, compact controls, replay and undo")

    # At 64x the center stripe lies far from the first stored tile.
    bars = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
            +png_chunk(b"IDAT",zlib.compress((b"\0"+(bg+bytes.fromhex("e02040ff"))*512)*652))
            +png_chunk(b"IEND"))
    load(PAIR)
    click("Layers, layer 1")
    place_png(bars)
    click("Layers, layer 2","Zoom")
    button("Zoom percent").fill("6400")
    click("Apply")
    expect(button("Fit")).to_be_visible()
    expect_red((544,414,32,32),(608,414,224,224))
    click("Pixel brush","Adjust","Blur")
    expect_red((544,414,116,119),(608,414,137,140))
    click("Gaussian")
    expect_red((544,414,126,130),(608,414,126,130))
    click("Sharpen")
    expect_red((544,414,0,0),(608,414,255,255))
    click("Cancel")
    expect_red((544,414,32,32),(608,414,224,224))
    click("Adjust","Blur","Gaussian","Apply")
    expect(button("Adjust")).to_be_enabled()
    click("Fit")
    expect_red((544,414,126,130),(24,100,126,130),(991,675,126,130))
    reload()
    expect_red((544,414,126,130),(24,100,126,130),(991,675,126,130))
    click("Undo")
    expect_red((544,414,32,32),(24,100,32,32),(991,675,224,224))
    print("Passed high zoom filter previews, cancellation, offscreen pixels, reload and undo")

    # A portrait JPEG rotated by Exif must fill the landscape page at 1:1.
    import jpeg_fixtures as jpeg
    portrait = jpeg.source(652,1024,2,2,3,7)
    baseline = jpeg.SOI+jpeg.exif(6,">")+jpeg.profile()+portrait[2:]

    def choose_jpeg(data, place=False):
        if not place:
            click(FILES)
        with page.expect_file_chooser() as chooser:
            click("+ Image" if place else "Open artwork")
        assert "image/jpeg" in chooser.value.element.get_attribute("accept").split(",")
        chooser.value.set_files(dict(name="Portrait.jpg",mimeType="image/jpeg",buffer=data))

    scans = jpeg.progressive(652,1024,2,2,3,7)
    progressive = jpeg.SOI+jpeg.exif(6,">")+jpeg.profile()+scans[2:]
    for name, oriented, damaged in [
            ("jpeg-open",baseline,portrait.replace(b"\xff\xc0",b"\xff\xc2",1)),
            ("jpeg-progressive-open",progressive,progressive[:-5]+jpeg.EOI)]:
        load(PAIR)
        prior = export()
        click("Layers, layer 1")
        choose_jpeg(oriented,True)
        expect(button("Pixel brush")).to_be_enabled()
        expect_red((180,240,183,183),(955,480,76,76))
        click("Red")
        drag(120,240,250,240)
        expect_red((180,240,210,210))
        reload()
        expect_red((180,240,210,210),(955,480,76,76))
        click("Undo")
        expect_red((180,240,183,183))
        click("Undo")
        assert export() == prior
        click("Layers, layer 1")
        choose_jpeg(damaged,True)
        expect(page.get_by_text("Could not add this image.",exact=False)).to_be_visible()
        page.reload()
        expect(button("Redo")).to_be_enabled()
        assert export() == prior
        with page.expect_navigation():
            choose_jpeg(oriented)
        expect(button("Pixel brush")).to_be_enabled()
        expect(button("Undo")).to_be_disabled()
        expect_red((180,240,183,183),(955,480,76,76))
        capture(name)
        choose_jpeg(damaged)
        expect(page.get_by_text("Cannot import this image.",exact=False)).to_be_visible()
        page.reload()
        expect_red((180,240,183,183),(955,480,76,76))
    print("Passed baseline and progressive JPEG placement, Exif rotation, open, paint, replay, undo and rejected imports")

    # Local retouch evaluates the pre-stroke tone, even on a return pass.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Retouch")
    expect(button("Dodge")).to_have_attribute("aria-pressed","true")
    expect(button("Pixel brush opacity")).to_be_hidden()
    nib_value("Brush diameter",math.sqrt(48/255))
    nib_value("Exposure",1)
    expect(page.get_by_text("Dodge · Midtones · 100%",exact=True)).to_be_visible()
    page.mouse.move(60,240)
    page.mouse.down()
    page.mouse.move(220,240,steps=6)
    page.mouse.move(60,240,steps=6)
    expect_red((120,240,140,140))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((120,240,32,32))
    drag(60,240,220,240)
    expect_red((120,240,140,140))
    click("Burn","Midtones")
    # All of the blue pixels are below the highlights band.
    drag(60,305,220,305)
    expect_red((120,305,32,32))
    capture("pixel-tones")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Highlights")).to_be_enabled()
    capture("pixel-tones-compact")
    click("Highlights")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Rectangle")
    drag(90,270,180,340)
    drag(60,305,220,305)
    expect_red((65,305,32,32),(120,305,16,16),(210,305,32,32))
    click("Retouch")
    expect(button("Pixel brush opacity")).to_be_enabled()
    reload()
    expect_red((120,240,140,140),(120,305,16,16))
    click("Undo")
    expect_red((120,240,140,140),(120,305,32,32))
    click("Undo")
    expect_red((120,240,32,32))
    click("Redo","Redo")
    expect_red((120,240,140,140),(120,305,16,16))
    print("Passed dodge and burn, tonal ranges, selection, compact controls, cancellation and replay")

    # Local focus brushes straddle a tile seam between opaque and half-alpha
    # pixels. A return pass must read the same original neighborhood.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Retouch","Blur")
    expect(button("Midtones")).to_be_hidden()
    nib_value("Brush diameter",math.sqrt(48/255))
    nib_value("Strength",1)
    expect(page.get_by_text("Blur · 100%",exact=True)).to_be_visible()
    page.mouse.move(200,240)
    page.mouse.down()
    page.mouse.move(310,240,steps=6)
    page.mouse.move(200,240,steps=6)
    # Mean straight red = 80, alpha = 204, over the red 235 vector.
    blurred = (255,240,109,113)
    expect_red(blurred,(253,240,32,32),(255,305,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((255,240,32,32))
    drag(200,240,310,240)
    expect_red(blurred)
    click("Sharpen")
    expect(button("Sharpen")).to_have_attribute("aria-pressed","true")
    drag(200,305,310,305)
    sharp = (255,305,0,0)
    expect_red(blurred,sharp,(253,305,32,32))
    capture("pixel-focus")
    click("Dodge")
    expect(button("Midtones")).to_be_enabled()
    reload()
    expect_red(blurred,sharp)
    click("Undo")
    expect_red(blurred,(255,305,32,32))
    click("Undo")
    expect_red((255,240,32,32))
    click("Redo","Redo")
    expect_red(blurred,sharp)
    print("Passed local blur and sharpening, edge coverage, cancel, undo and replay")

    # Carry opaque blue over the translucent stripe, across a tile seam.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Retouch","Smudge")
    expect(button("Smudge")).to_have_attribute("aria-pressed","true")
    expect(button("Midtones")).to_be_hidden()
    nib_value("Brush diameter",math.sqrt(32/255))
    nib_value("Rate",0)
    drag(180,240,340,240)
    untouched = (315,240,228,231)
    carried = (315,240,32,32)
    expect_red(untouched)
    nib_value("Rate",1)
    page.mouse.move(180,240)
    page.mouse.down()
    page.mouse.move(340,240,steps=7)
    expect_red(carried)
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red(untouched)
    drag(180,240,340,240)
    expect_red(carried,(315,305,228,231))
    capture("pixel-smudge")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    click("Blur")
    expect(button("Strength")).to_be_enabled()
    click("Smudge")
    expect(page.get_by_text("Smudge · 100%",exact=True)).to_be_visible()
    capture("pixel-smudge-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    reload()
    expect_red(carried)
    click("Undo")
    expect_red(untouched)
    click("Redo")
    expect_red(carried)
    print("Passed smudge rate, cancellation, pickup across tiles, compact controls, undo and replay")

    # Empty pickup would clear the stripe. No erase protects it, but still
    # lets the blue pickup cover empty space beyond the stripe.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Red","Pixel brush","Retouch","Smudge")
    nib_value("Brush diameter",math.sqrt(32/255))
    nib_value("Rate",1)
    expect(button("No erase")).to_have_attribute("aria-pressed","false")
    page.mouse.move(460,240)
    page.mouse.down()
    page.mouse.move(180,240,steps=5)
    expect_red((315,240,235,235),(210,240,28,28))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red(untouched)
    click("No erase")
    expect(button("No erase")).to_have_attribute("aria-pressed","true")
    drag(460,240,180,240)
    expect_red(untouched,(210,240,32,32))
    drag(180,240,460,240)
    expect_red(carried,(423,240,32,32))
    click("Undo")
    expect_red(untouched,(423,240,235,235))
    click("Pixel brush","Retouch","Smudge")
    nib_value("Rate",0)
    nib_value("Smudge flow",0.5)
    page.mouse.click(180,240)
    expect_red((180,240,121,121))
    click("Blur")
    expect(button("Smudge flow")).to_be_hidden()
    click("Smudge")
    expect(button("No erase")).to_have_attribute("aria-pressed","true")
    check_close([float(button("Smudge flow").input_value())],[0.5])
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(page.get_by_text("Smudge · Rate 0% · Flow 50%",exact=True)).to_be_visible()
    capture("pixel-smudge-flow")
    nib_value("Smudge flow",1)
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    drag(180,240,460,240)
    expect_red((180,240,210,210),(423,240,210,210))
    reload()
    expect_red((180,240,210,210),(423,240,210,210))
    click("Undo")
    expect_red((180,240,121,121),(423,240,235,235))
    click("Redo")
    expect_red((423,240,210,210))
    print("Passed Smudge flow, no erase, tap, gap coverage, compact controls and replay")

    # The clone source belongs to the active plane. Cancellation before
    # the first accepted stroke must not establish the aligned offset.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Pixel brush","Clone","Aligned")
    page.mouse.click(50,240)
    expect(page.get_by_text("Choose a point on the layer",exact=True)).to_be_visible()
    page.mouse.click(300,240)
    page.mouse.click(300,240)  # An identical dab must leave alignment unset.
    expect(button("Source")).to_have_attribute("aria-pressed","false")
    page.mouse.move(560,240)
    page.mouse.down()
    page.mouse.move(590,240)
    expect_red((573,240,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((573,240,253,255))
    page.mouse.click(660,240)
    expect_red((660,240,32,32))
    page.mouse.click(760,240)
    expect_red((760,240,236,242))
    click("Aligned")
    page.mouse.click(830,240)
    expect_red((830,240,32,32))
    click("Source")
    page.mouse.click(400,240)
    page.mouse.click(200,240)
    expect_red((200,240,127,129))
    click("Source")
    page.mouse.click(265,240)
    click("Rectangle")
    drag(560,280,645,350)
    drag(530,315,675,315)
    expect_red((553,315,253,255),(610,315,32,32),(664,315,253,255))
    capture("clone-selection")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Aligned")).to_be_enabled()
    capture("clone-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo")
    expect_red((610,315,253,255),(660,240,32,32))
    click("Redo")
    reload()
    expect_red((610,315,32,32),(660,240,32,32),(760,240,236,242),(200,240,127,129))
    click("Pixel brush")
    expect(button("Clone")).to_have_attribute("aria-pressed","false")
    print("Passed clone source, reset, alignment, cancellation, selection, alpha, undo and replay")

    # At 200% spacing, a 31 px tip repeats the blue source every 62 px.
    # A moving source would reach the red stripe by the second impression.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Pixel brush","Clone","Aligned")
    page.mouse.click(310,240)
    page.mouse.click(550,320)
    click("Fixed")
    expect(button("Aligned")).to_be_disabled()
    expect(button("Aligned")).to_have_attribute("aria-pressed","false")
    nib_value("Brush diameter",math.sqrt(30/255))
    nib_value("Brush spacing",1)
    page.mouse.move(560,240)
    page.mouse.down()
    page.mouse.move(755,240,steps=4)
    stamps = [(x,240,32,32) for x in (560,622,684,746)]
    gaps = [(x,240,253,255) for x in (591,653,715)]
    expect_red(*stamps,*gaps)
    capture("fixed-clone")
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((622,240,253,255))
    drag(560,240,755,240)
    expect_red(*stamps,*gaps)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Fixed")).to_have_attribute("aria-pressed","true")
    expect(button("Brush spacing")).to_be_enabled()
    capture("fixed-clone-compact")
    click("Exact")
    expect(button("Aligned")).to_be_enabled()
    expect(button("Brush spacing")).to_be_hidden()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo")
    expect_red((622,240,253,255),(550,320,32,32))
    click("Redo")
    reload()
    expect_red(*stamps,*gaps)
    print("Passed fixed clone anchor, spacing, alignment reset, moved layer, compact, cancel, undo and replay")

    # Copy from a locked, moved layer to an independent transparent layer.
    # Hide the source to distinguish a registered dab from a visual no-op.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Layers, layer 2","Lock","+ Pixels","Pixel brush","Clone")
    expect(button("Registered")).to_be_disabled()
    click("From this layer")
    expect(button("Raw layer 2")).to_be_enabled()
    page.mouse.click(50,240)
    expect(page.get_by_text("Choose a point on the layer",exact=True)).to_be_visible()
    click("Aligned")
    page.mouse.click(300,240)
    page.mouse.move(560,240)
    page.mouse.down()
    page.mouse.move(610,240)
    expect_red((580,240,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((580,240,253,255))
    page.mouse.click(660,240)
    page.mouse.click(760,240)
    expect_red((660,240,32,32),(760,240,236,242))
    click("Registered")
    expect(button("Source")).to_have_attribute("aria-pressed","false")
    expect(button("Aligned")).to_have_attribute("aria-pressed","false")
    page.mouse.click(300,240)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Registered")).to_have_attribute("aria-pressed","true")
    capture("clone-registered-compact")
    click("Source")
    expect(button("Registered")).to_have_attribute("aria-pressed","false")
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    click("Registered","Fixed")
    expect(button("Registered")).to_be_hidden()
    expect(button("Raw layer 2")).to_be_enabled()
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    click("Exact")
    expect(button("Registered")).to_be_enabled()
    expect(button("Registered")).to_have_attribute("aria-pressed","false")
    click("Raw layer 2")
    expect(button("From this layer")).to_be_enabled()
    expect(button("Registered")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo","Redo")
    reload()
    click("Layers, layer 3","↓","Hide","Layers, layer 2")
    expect_red((300,240,32,32),(200,240,28,28),(660,240,32,32),(760,240,236,242))
    capture("clone-registered-destination")
    print("Passed cross-layer aligned and registered clone, source reset, cancel, compact and replay")

    # Fixed keeps the point in the moved source layer while the spaced
    # marks land on a separate, initially transparent layer.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Layers, layer 2","Lock","+ Pixels","Pixel brush","Clone","Fixed","From this layer")
    page.mouse.click(310,240)
    nib_value("Brush diameter",math.sqrt(30/255))
    nib_value("Brush spacing",1)
    page.mouse.move(560,240)
    page.mouse.down()
    page.mouse.move(755,240,steps=4)
    expect_red(*stamps,*gaps)
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((622,240,253,255))
    drag(560,240,755,240)
    expect_red(*stamps,*gaps)
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Raw layer 2")).to_be_in_viewport(ratio=1)
    expect(button("Brush spacing")).to_be_in_viewport(ratio=1)
    capture("fixed-clone-layer-compact")
    click("Raw layer 2")
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo")
    expect_red((622,240,253,255))
    click("Redo")
    reload()
    click("Layers, layer 3","↓","Hide","Layers, layer 2")
    expect_red(*stamps,*gaps,(200,240,28,28))
    capture("fixed-clone-layer-destination")
    print("Passed cross-layer Fixed Clone, spacing, cancel, compact, undo and recovery")

    # A trapezoid halves the source step at y=300 relative to y=190.
    # The moved layer changes from opaque blue to translucent red at x=356.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Pixel brush","Clone","Perspective","Aligned")
    expect(button("Source")).to_be_disabled()
    for xy in [(140,150),(900,150),(330,280),(710,280)]:
        page.mouse.click(*xy)
    expect(page.get_by_text("Choose a convex surface in order around its edge",exact=True)).to_be_visible()
    for xy in [(140,150),(900,150),(710,280),(330,280)]:
        page.mouse.click(*xy)
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    page.mouse.click(300,430)
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    page.mouse.click(310,300)
    expect(button("Source")).to_have_attribute("aria-pressed","false")
    capture("perspective-source")
    page.mouse.click(540,430)
    expect(page.get_by_text("Choose both points on the visible side of the surface",exact=True)).to_be_visible()
    page.mouse.move(680,190)
    page.mouse.down()
    page.mouse.move(710,190)
    expect_red((692,190,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((692,190,253,255))
    page.mouse.move(560,190)
    page.mouse.down()
    page.mouse.move(630,190)
    expect_red((620,190,32,32))
    capture("perspective-paint")
    page.mouse.up()
    page.mouse.click(730,190)
    expect_red((730,190,236,242))
    click("Aligned")
    page.mouse.click(820,190)
    expect_red((820,190,32,32))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("perspective-compact")
    click("Redraw")
    expect(button("Source")).to_be_disabled()
    click("Heal","Exact")
    expect(button("Perspective")).to_have_attribute("aria-pressed","false")
    expect(button("Redraw")).to_have_count(0)
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo")
    expect_red((820,190,253,255),(620,190,32,32))
    click("Redo")
    reload()
    expect_red((620,190,32,32),(730,190,236,242),(820,190,32,32))
    print("Passed Perspective Clone grid, horizon, moved layer, alignment, cancel, compact and replay")

    # Project from a moved, locked source onto a separate pixel layer.
    # The source color boundary is at x=356. The trapezoid puts the
    # destination boundary near x=650, not x=606 as with Exact.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Layers, layer 2","Lock","+ Pixels","Pixel brush","Clone")
    click("From this layer","Registered","Perspective")
    expect(button("Registered")).to_have_count(0)
    expect(button("Raw layer 2")).to_be_enabled()
    expect(button("Source")).to_be_disabled()
    for xy in [(140,150),(900,150),(710,280),(330,280)]:
        page.mouse.click(*xy)
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    page.mouse.click(50,300)
    expect(page.get_by_text("Choose a point on the layer",exact=True)).to_be_visible()
    page.mouse.click(310,300)
    click("Aligned")
    page.mouse.move(680,190)
    page.mouse.down()
    page.mouse.move(710,190)
    expect_red((692,190,32,32))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((692,190,253,255))
    drag(560,190,630,190)
    page.mouse.click(730,190)
    expect_red((620,190,32,32),(730,190,236,242))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Raw layer 2")).to_be_in_viewport(ratio=1)
    capture("clone-projected-compact")
    click("Raw layer 2")
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    expect(button("Aligned")).to_have_attribute("aria-pressed","false")
    click("From this layer","Redraw")
    expect(button("Source")).to_be_disabled()
    expect(button("Raw layer 2")).to_be_enabled()
    click("Heal")
    expect(button("Raw layer 2")).to_be_enabled()
    click("Raw layer 2","Exact")
    expect(button("From this layer")).to_be_enabled()
    expect(button("Registered")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo")
    expect_red((620,190,32,32),(730,190,253,255))
    click("Redo")
    reload()
    click("Layers, layer 3","↓","Hide","Layers, layer 2")
    expect_red((200,240,28,28),(620,190,32,32),(730,190,236,242))
    capture("clone-projected-destination")
    print("Passed cross-layer Perspective Clone, grid, cancel, alignment, undo and recovery")

    # Heal transfers the sampled detail relative to the surrounding light.
    # Layer coordinates differ from page coordinates after the move.
    load(PAIR)
    click("Layers, layer 1")
    texture = bytearray((bytes.fromhex("303030ff")*256+bytes.fromhex("a0a0a0ff")*768)*652)
    for cx,value in [(100,80),(180,32),(360,0),(440,0),(520,0),(600,0)]:
        for y in range(182,187):
            for x in range(cx-2,cx+3):
                pos = (y*1024+x)*4
                texture[pos:pos+3] = bytes([value])*3
    rows = b"".join(b"\0"+texture[y*4096:(y+1)*4096] for y in range(652))
    heal_image = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
                  +png_chunk(b"IDAT",zlib.compress(rows))+png_chunk(b"IEND"))
    place_png(heal_image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Pixel brush","Clone","Heal","Aligned")
    expect(button("Heal")).to_have_attribute("aria-pressed","true")
    expect(button("Exact")).to_have_attribute("aria-pressed","false")
    page.mouse.click(200,240)
    page.mouse.move(540,240)
    page.mouse.down()
    expect_red((540,240,192,192))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((540,240,0,0))
    page.mouse.click(460,240)
    expect_red((460,240,192,192),(465,240,160,160))
    page.mouse.click(540,240)
    expect_red((540,240,144,144))
    click("Aligned","Exact")
    page.mouse.click(620,240)
    expect_red((620,240,80,80))
    click("Heal","Rectangle")
    drag(701,204,780,290)
    page.mouse.click(700,240)
    click("Deselect")
    expect_red((700,240,0,0),(702,240,192,192))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Heal")).to_be_enabled()
    capture("heal-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo")
    expect_red((702,240,0,0))
    click("Redo")
    reload()
    expect_red((460,240,192,192),(540,240,144,144),(620,240,80,80),(700,240,0,0),(702,240,192,192))
    print("Passed Heal lighting, layer offset, alignment, Exact, cancel, selection, compact, undo and replay")

    # Heal between independently positioned images. Both copies have
    # identical pixels, but the source detail is 100 px farther right.
    load(PAIR)
    click("Layers, layer 1")
    place_png(heal_image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Layers, layer 2","Lock")
    place_png(heal_image)
    click("Pixel brush","Clone","From this layer","Registered","Heal")
    expect(button("Raw layer 2")).to_be_enabled()
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    expect(button("Registered")).to_be_hidden()
    page.mouse.click(200,240)
    click("Aligned")
    page.mouse.move(440,240)
    page.mouse.down()
    expect_red((440,240,192,192))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((440,240,0,0))
    page.mouse.click(360,240)
    page.mouse.click(440,240)
    expect_red((360,240,192,192),(365,240,160,160),(440,240,144,144))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Raw layer 2")).to_be_in_viewport(ratio=1)
    expect(button("Aligned")).to_have_attribute("aria-pressed","true")
    capture("heal-layer-compact")
    click("Raw layer 2")
    expect(button("Source")).to_have_attribute("aria-pressed","true")
    expect(button("Aligned")).to_have_attribute("aria-pressed","false")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Undo")
    expect_red((360,240,192,192),(440,240,0,0))
    click("Redo")
    reload()
    expect_red((360,240,192,192),(440,240,144,144))
    click("Layers, layer 3","Hide","Layers, layer 3")
    expect_red((200,240,80,80),(280,240,32,32),(460,240,0,0))
    print("Passed cross-layer Heal, moved texture, alignment, cancellation, compact, undo and recovery")

    # A copy keeps page registration and contains only the selected pixels.
    # More than one frame of nonempty tiles guarantees a cancellation point.
    load(PAIR)
    click("Layers, layer 1")
    solid = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
             +png_chunk(b"IDAT",zlib.compress((b"\0"+bg*1024)*652))+png_chunk(b"IEND"))
    place_png(solid)
    click("Pixel brush","Ellipse")
    drag(120,180,770,460)
    page.evaluate("""() => {
        window.copyStopped=false;
        const observer=new MutationObserver(() => {
            const stop=document.querySelector('[title="Cancel copy"]');
            if (stop) {
                observer.disconnect();
                stop.click();
                window.copyStopped=true;
            }
        });
        observer.observe(document.body,{childList:true,subtree:true});
    }""")
    click("Copy to layer")
    page.wait_for_function("window.copyStopped")
    expect(button("Layers, layer 2")).to_be_enabled()
    click("Undo")
    expect(button("Layers, layer 1")).to_be_enabled()

    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Pixel brush","Rectangle")
    drag(540,180,835,338)
    click("Copy to layer")
    expect(page.get_by_text("No pixels in the selection",exact=True)).to_be_visible()
    expect(button("Layers, layer 2")).to_be_enabled()
    click("Rectangle")
    drag(170,180,445,335)
    capture("copy-selection")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Copy to layer")).to_be_enabled()
    capture("copy-selection-compact")
    click("Copy to layer")
    expect(button("Layers, layer 3")).to_be_enabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((410,240,225,228),(460,240,228,231))
    click("Undo")
    expect_red((410,240,228,231))
    click("Redo","Move layer")
    drag(260,240,660,240)
    click("Move layer")
    expect_red((560,240,253,255),(610,240,32,32),(860,240,253,255),(610,390,253,255))
    click("Pixel brush","Deselect","Pixel brush","Red")
    drag(580,240,720,240)
    expect_red((610,240,210,210),(210,240,32,32))
    reload()
    expect_red((560,240,253,255),(610,240,210,210),(210,240,32,32),(860,240,253,255))
    click("Undo")
    expect_red((610,240,32,32))
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    expect_red((560,240,253,255),(610,240,32,32),(210,240,32,32),(860,240,253,255))
    print("Passed selection copy, empty area, cancel, compact, independent edits, history and replay")

    # A 256 by 128 target crossing partial tile rows and columns.
    target_row = b"\0"+bg*121+bytes.fromhex("ec2080ff")*256+bg*647
    channel_bg = b"\0"+bg*1024
    channel_art = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
                   +png_chunk(b"IDAT",zlib.compress(channel_bg*150+target_row*128+channel_bg*374))
                   +png_chunk(b"IEND"))
    load(PAIR)
    click("Layers, layer 1")
    place_png(channel_art)
    expect_red((140,240,236,236),(512,382,32,32))
    click("Pixel brush","By color")
    nib_value("Selection threshold",0)
    page.mouse.click(140,240)
    expect(button("Mask")).to_have_attribute("aria-pressed","true")
    click("Mask","Pixel brush")
    before_channel = export(title=MIXED_EDITABLE)
    click("Layers, layer 2","Zoom","Fit selection")
    expect_red((512,382,236,236),(512,100,32,32))
    click("Layers, layer 2","Zoom")
    expect(button("Zoom percent")).to_have_value("400")
    click("Fit page")
    expect_red((512,382,32,32))
    page.keyboard.press("3")
    expect_red((512,382,236,236))
    click("Fit")
    assert export(title=MIXED_EDITABLE) == before_channel
    click("Layers, layer 2","Save selection")
    expect(button("Recall")).to_be_enabled()
    reload()
    click("Layers, layer 2","Recall","Mask","Pixel brush")
    click("Layers, layer 2","Zoom","Fit selection")
    expect_red((512,382,236,236),(512,100,32,32))
    click("Fit","Pixel brush","Invert","Layers, layer 2","Zoom")
    expect(button("Fit selection")).to_be_disabled()
    click("Fit page")
    print("Passed tight color selection framing, shortcut and saved channel replay")

    click("Layers, layer 2","Recall","Mask","Pixel brush")
    # Move the source under the fixed page selection before cropping.
    click("Move layer")
    drag(180,240,240,240)
    expect_red((150,240,32,32),(410,240,236,236))
    click("Crop")
    expect(button("Apply transform")).to_be_enabled()
    kept_channel = ((150,240,32,32),(200,240,236,236),(410,240,235,235),(210,400,253,255))
    expect_red(*kept_channel)
    click("Cancel transform")
    expect_red((410,240,236,236),(210,400,32,32))
    click("Crop","Apply transform")
    expect_red(*kept_channel)
    reload()
    expect_red(*kept_channel)
    click("Undo")
    expect_red((410,240,236,236),(210,400,32,32))
    click("Redo")
    expect_red(*kept_channel)
    print("Passed channel crop preview, page registration, cancel, recovery and undo")

    # Frame a moved bitmap without resampling it, then a page-space guide.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Scale","Apply transform")
    expect(button("Move layer")).to_be_visible()
    drag(320,320,370,320)
    click("Move layer")
    expect_red((280,310,235,235),(340,310,32,32))
    before_focus = export(title=MIXED_EDITABLE)
    click("Layers, layer 2","Zoom")
    expect(button("Fit selection")).to_be_disabled()
    click("Fit layer")
    expect_red((110,310,32,32),(250,310,32,32))
    click("Layers, layer 2","Zoom")
    expect(button("Zoom percent")).to_have_value("200")
    click("Pan","Previous","Done")
    expect_red((280,310,235,235),(340,310,32,32))
    assert export(title=MIXED_EDITABLE) == before_focus
    click("Pixel brush","Rectangle")
    drag(320,300,400,360)
    nib_value("Feather radius",.25)
    click("Layers, layer 2","Zoom","Fit selection")
    expect_red((512,382,32,32))
    click("Layers, layer 2","Zoom")
    expect(button("Zoom percent")).to_have_value("708.7")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ("Fit page","Fit layer","Fit selection"):
        expect(button(label)).to_be_in_viewport()
    capture("fit-subject-compact")
    click("Fit page")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((280,310,235,235))
    click("Pixel brush","Invert","Layers, layer 2","Zoom")
    expect(button("Fit selection")).to_be_disabled()
    click("Fit page")
    assert export(title=MIXED_EDITABLE) == before_focus
    print("Passed framing moved layer, feathered selection, previous view, compact controls and downloads")

    # Pin keeps a chosen point fixed in the original layer. Moving the
    # pin changes registration without another resize or a history entry.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Scale","Pin")
    expect(button("Center")).to_have_attribute("aria-pressed","true")
    expect(button("Apply transform")).to_be_disabled()
    expect(button("Width in pixels")).to_be_hidden()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ("Top left","Top","Top right","Left","Center","Right","Bottom left","Bottom","Bottom right"):
        expect(button(label)).to_be_in_viewport()
    capture("scale-pin-grid")
    click("Top left")
    expect(button("Pin")).to_have_attribute("aria-pressed","true")
    capture("scale-pin-compact")
    click("Drag")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((80,100,32,32),(208,100,255,255),(80,410,255,255))
    # A fixed point has a square accent marker. Only free edges have handles.
    expect_red((4,60,183,185),(512,382,253,255))
    drag(512,382,640,464)
    expect(page.get_by_text("Preview · Scale 640 × 408",exact=True)).to_be_visible()
    expect_red((4,60,183,185),(80,100,32,32),(140,100,32,32),(80,410,32,32),(512,382,235,235))
    capture("scale-pin-corner")
    click("Pin")
    expect(button("Top left")).to_have_attribute("aria-pressed","true")
    click("Bottom right")
    expect_red((80,100,255,255),(410,320,32,32),(410,285,235,235))
    expect(button("Width in pixels")).to_have_value("640")
    capture("scale-pin-opposite")
    click("Apply transform")
    expect_red((80,100,255,255),(410,320,32,32))
    reload()
    expect_red((80,100,255,255),(410,320,32,32))
    click("Undo")
    expect_red((80,100,32,32),(410,320,235,235))
    click("Redo")
    expect_red((80,100,255,255),(410,320,32,32))
    print("Passed compact anchor grid, fixed corner, repin, apply, replay and single undo")

    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Scale","Pin","Top","Nearest","Drag")
    button("Width in pixels").fill("641")
    expect(button("Height in pixels")).to_have_value("408")
    expect_red((200,100,32,32),(180,100,255,255))
    click("Link")
    button("Height in pixels").fill("200")
    expect_red((200,100,32,32),(200,310,28,28))
    nib_value("Height",.2)
    expect(page.get_by_text("Preview · Scale 641 × 652",exact=True)).to_be_visible()
    expect_red((200,100,32,32),(200,310,32,32))
    click("100%")
    expect(button("Apply transform")).to_be_disabled()
    expect(button("Pin")).to_have_attribute("aria-pressed","true")
    click("Pin","Center")
    expect(button("Pin")).to_have_attribute("aria-pressed","false")
    click("Cancel transform")
    expect_red((80,100,32,32),(410,320,235,235))
    print("Passed fixed edge, linked and independent fields, 100%, recenter and cancel")

    # The live resize frame follows the pointer while the last completed
    # preview remains visible. A release previews the size without applying.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Scale","Drag")
    expect(button("Drag")).to_have_attribute("aria-pressed","true")
    expect(button("Apply transform")).to_be_enabled()
    width_px = button("Width in pixels")
    height_px = button("Height in pixels")
    expect_red((256,219,253,255),(192,178,28,28))
    page.mouse.move(256,219)
    page.mouse.down()
    page.mouse.move(192,178,steps=4)
    expect(page.get_by_text("Release · Scale 640 × 408",exact=True)).to_be_visible()
    expect(button("Apply transform")).to_be_disabled()
    expect(button("Link")).to_be_disabled()
    expect(width_px).to_be_disabled()
    expect(width_px).to_have_value("512")
    # The highlighted corner follows the pointer and reveals blue at its old position.
    expect_red((192,178,183,185),(256,219,32,32),(220,240,28,28),(300,240,32,32))
    capture("scale-drag-live")
    page.mouse.up()
    expect(page.get_by_text("Preview · Scale 640 × 408",exact=True)).to_be_visible()
    expect(width_px).to_have_value("640")
    expect(height_px).to_have_value("408")
    expect_red((220,240,32,32))
    click("Link")
    drag(512,178,572,198)
    expect(page.get_by_text("Preview · Scale 640 × 368",exact=True)).to_be_visible()
    expect(width_px).to_have_value("640")
    expect(height_px).to_have_value("368")

    def scale_pointer(kind, event, x, y):
        page.evaluate("""([kind,type,x,y]) => {
            const canvas = document.querySelector("canvas");
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:kind,pointerId:66,
                clientX:x,clientY:y,button:0,buttons:type==="pointerdown"||type==="pointermove"?1:0,
                pressure:.6}));
        }""",[kind,event,x,y])
    scale_pointer("pen","pointerdown",192,382)
    scale_pointer("pen","pointermove",132,382)
    expect(page.get_by_text("Release · Scale 760 × 368",exact=True)).to_be_visible()
    scale_pointer("pen","pointercancel",132,382)
    expect(button("Apply transform")).to_be_enabled()
    expect(width_px).to_have_value("640")
    scale_pointer("touch","pointerdown",192,382)
    scale_pointer("touch","pointermove",152,382)
    scale_pointer("touch","pointerup",152,382)
    expect(page.get_by_text("Preview · Scale 720 × 368",exact=True)).to_be_visible()
    expect(height_px).to_have_value("368")
    page.mouse.move(152,198)
    page.mouse.down()
    page.mouse.move(120,200)
    expect(button("Apply transform")).to_be_disabled()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    page.mouse.up()
    expect(button("Apply transform")).to_be_enabled()
    expect(width_px).to_have_value("720")
    expect(height_px).to_have_value("368")
    capture("scale-drag-compact")
    click("Drag")
    expect(button("Drag")).to_have_attribute("aria-pressed","false")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Apply transform")
    expect_red((160,240,32,32),(160,125,253,255),(300,240,32,32))
    reload()
    expect_red((160,240,32,32),(160,125,253,255),(300,240,32,32))
    click("Undo")
    expect_red((160,125,32,32),(300,240,228,231))
    click("Redo")
    expect_red((160,125,253,255),(300,240,32,32))
    print("Passed bitmap scale handles, linked corner, edge, pen cancel, touch, resize, apply and replay")

    # At a quarter turn the layer's left edge runs across the screen.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","+90°","Layers, layer 2","Move layer","Scale","Link","Drag")
    drag(512,126,532,102)
    expect(button("Width in pixels")).to_have_value("560")
    expect(button("Height in pixels")).to_have_value("326")
    expect(page.get_by_text("Preview · Scale 560 × 326",exact=True)).to_be_visible()
    expect_red((512,170,32,32),(512,90,253,255))
    capture("scale-drag-turned")
    click("Cancel transform")
    expect(button("Scale")).to_be_enabled()
    expect_red((512,90,32,32))
    print("Passed rotated resize edge and transform cancellation")

    # Exact dimensions use the original layer's aspect ratio and samples.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Scale")
    width_px = button("Width in pixels")
    height_px = button("Height in pixels")
    expect(width_px).to_have_value("512")
    expect(height_px).to_have_value("326")
    width_px.fill("777")
    expect(height_px).to_have_value("495")
    expect(page.get_by_text("Preview · Scale 777 × 495",exact=True)).to_be_visible()
    height_px.fill("501")
    expect(width_px).to_have_value("787")
    click("Link")
    width_px.fill("803")
    expect(page.get_by_text("Preview · Scale 803 × 501",exact=True)).to_be_visible()
    for bad in ("","0","2.5","-900","1048577","123456789"):
        width_px.fill(bad)
        expect(button("Apply transform")).to_be_disabled()
        expect(page.get_by_text("Width · 1–1048576 px",exact=True)).to_be_visible()
    width_px.fill("803")
    expect(button("Apply transform")).to_be_enabled()
    click("Nearest")
    expect(height_px).to_have_value("501")
    expect_red((118,145,32,32),(300,240,32,32),(300,100,255,255))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(width_px).to_be_in_viewport()
    expect(height_px).to_be_in_viewport()
    capture("scale-size-compact")
    click("Link")
    expect(height_px).to_have_value("511")
    click("100%")
    expect(width_px).to_have_value("1024")
    expect(height_px).to_have_value("652")
    expect(button("Apply transform")).to_be_disabled()
    click("Link")
    width_px.fill("803")
    height_px.fill("501")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect(page.get_by_text("Preview · Scale 803 × 501",exact=True)).to_be_visible()
    click("Apply transform")
    expect_red((118,145,32,32),(300,240,32,32),(300,100,255,255))
    reload()
    expect_red((118,145,32,32),(300,240,32,32),(300,100,255,255))
    click("Undo")
    expect_red((300,240,228,231))
    click("Redo")
    expect_red((300,240,32,32),(300,100,255,255))
    print("Passed exact sizes, link, validation, compact controls, reset, apply, replay and undo")

    # Scale both axes, reset and stretch one. At 150% width, the first
    # color boundary lands at x=128 with a fractional sample on each side.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Scale")
    expect(button("Apply transform")).to_be_enabled()
    expect(page.get_by_text("Preview · Scale 512 × 326",exact=True)).to_be_visible()
    expect_red((180,240,28,28),(300,120,253,255),(300,240,32,32),(410,240,228,231))
    click("100%")
    expect(button("Apply transform")).to_be_disabled()
    expect_red((180,240,32,32),(300,240,228,231))
    nib_value("Width",1/3)
    expect(page.get_by_text("Preview · Scale 1536 × 978",exact=True)).to_be_visible()
    click("Link")
    nib_value("Height",.2)
    expect(page.get_by_text("Preview · Scale 1536 × 652",exact=True)).to_be_visible()
    expect_red((127,100,62,70),(128,100,198,210))
    capture("pixel-scale")
    click("Nearest")
    expect(button("Apply transform")).to_be_enabled()
    expect_red((127,100,32,32),(128,100,237,242))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Apply transform")).to_be_enabled()
    capture("pixel-scale-compact")
    click("Link")
    expect(page.get_by_text("Preview · Scale 1536 × 978",exact=True)).to_be_visible()
    click("Cancel transform")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,32,32),(300,240,228,231))
    click("Scale","100%","Link","Nearest")
    nib_value("Width",1/3)
    click("Smooth","Apply transform")
    expect_red((127,100,62,70),(128,100,198,210),(610,240,253,255))
    reload()
    expect_red((127,100,62,70),(128,100,198,210))
    click("Undo")
    expect_red((180,240,32,32),(300,240,228,231))
    click("Redo")
    expect_red((127,100,62,70),(128,100,198,210))
    print("Passed scale preview, aspect link, reset, smooth and nearest sampling, compact, cancel, undo and replay")

    # A single sample should cover both halves evenly, even at 1024:1.
    halves = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
              +png_chunk(b"IDAT",zlib.compress((b"\0"+bg*512+bytes.fromhex("ee3333ff")*512)*652))
              +png_chunk(b"IEND"))
    load(PAIR)
    click("Layers, layer 1")
    place_png(halves)
    click("Move layer","Scale")
    width_px = button("Width in pixels")
    height_px = button("Height in pixels")
    width_px.fill("1048576")
    expect(page.get_by_text("Scale · Try a smaller size",exact=True)).to_be_visible()
    expect(width_px).to_have_value("1048576")
    expect(button("Apply transform")).to_be_disabled()
    expect_red((250,300,32,32),(750,300,238,238))
    width_px.fill("1")
    expect(height_px).to_have_value("1")
    expect(page.get_by_text("Preview · Scale 1 × 1",exact=True)).to_be_visible()
    expect_red((512,382,135,135))
    click("Nearest")
    expect_red((512,382,238,238))
    click("Smooth","Apply transform")
    expect_red((512,382,135,135))
    click("Scale","Link")
    width_px.fill("257")
    height_px.fill("65")
    expect(page.get_by_text("Preview · Scale 257 × 65",exact=True)).to_be_visible()
    expect_red((384,350,135,135),(640,414,135,135),(383,350,233,237),(641,414,255,255))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(width_px).to_have_value("257")
    expect(height_px).to_have_value("65")
    expect(width_px).to_be_in_viewport()
    expect(height_px).to_be_in_viewport()
    expect(button("Apply transform")).to_be_in_viewport()
    capture("scale-extreme-compact")
    click("Apply transform")
    expect(button("Apply transform")).to_be_hidden()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((384,350,135,135),(640,414,135,135),(383,350,233,237),(641,414,255,255))
    reload()
    expect_red((384,350,135,135),(640,414,135,135),(383,350,233,237),(641,414,255,255))
    click("Undo")
    expect_red((512,382,135,135),(511,382,233,237))
    click("Undo")
    expect_red((250,300,32,32),(750,300,238,238))
    click("Redo","Redo")
    expect_red((384,350,135,135),(640,414,135,135),(383,350,233,237),(641,414,255,255))
    print("Passed scale budget retry, one-pixel reduction, enlargement, replay and history")

    # Free rotation is a single edit even after changing the preview.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Rotate")
    expect(button("Apply transform")).to_be_disabled()
    click("180°")
    expect(button("+1°")).to_be_disabled()
    expect(button("Apply transform")).to_be_enabled()
    expect_red((890,240,32,32))
    click("0°")
    expect(button("Apply transform")).to_be_disabled()
    expect_red((180,240,32,32),(320,160,124,128))
    nib_value("Angle",.625)
    expect(page.get_by_text("Preview · Rotate 1186 × 1186",exact=True)).to_be_visible()
    expect_red((320,160,32,32),(180,388,237,242),(401,130,138,144))
    capture("pixel-rotate")
    click("−1°")
    expect(page.get_by_text("Angle 44°",exact=True)).to_be_visible()
    click("+1°","Nearest")
    expect(button("Apply transform")).to_be_enabled()
    expect_red((401,130,237,242))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("pixel-rotate-compact")
    click("Cancel transform")
    expect(button("Rotate")).to_be_enabled()
    capture("pixel-move-compact")
    click("Rotate","-45°")
    expect(button("Apply transform")).to_be_enabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((320,160,28,28))
    page.keyboard.press("Escape")
    expect_red((320,160,124,128),(180,388,32,32))
    click("Rotate","45°","Nearest","Smooth","Apply transform")
    expect_red((320,160,32,32),(180,388,237,242),(401,130,138,144))
    reload()
    expect_red((320,160,32,32),(180,388,237,242),(401,130,138,144))
    click("Undo")
    expect_red((320,160,124,128),(180,388,32,32))
    click("Redo")
    expect_red((320,160,32,32),(180,388,237,242),(401,130,138,144))
    print("Passed rotation slider, steps, presets, compact preview, cancel, undo and replay")

    # A shear uses one axis at a time and starts from the original pixels.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Shear")
    expect(button("Apply transform")).to_be_disabled()
    nib_value("Shear distance",.75)
    expect(page.get_by_text("Preview · Shear 1350 × 652",exact=True)).to_be_visible()
    expect_red((320,160,32,32),(420,160,237,242))
    capture("pixel-shear")
    click("−1 px")
    expect(page.get_by_text("325 px",exact=True)).to_be_visible()
    click("+1 px","Shear Y")
    expect(page.get_by_text("Preview · Shear 1024 × 978",exact=True)).to_be_visible()
    click("0 px")
    expect(button("Apply transform")).to_be_disabled()
    expect_red((180,160,32,32),(320,160,124,128))
    nib_value("Shear distance",.25)
    expect(page.get_by_text("Preview · Shear 1024 × 1164",exact=True)).to_be_visible()
    expect_red((180,160,28,28),(180,300,32,32))
    click("Nearest")
    expect(button("Apply transform")).to_be_enabled()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(page.get_by_text("Preview · Shear 1024 × 1164",exact=True)).to_be_visible()
    expect(button("Apply transform")).to_be_enabled()
    capture("pixel-shear-compact")
    click("Cancel transform")
    expect(button("Shear")).to_be_enabled()
    click("Shear","Shear Y","−1 px")
    expect(button("Apply transform")).to_be_enabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    page.keyboard.press("Escape")
    expect_red((180,160,32,32),(320,160,124,128))
    click("Shear")
    nib_value("Shear distance",.75)
    click("Nearest","Smooth","Apply transform")
    expect_red((320,160,32,32),(420,160,237,242))
    reload()
    expect_red((320,160,32,32),(420,160,237,242))
    click("Undo")
    expect_red((320,160,124,128))
    click("Redo")
    expect_red((320,160,32,32),(420,160,237,242))
    print("Passed signed shear, axis switch, reset, compact controls, cancel, undo and replay")

    # A half-strength inversion turns every visible pixel mid-gray.
    # Applying Threshold at 25% afterwards lifts that gray to 160.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Invert RGB")
    nib_value("Effect opacity",0)
    expect_red((175,240,32,32))
    expect(button("Apply")).to_be_enabled()
    nib_value("Effect opacity",.5)
    expect_red((175,240,128,128))
    click("+ Add","Threshold")
    expect_red((175,240,255,255))
    nib_value("Effect opacity",.25)
    expect_red((175,240,160,160))
    click("Earlier")
    expect_red((175,240,128,128))
    click("Later","Hide")
    expect_red((175,240,128,128))
    click("Show","Original")
    expect_red((175,240,32,32))
    click("Original")
    expect_red((175,240,160,160))
    capture("effect-opacity")
    click("Apply")
    reload()
    expect_red((175,240,160,160))
    click("Undo")
    expect_red((175,240,32,32))
    click("Redo")
    expect_red((175,240,160,160))
    faded = export("effect-opacity-editable",MIXED_EDITABLE)
    load(faded,"Pixels · Layer 2")
    expect_red((175,240,160,160))
    assert export(title=MIXED_EDITABLE) == faded
    click("Layers, layer 2","Effects 2")
    expect(page.get_by_text("Opacity 25%",exact=True)).to_be_visible()
    click("Prev")
    expect(page.get_by_text("Opacity 50%",exact=True)).to_be_visible()
    nib_value("Effect opacity",1)
    expect_red((175,240,231,231))
    click("Revert")
    expect_red((175,240,160,160))
    expect(button("Apply")).to_be_disabled()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Effect opacity")).to_be_in_viewport()
    capture("effect-opacity-compact")
    button("Effect opacity").press("Home")
    expect(page.get_by_text("Opacity 0%",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_enabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((175,240,128,128))
    click("Revert")
    expect_red((175,240,160,160))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Bake")
    expect(button("Effect opacity")).to_be_hidden()
    click("Bake effects")
    expect(button("Bake effects")).to_be_hidden()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((175,240,160,160))
    click("Layers, layer 2","Effects","Cancel")
    reload()
    expect_red((175,240,160,160))
    click("Undo")
    assert export(title=MIXED_EDITABLE) == faded
    click("Redo")
    expect_red((175,240,160,160))
    print("Passed effect opacity, order, bypass, compact controls, recovery, SVG and baking")

    # Editing structured settings reconstructs the entry. Keep opacity.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Levels")
    nib_value("Effect opacity",.5)
    click("Edit","Red")
    nib_value("Output black",1)
    click("Done")
    expect(page.get_by_text("Opacity 50%",exact=True)).to_be_visible()
    expect_red((175,240,144,144))
    click("Remove","+ Add","Mixer")
    nib_value("Effect opacity",.25)
    click("Edit")
    nib_value("Blue input",.75)
    click("Done")
    expect_red((175,240,57,57))
    click("Remove","+ Add","Curves")
    nib_value("Effect opacity",.5)
    click("Edit","Red","Add point")
    nib_value("Curve input",32/255)
    nib_value("Curve output",160/255)
    click("Done")
    expect_red((175,240,96,96))
    click("Cancel")
    expect_red((175,240,32,32))
    print("Passed opacity across Levels, Mixer and Curves edits and cancel")

    # Each filter blends against its own input before applying opacity.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Invert RGB","Blend · Normal","Multiply")
    expect_red((175,240,28,28))
    nib_value("Effect opacity",.5)
    expect_red((175,240,30,30))
    click("Original")
    expect_red((175,240,32,32))
    click("Original","Blend · Multiply")
    expect(button("Multiply")).to_have_attribute("aria-pressed","true")
    capture("effect-blend")
    click("Back")
    expect_red((175,240,30,30))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Blend · Multiply")
    for mode in ("Normal","Multiply","Screen","Overlay","Darken","Lighten",
                 "Color Dodge","Color Burn","Soft Light","Hard Light","Difference",
                 "Exclusion","Hue","Saturation","Color","Luminosity","Back"):
        bounds = button(mode).bounding_box()
        assert (bounds["width"] >= 44 and bounds["height"] >= 44
                and 0 <= bounds["x"] <= 320-bounds["width"]
                and 0 <= bounds["y"] <= 700-bounds["height"]), (mode,bounds)
    capture("effect-blend-compact")
    click("Screen")
    expect(button("Blend · Screen")).to_be_in_viewport()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((175,240,130,130))
    click("Apply")
    reload()
    expect_red((175,240,130,130))
    click("Undo")
    expect_red((175,240,32,32))
    click("Redo")
    expect_red((175,240,130,130))
    screened = export("effect-blend-editable",MIXED_EDITABLE)
    load(screened,"Pixels · Layer 2")
    assert export(title=MIXED_EDITABLE) == screened
    click("Layers, layer 2","Effects 1","Blend · Screen","Multiply")
    expect_red((175,240,30,30))
    expect(button("Apply")).to_be_enabled()
    click("Revert")
    expect_red((175,240,130,130))
    expect(button("Apply")).to_be_disabled()
    click("Blend · Screen","Multiply","Apply")
    expect_red((175,240,30,30))
    click("Undo")
    expect_red((175,240,130,130))
    click("Layers, layer 2","Effects 1","Blend · Screen","Hue","Cancel")
    expect_red((175,240,130,130))
    click("Layers, layer 2","Effects 1","Blend · Screen","Back","Bake","Bake effects")
    # The confirmation stays visible while baking. Cancel bake appears only after the first frame.
    expect(button("Bake effects")).to_be_hidden()
    reload()
    expect_red((175,240,130,130))
    click("Undo")
    assert export(title=MIXED_EDITABLE) == screened
    print("Passed effect blend preview, touch targets, history, editable export and bake")

    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Levels","Blend · Normal","Multiply","Edit","Red")
    nib_value("Output black",1)
    click("Done")
    expect(button("Blend · Multiply")).to_be_visible()
    expect_red((175,240,32,32))
    click("Remove","+ Add","Mixer","Blend · Normal","Luminosity","Edit")
    nib_value("Blue input",.75)
    click("Done")
    expect(button("Blend · Luminosity")).to_be_visible()
    click("Remove","+ Add","Curves","Blend · Normal","Screen","Edit","Red","Add point")
    nib_value("Curve input",32/255)
    nib_value("Curve output",160/255)
    click("Done")
    expect(button("Blend · Screen")).to_be_visible()
    expect_red((175,240,172,172))
    click("Cancel")
    expect_red((175,240,32,32))
    print("Passed blend mode preservation across Levels, Mixer and Curves edits")

    # Reuse settings from an uncommitted draft on a different image.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Invert RGB","Blend · Normal","Screen")
    nib_value("Effect opacity",.5)
    click("+ Add","Curves","Edit","Red","Add point")
    nib_value("Curve input",130/255)
    nib_value("Curve output",80/255)
    click("Done","Hide","Prev","Reuse")
    expect(button("Append")).to_be_disabled()
    expect(button("Replace all")).to_be_disabled()
    click("Duplicate")
    expect_red((175,240,161,161))
    expect(button("Blend · Screen")).to_be_visible()
    expect(page.get_by_text("Opacity 50%",exact=True)).to_be_visible()
    click("Next","Show","Prev","Remove")
    expect_red((175,240,80,80))
    click("Hide","Reuse","Copy all")
    expect(page.get_by_text("Copied 2 effects",exact=True)).to_be_visible()
    click("Remove","Cancel")
    expect_red((175,240,32,32))
    click("Layers, layer 2")
    dest_row = b"\0"+bg*256+bytes.fromhex("504080ff")*768
    destination = (image[:33]+png_chunk(b"IDAT",zlib.compress(dest_row*652))+png_chunk(b"IEND"))
    place_png(destination)
    click("Layers, layer 3","Effects")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("effect-paste-compact")
    click("Paste 2","Reuse")
    capture("effect-reuse-compact")
    for label in ("Copy one","Copy all","Duplicate","Append","Replace all","Back"):
        bounds = button(label).bounding_box()
        assert (bounds["width"] >= 44 and bounds["height"] >= 44
                and 0 <= bounds["x"] <= 320-bounds["width"]
                and 0 <= bounds["y"] <= 700-bounds["height"]), (label,bounds)
    click("Back")
    capture("effect-stack-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((175,240,130,130),(850,240,140,140))
    click("Show")
    expect_red((175,240,80,80))
    click("Reuse","Append")
    expect_red((175,240,140,140))
    click("Reuse","Append","Reuse","Duplicate","Reuse")
    expect(button("Append")).to_be_disabled()
    expect(button("Duplicate")).to_be_enabled()
    click("Back","+ Add")
    expect(button("Paste 2")).to_be_disabled()
    click("Back","Reuse","Duplicate","Reuse")
    expect(button("Duplicate")).to_be_disabled()
    expect(button("Append")).to_be_disabled()
    click("Replace all")
    expect_red((175,240,130,130))
    click("Apply")
    click("Layers, layer 3","Effects 2","Prev","Reuse","Copy one","Cancel")
    # The editable file also records the active layer. Keep it fixed for the undo comparison.
    click("Layers, layer 3","↓","Layers, layer 2")
    pair_effects = export("effect-paste",MIXED_EDITABLE)
    click("Layers, layer 2","Effects","Paste 1","Apply")
    click("Layers, layer 2","Effects 1")
    expect(button("Blend · Screen")).to_be_visible()
    click("Cancel","Undo")
    assert export(title=MIXED_EDITABLE) == pair_effects
    click("Redo")
    both_effects = export(title=MIXED_EDITABLE)
    assert both_effects != pair_effects
    reload()
    assert export(title=MIXED_EDITABLE) == both_effects
    click("Layers, layer 2","Effects 1","Reuse")
    expect(button("Append")).to_be_disabled()
    click("Back","Cancel")
    print("Passed effect duplication, transfer, copy lifetime, limits, editable undo and replay")

    # A layer histogram sees earlier effects, including draft changes.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Invert RGB","+ Add","Levels","Edit","Red")
    expect(page.get_by_text("31–223",exact=True)).to_be_visible()
    click("Stretch")
    expect_red((175,240,255,255))
    expect(page.get_by_text("Input black 31",exact=True)).to_be_visible()
    expect(page.get_by_text("Input white 223",exact=True)).to_be_visible()
    nib_value("Output white",180/255)
    expect_red((175,240,180,180))
    capture("fx-levels")
    click("Done","Earlier","Edit","Red")
    expect(page.get_by_text("32–224",exact=True)).to_be_visible()
    click("Done","Later","Prev","Hide","Next","Edit","Red")
    expect(page.get_by_text("32–224",exact=True)).to_be_visible()
    click("Done","Prev","Show","Next","Edit","Red","Auto")
    expect(button("Auto")).to_be_disabled()
    expect_red((175,240,180,180))
    click("Apply")
    reload()
    expect_red((175,240,180,180))
    click("Undo")
    expect_red((175,240,32,32))
    click("Redo")
    expect_red((175,240,180,180))
    saved_levels = export("fx-levels-roundtrip",MIXED_EDITABLE)
    load(saved_levels,"Pixels · Layer 2")
    expect_red((175,240,180,180))
    click("Layers, layer 2","Effects 2","Edit","Red")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(page.get_by_text("Output white 180",exact=True)).to_be_visible()
    expect(page.get_by_text("Input white 223",exact=True)).to_be_visible()
    capture("fx-levels-compact")
    click("Reset")
    expect(button("Apply")).to_be_enabled()
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((175,240,180,180))
    click("Layers, layer 2","Effects 2","Bake","Bake effects")
    expect(button("Layers, layer 2")).to_be_enabled()
    expect_red((175,240,180,180))
    click("Undo","Layers, layer 2","Effects 2","Edit","Red")
    expect(page.get_by_text("Input black 31",exact=True)).to_be_visible()
    click("Cancel")
    print("Passed editable Levels, stack input, compact controls, cancellation, SVG, recovery and bake")

    # Layer curves keep the points, independent per-channel interpolation
    # and original pixels. Only releasing a graph grab changes the preview.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Curves","Edit","Red")
    curve_drag("pen","pointercancel")
    expect(button("Delete point")).to_be_disabled()
    expect_red((180,240,32,32))
    curve_drag("touch","pointerup")
    expect_red((180,240,86,86))
    click("Delete point")
    expect_red((180,240,32,32))
    curve_drag("pen","pointerup")
    expect_red((180,240,86,86))
    nib_value("Curve input",32/255)
    nib_value("Curve output",160/255)
    expect_red((180,240,160,160))
    click("RGB","Smooth","Add point")
    nib_value("Curve input",160/255)
    nib_value("Curve output",80/255)
    expect_red((180,240,80,80))
    capture("fx-curves")
    page.mouse.move(338,640)
    page.mouse.down()
    page.mouse.move(400,600)
    expect(button("Done")).to_be_disabled()
    expect(button("Apply")).to_be_disabled()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Done")).to_be_enabled()
    page.mouse.up()
    expect(page.get_by_text("Output 80",exact=True)).to_be_visible()
    capture("fx-curves-compact")
    click("Done","Apply")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    reload()
    expect_red((180,240,80,80))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,80,80))
    saved_curves = export("fx-curves-roundtrip",MIXED_EDITABLE)
    load(saved_curves,"Pixels · Layer 2")
    expect_red((180,240,80,80))
    click("Layers, layer 2","Effects 1","Hide","Edit","Next")
    expect(button("Smooth")).to_have_attribute("aria-pressed","false")
    expect(page.get_by_text("Input 160",exact=True)).to_be_visible()
    expect(page.get_by_text("Output 80",exact=True)).to_be_visible()
    click("Reset","Red","Next")
    expect(button("Smooth")).to_have_attribute("aria-pressed","true")
    expect(page.get_by_text("Output 160",exact=True)).to_be_visible()
    nib_value("Curve output",140/255)
    expect_red((180,240,32,32))
    click("Done","Show")
    expect_red((180,240,140,140))
    click("Cancel")
    expect_red((180,240,80,80))
    print("Passed editable layer curves, touch, pen, resize cancel, hidden changes, SVG and recovery")

    # The same RGB triplet yields five distinct grays. Check preview
    # restarts, selected pixels, compact controls and editable layer settings.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Grayscale","Method")
    methods = (("Luma",62),("Luminance",67),("Lightness",80),("Average",75),("Value",128))
    for label,gray in methods:
        click(label)
        expect(button(label)).to_have_attribute("aria-pressed","true")
        expect_red((180,240,gray,gray),(242,240,32,32))
    nib_value("Adjustment amount",.5)
    expect_red((180,240,80,80))
    click("Adjustments")
    nib_value("Adjustment amount",.25)
    expect_red((180,240,56,56))
    click("Method")
    expect(button("Value")).to_have_attribute("aria-pressed","true")
    capture("gray-selection")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,56,56),(242,240,32,32))
    click("Undo","Pixel brush","Adjust","Grayscale","Method","Luminance","Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,67,67),(242,240,67,67))
    click("Undo","Layers, layer 2","Effects","Grayscale","Edit")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in [key for key,_ in methods]+["Effect amount","Done","−1","+1"]:
        expect(button(label)).to_be_in_viewport(ratio=1)
        rect = button(label).bounding_box()
        assert min(rect["width"],rect["height"]) >= 44
    click("Luminance")
    capture("gray-layer-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,67,67))
    nib_value("Effect amount",.5)
    expect_red((180,240,50,50))
    click("Done","Apply")
    reload()
    expect_red((180,240,50,50))
    saved_gray = export("gray-layer",MIXED_EDITABLE)
    load(saved_gray,"Pixels · Layer 2")
    click("Layers, layer 2","Effects 1","Edit")
    expect(button("Luminance")).to_have_attribute("aria-pressed","true")
    click("Average")
    expect_red((180,240,54,54))
    click("Cancel")
    expect_red((180,240,50,50))
    click("Layers, layer 2","Effects 1","Bake","Bake effects")
    expect(button("Cancel bake")).to_be_hidden()
    expect_red((180,240,50,50))
    click("Undo")
    assert export(title=MIXED_EDITABLE) == saved_gray
    print("Passed five grayscale methods, selection, replay, compact controls, editable SVG and bake")

    # A closed interval can isolate a single component value. Keep the
    # direct adjustment inside its selection, and the effect editable.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Threshold","Range","Blue")
    expect_red((180,240,255,255),(242,240,32,32))
    nib_value("Threshold high",128/255)
    expect(button("+1")).to_be_disabled()
    expect(button("−")).to_be_disabled()
    click("Green")
    expect_red((180,240,0,0))
    nib_value("Threshold low",64/255)
    expect_red((180,240,255,255))
    click("Red")
    expect_red((180,240,0,0))
    click("Value","Adjustments")
    expect_red((180,240,255,255))
    nib_value("Adjustment amount",128/255)
    click("Range")
    expect(page.get_by_text("High 128",exact=True)).to_be_visible()
    expect(button("−")).to_be_disabled()
    capture("threshold-selected")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,255,255),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    # White at alpha 128 over the orange shape (red 235) gives red 245.
    click("Pixel brush","Adjust","Threshold","Range","Alpha")
    nib_value("Threshold high",128/255)
    expect_red((180,240,0,0),(320,240,245,245))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,0,0),(320,240,245,245))
    click("Undo","Layers, layer 2","Effects","Threshold","Edit")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    for label in ("Luma","Alpha","Effect amount","Threshold high","Done","+1","−"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        rect = button(label).bounding_box()
        assert min(rect["width"],rect["height"]) >= 44
    click("Green")
    nib_value("Effect amount",64/255)
    nib_value("Threshold high",64/255)
    expect(button("+1")).to_be_disabled()
    capture("threshold-layer-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,255,255))
    click("Done")
    nib_value("Effect opacity",0.5)
    expect_red((180,240,144,144))
    click("Apply")
    reload()
    expect_red((180,240,144,144))
    saved_range = export("threshold-layer",MIXED_EDITABLE)
    load(saved_range,"Pixels · Layer 2")
    click("Layers, layer 2","Effects 1","Edit")
    expect(page.get_by_text("Cutoff 64",exact=True)).to_be_visible()
    expect(page.get_by_text("High 64",exact=True)).to_be_visible()
    click("Red")
    expect_red((180,240,16,16))
    click("Cancel")
    expect_red((180,240,144,144))
    click("Layers, layer 2","Effects 1","Bake","Bake effects")
    expect(button("Cancel bake")).to_be_hidden()
    expect_red((180,240,144,144))
    click("Undo")
    assert export(title=MIXED_EDITABLE) == saved_range
    print("Passed threshold range, channels, selection, recovery, compact controls, effects, SVG and bake")

    # Colorize shares its tint controls between a selection and a layer.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Colorize")
    expect_red((180,240,31,31),(242,240,32,32))
    click("Gray")
    expect_red((180,240,62,62))
    click("Sepia")
    expect_red((180,240,87,87))
    click("Reset")
    expect_red((180,240,31,31))
    click("Cancel")
    expect_red((180,240,32,32))
    click("Adjust","Colorize")
    nib_value("Colorize hue",0)
    nib_value("Colorize saturation",1)
    nib_value("Colorize lightness",0.25)
    expect_red((180,240,62,62),(242,240,32,32))
    nib_value("Colorize lightness",0.5)
    expect_red((180,240,124,124),(242,240,32,32))
    capture("colorize-selection")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,124,124),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    click("Layers, layer 2","Effects")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Colorize","Edit","Blue")
    for label in ("Colorize hue","Colorize saturation","Colorize lightness","Done","Gray"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        rect = button(label).bounding_box()
        assert min(rect["width"],rect["height"]) >= 44
    capture("colorize-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,16,16),(242,240,16,16))
    nib_value("Colorize hue",1)
    nib_value("Colorize saturation",1)
    nib_value("Colorize lightness",0.75)
    click("Done")
    expect_red((180,240,255,255),(242,240,255,255))
    nib_value("Effect opacity",0.5)
    expect_red((180,240,144,144))
    click("Original")
    expect_red((180,240,32,32))
    click("Original","Apply")
    reload()
    expect_red((180,240,144,144))
    saved_tint = export("colorize-layer",MIXED_EDITABLE)
    load(saved_tint,"Pixels · Layer 2")
    click("Layers, layer 2","Effects 1","Edit")
    expect(button("Colorize hue")).to_have_value("1")
    expect(button("Colorize saturation")).to_have_value("1")
    expect(button("Colorize lightness")).to_have_value("0.75")
    click("Gray","Done")
    expect_red((180,240,47,47))
    click("Apply","Layers, layer 2","Effects 1","Bake","Bake effects")
    expect(button("Cancel bake")).to_be_hidden()
    expect_red((180,240,47,47))
    click("Undo","Layers, layer 2","Effects 1","Cancel","Undo")
    assert export(title=MIXED_EDITABLE) == saved_tint
    print("Passed Colorize selection, presets, opacity, compact controls, recovery, bake and undo")

    # Equalize measures only the selected samples. A constant channel
    # maps to its maximum at full strength. The preview can be canceled.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Equalize")
    expect_red((180,240,255,255),(242,240,32,32))
    nib_value("Adjustment amount",0.5)
    expect_red((180,240,144,144),(242,240,32,32))
    click("Cancel")
    expect_red((180,240,32,32))
    click("Adjust","Equalize","Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,255,255),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))

    # Across the full layer, 256 opaque columns and 128 half-alpha
    # columns give red 32 a cumulative rank of 204/255 after rounding.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Adjust")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Equalize")
    expect(button("Apply")).to_be_enabled()
    capture("equalize-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,204,204))
    nib_value("Adjustment amount",0)
    expect_red((180,240,32,32))
    nib_value("Adjustment amount",0.5)
    expect_red((180,240,118,118))
    capture("equalize-half")
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,118,118))
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    expect_red((180,240,118,118))
    print("Passed Equalize selection, cancel, strength, compact width, weighted alpha and recovery")

    # Posterize can constrain a selected area or remain editable on a layer.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Rectangle")
    drag(130,180,235,270)
    click("Adjust","Posterize")
    expect_red((180,240,0,0),(242,240,32,32))
    click("+1")
    expect_red((180,240,64,64))
    nib_value("Adjustment amount",1)
    expect(button("+1")).to_be_disabled()
    expect_red((180,240,32,32))
    nib_value("Adjustment amount",0)
    expect(button("−1")).to_be_disabled()
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("+1","+1","+1")
    expect(page.get_by_text("5 levels",exact=True)).to_be_visible()
    capture("posterize-adjust")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,64,64),(242,240,32,32))
    click("Apply")
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red((180,240,64,64),(242,240,32,32))
    click("Undo")
    expect_red((180,240,32,32))
    click("Layers, layer 2","Effects")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("posterize-picker")
    click("Posterize","Edit")
    expect(page.get_by_text("Levels 4",exact=True)).to_be_visible()
    nib_value("Effect amount",1)
    expect(button("+1")).to_be_disabled()
    nib_value("Effect amount",0)
    expect(button("−1")).to_be_disabled()
    click("+1","+1","+1","Done")
    expect(button("Effect opacity")).to_be_visible()
    capture("posterize-layer")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,64,64),(242,240,64,64))
    nib_value("Effect opacity",.5)
    expect_red((180,240,48,48))
    click("Original")
    expect_red((180,240,32,32))
    click("Original","Apply")
    reload()
    expect_red((180,240,48,48))
    saved_poster = export("posterize-layer",MIXED_EDITABLE)
    load(saved_poster,"Pixels · Layer 2")
    expect_red((180,240,48,48))
    click("Layers, layer 2","Effects 1","Edit")
    expect(page.get_by_text("Levels 5",exact=True)).to_be_visible()
    click("−1","Done")
    expect_red((180,240,16,16))
    expect(button("Bake")).to_be_disabled()
    click("Apply","Layers, layer 2","Effects 1","Bake","Bake effects")
    expect(button("Cancel bake")).to_be_hidden()
    expect_red((180,240,16,16))
    click("Undo","Layers, layer 2","Effects 1","Cancel","Undo")
    expect_red((180,240,48,48))
    assert export(title=MIXED_EDITABLE) == saved_poster
    print("Passed selection and layer Posterize, compact controls, opacity, recovery, bake and undo")

    # Whole-layer color adjustments must stay in the chosen order.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Hue","Edit")
    expect(page.get_by_text("Amount 60°",exact=True)).to_be_visible()
    expect_red((175,240,96,96))
    nib_value("Effect amount",0)
    expect(button("−1")).to_be_disabled()
    expect(page.get_by_text("Amount -180°",exact=True)).to_be_visible()
    nib_value("Effect amount",1)
    expect(button("+1")).to_be_disabled()
    nib_value("Effect amount",2/3)
    click("Done","+ Add","Threshold","Edit")
    nib_value("Effect amount",53/255)
    expect(page.get_by_text("Cutoff 53",exact=True)).to_be_visible()
    expect_red((175,240,255,255))
    click("+1")
    expect_red((175,240,0,0))
    click("Done","Earlier")
    expect_red((175,240,255,255))
    click("Later","Hide")
    expect_red((175,240,96,96))
    click("+ Add","Saturation","Edit")
    nib_value("Effect amount",0)
    expect_red((175,240,80,80))
    click("Done","Hide","+ Add","Grayscale")
    expect_red((175,240,53,53))
    click("Apply")
    reload()
    expect_red((175,240,53,53))
    click("Undo")
    expect_red((175,240,32,32))
    click("Redo")
    expect_red((175,240,53,53))
    saved_colors = export("fx-color-roundtrip",MIXED_EDITABLE)
    load(saved_colors,"Pixels · Layer 2")
    expect_red((175,240,53,53))
    click("Layers, layer 2","Effects 4","Prev","Prev","Edit")
    expect(page.get_by_text("Cutoff 54",exact=True)).to_be_visible()
    click("Done","Show")
    expect_red((175,240,0,0))
    click("+ Add")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Threshold")).to_be_enabled()
    capture("fx-color-compact")
    click("Saturation","Edit")
    expect(page.get_by_text("Amount 20%",exact=True)).to_be_visible()
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((175,240,53,53))
    print("Passed ordered layer colors, limits, bypass, undo, recovery, SVG and compact picker")

    # An editable mixer reads all three channels before writing any output.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Layers, layer 2","Effects","Mixer","Edit")
    expect(button("Red")).to_have_attribute("aria-pressed","true")
    expect(button("Reset all")).to_be_disabled()
    nib_value("Blue input",.75)
    expect_red((180,240,132,132))
    click("Preserve luminosity")
    expect_red((180,240,95,95))
    click("Green","R+","Red","Reset")
    expect_red((180,240,32,32))
    click("Green")
    expect(page.get_by_text("Red 1%",exact=True)).to_be_visible()
    click("Reset all","Red")
    expect(button("Preserve luminosity")).to_have_attribute("aria-pressed","false")
    nib_value("Red input",.5)
    nib_value("Blue input",.75)
    click("Blue")
    nib_value("Red input",.75)
    nib_value("Blue input",.5)
    def mixed_rb():
        page.wait_for_function("""() => {
            const rgb=document.querySelector('canvas').getContext('2d').getImageData(180,240,1,1).data;
            return rgb[0]===128 && rgb[1]===64 && rgb[2]===32;
        }""")
    mixed_rb()
    click("Done","Hide")
    expect_red((180,240,32,32))
    click("Show","Apply")
    reload()
    mixed_rb()
    click("Undo")
    expect_red((180,240,32,32))
    click("Redo")
    mixed_rb()
    saved_mixer = export("fx-mixer-roundtrip",MIXED_EDITABLE)
    load(saved_mixer,"Pixels · Layer 2")
    mixed_rb()
    click("Layers, layer 2","Effects 1","+ Add","Levels","Edit","Red")
    expect(page.get_by_text("64–128",exact=True)).to_be_visible()
    click("Done","Earlier","Edit","Red")
    expect(page.get_by_text("32–224",exact=True)).to_be_visible()
    click("Done","Next","Edit","Blue")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(page.get_by_text("Mixer · Blue output",exact=True)).to_be_visible()
    expect(page.get_by_text("Blue 0%",exact=True)).to_be_visible()
    expect(page.get_by_text("Red 100%",exact=True)).to_be_visible()
    capture("fx-mixer-compact")
    click("Reset all","Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    mixed_rb()
    click("Layers, layer 2","Effects 1","Bake","Bake effects")
    expect(button("Layers, layer 2")).to_be_enabled()
    mixed_rb()
    click("Undo","Layers, layer 2","Effects 1","Edit","Blue")
    expect(page.get_by_text("Red 100%",exact=True)).to_be_visible()
    click("Cancel")
    print("Passed layer Mixer swap, gains, normalization, bypass, stack order, SVG, recovery and bake")

    # Effects preview the entire layer independently of a marquee.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Pixel brush","Ellipse")
    drag(380,150,920,435)
    click("Layers, layer 2","Effects")
    expect(button("Apply")).to_be_disabled()
    capture("fx-picker")
    click("Invert RGB")
    expect_red((175,240,223,223))
    click("Original")
    expect_red((175,240,32,32))
    expect(button("Apply")).to_be_disabled()
    click("Original","Hide")
    expect_red((175,240,32,32))
    click("Show","+ Add","Brightness")
    expect_red((175,240,229,229))
    capture("fx-stack")
    click("Earlier")
    expect_red((175,240,178,178))
    click("Edit")
    nib_value("Effect amount",.75)
    expect_red((175,240,111,111))
    click("Done","Later","Prev","Hide")
    expect_red((175,240,144,144))
    click("Next","Remove","Revert")
    expect(button("Apply")).to_be_disabled()
    click("Back","+ Add","Invert RGB")
    expect_red((175,240,223,223))
    page.keyboard.press("Escape")
    expect_red((175,240,32,32))
    click("Layers, layer 2","Effects","Invert RGB","+ Add","Brightness","Apply")
    expect_red((175,240,229,229))
    reload()
    expect_red((175,240,229,229))
    click("Undo")
    expect_red((175,240,32,32))
    click("Redo")
    expect_red((175,240,229,229))
    click("Layers, layer 2","Effects 2","Earlier","Apply")
    expect_red((175,240,178,178))
    saved_fx = export("fx-roundtrip",MIXED_EDITABLE)
    load(saved_fx,"Pixels · Layer 2")
    expect_red((175,240,178,178))
    click("Layers, layer 2","Effects 2","Remove","Hide")
    expect_red((175,240,32,32))
    click("+ Add","Exposure","Edit","+1 EV")
    nib_value("Black level",.60)
    click("Done","+ Add","Kelvin","Edit")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("+50")
    capture("fx-kelvin")
    click("Done")
    capture("fx-compact")
    click("+ Add","Contrast","+ Add","Brightness","+ Add","Invert RGB","+ Add","Kelvin","+ Add","Exposure")
    expect(button("+ Add")).to_be_disabled()
    click("Cancel")
    click("Layers, layer 2")
    capture("fx-compact-layers")
    click("FX 2","Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((175,240,178,178))
    click("Layers, layer 2","Effects 2","Remove","Remove","Apply")
    expect_red((175,240,32,32))
    click("Undo")
    expect_red((175,240,178,178))
    print("Passed whole-layer effect drafts, order, edit, hide, revert, cancel, compact, history and editable SVG")

    # A dense layer needs multiple frame slices even on a fast machine.
    load(PAIR)
    click("Layers, layer 1")
    place_png(full)
    click("Layers, layer 2","Effects","Invert RGB","+ Add","Brightness","Hide")
    expect(button("Bake")).to_be_disabled()
    click("Apply")
    expect_red((175,240,223,223),(850,240,223,223))
    click("Layers, layer 2","Effects 2","Original")
    expect(button("Bake")).to_be_disabled()
    click("Original","Bake")
    capture("fx-bake")
    click("Back","Bake","Cancel")
    click("Layers, layer 2","Effects 2","Bake")
    cancel_mask("Bake effects","Cancel bake")
    expect_red((175,240,223,223))
    click("Layers, layer 2","Effects 2","Bake","Bake effects")
    expect(button("Bake effects")).to_be_hidden()
    expect(button("Cancel bake")).to_be_hidden()
    expect_red((175,240,223,223),(850,240,223,223))
    click("Layers, layer 2","Effects","Cancel")
    reload()
    click("Layers, layer 2","Effects","Cancel","Undo")
    click("Layers, layer 2","Effects 2","Show")
    expect_red((175,240,229,229))
    click("Cancel","Redo")
    expect_red((175,240,223,223))
    click("Layers, layer 2","Effects","Cancel","Undo","Undo")
    expect_red((175,240,32,32))
    print("Passed bake confirmation, cancellation between frames, recovery, hidden effect undo and redo")

    # Drag the translated top-left corner inward. The original blue edge
    # moves right at the top, while the bottom corners stay in place.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(180,200,220,240)
    click("Warp")
    expect(button("Apply transform")).to_be_disabled()
    click("Top right")
    page.mouse.move(48,104)
    page.mouse.down()
    page.mouse.move(248,104)
    expect(button("Top left")).to_have_attribute("aria-pressed","true")
    expect(button("Apply transform")).to_be_disabled()
    capture("warp-drag")
    page.mouse.up()
    expect(button("Apply transform")).to_be_enabled()
    capture("warp-ready")
    expect_red((110,130,253,255),(346,130,32,32))
    # Cancel an in-progress pen gesture without canceling the valid preview.
    def warp_pen(event, x):
        page.evaluate("""([type,x]) => {
            const canvas = document.querySelector("canvas");
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:63,clientX:x,
                clientY:240,button:0,buttons:type==="pointercancel"?0:1,pressure:.5}));
        }""",[event,x])
    warp_pen("pointerdown",320)
    warp_pen("pointermove",185)
    expect(button("Apply transform")).to_be_disabled()
    warp_pen("pointercancel",185)
    expect(button("Apply transform")).to_be_enabled()
    expect_red((110,130,253,255),(346,130,32,32))
    click("Nearest","Smooth")
    expect(button("Apply transform")).to_be_enabled()
    click("Lower right")
    drag(500,280,420,230)
    expect(button("Apply transform")).to_be_enabled()
    click("Top left")
    drag(100,120,990,120)
    expect(page.get_by_text("Perspective · Invalid corners",exact=True)).to_be_visible()
    expect_red((110,130,253,255),(346,130,32,32))
    click("Reset corners")
    expect(button("Apply transform")).to_be_disabled()
    expect_red((110,130,32,32),(346,130,237,242))
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Lower left","Nearest")
    drag(100,350,144,324)
    expect(button("Apply transform")).to_be_enabled()
    capture("warp-compact-ready")
    click("Cancel transform")
    capture("warp-tools-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((110,130,32,32),(346,130,237,242))
    click("Warp")
    drag(240,260,440,260)
    click("Apply transform")
    expect_red((110,130,253,255),(346,130,32,32))
    reload()
    expect_red((110,130,253,255),(346,130,32,32))
    click("Undo")
    expect_red((110,130,32,32),(346,130,237,242))
    click("Redo")
    expect_red((110,130,253,255),(346,130,32,32))
    print("Passed perspective layer handles, relative drag, invalid shape, reset, compact, cancel and replay")

    # Grow keeps off-page artwork. Fit clips it only after confirmation.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    expect(button("Bounds")).to_be_disabled()
    drag(440,240,280,240)
    shifted = [(60,240,32,32),(260,240,235,235)]
    expect_red(*shifted)
    click("Bounds")
    expect(button("Grow only")).to_have_attribute("aria-pressed","true")
    expect(button("Apply transform")).to_be_enabled()
    expect_red(*shifted)
    capture("bounds-grow")
    click("Fit page · clips")
    expect(button("Clip to page")).to_be_enabled()
    page.keyboard.press("Escape")
    expect(button("Bounds")).to_be_enabled()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    capture("bounds-compact")
    for name in ("Bounds","Warp","Shear","Rotate","Center","Reset"):
        box = button(name).bounding_box()
        assert box["width"] >= 44 and box["height"] >= 44 and box["x"] >= 0 and box["x"]+box["width"] <= 320
    click("Bounds","Fit page · clips")
    expect(button("Clip to page")).to_be_enabled()
    capture("bounds-compact-clip")
    click("Grow only","Apply transform")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red(*shifted)
    click("Reset")
    expect_red((180,240,32,32),(420,240,235,235))
    click("Undo","Undo")
    expect_red(*shifted)
    click("Move layer","Bounds","Fit page · clips","Clip to page")
    expect(button("Bounds")).to_be_disabled()
    expect(button("Reset")).to_be_disabled()
    expect_red(*shifted)
    reload()
    expect_red(*shifted)
    click("Move layer")
    drag(240,240,400,240)
    expect_red((110,240,28,28),(180,240,32,32))
    click("Undo","Undo","Move layer","Reset")
    expect_red((110,240,32,32),(180,240,32,32))
    click("Trim","Apply transform","Bounds")
    expect(page.get_by_text("Fit page adds transparent margins",exact=True)).to_be_visible()
    click("Cancel transform","Bounds","Apply transform")
    expect(button("Bounds")).to_be_disabled()
    click("Move layer","Red")
    drag(520,240,630,240)
    expect_red((550,240,210,210),(180,240,32,32),(420,240,235,235))
    reload()
    expect_red((550,240,210,210),(180,240,32,32))
    saved_bounds = export("bounds-editable",MIXED_EDITABLE)
    load(saved_bounds,"Pixels · Layer 2")
    expect_red((550,240,210,210),(180,240,32,32))
    assert export(title=MIXED_EDITABLE) == saved_bounds
    # When the entire layer lies beyond the right edge, fitting can
    # remove every pixel. Keep this outcome explicit and reversible.
    click("Move layer")
    drag(120,240,820,240)
    drag(120,240,820,240)
    expect_red((180,240,28,28))
    click("Bounds","Fit · clips all")
    expect(button("Clip all pixels")).to_be_enabled()
    capture("bounds-disjoint")
    click("Clip all pixels")
    expect(button("Bounds")).to_be_disabled()
    expect(button("Trim")).to_be_disabled()
    click("Undo","Redo","Move layer")
    expect(button("Trim")).to_be_disabled()
    click("Undo","Move layer","Reset")
    expect_red((550,240,210,210),(180,240,32,32))
    print("Passed grow-only and clipped layer bounds, compact previews, cancellation, paint, undo, recovery and SVG")

    # Preview an exact orthogonal transform without dropping off-page data.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Flip X")
    expect(button("Apply transform")).to_be_enabled()
    expect_red((180,240,28,28),(890,240,32,32))
    capture("flip-preview")
    page.keyboard.press("Escape")
    expect_red((180,240,32,32),(890,240,253,255))
    click("Rotate right")
    expect(button("Apply transform")).to_be_enabled()
    expect_red((610,95,32,32),(610,200,237,242),(610,340,253,255),(880,95,253,255))
    expect(page.get_by_text("X 186   Y -186",exact=True)).to_be_visible()
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Apply transform")).to_be_enabled()
    capture("quarter-turn-compact")
    click("Cancel transform")
    expect(button("Rotate right")).to_be_enabled()
    capture("flip-tools-compact")
    click("Rotate right","Apply transform")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((610,95,32,32),(610,200,237,242),(610,340,253,255))
    click("Rotate left","Apply transform")
    expect_red((180,240,32,32),(890,240,253,255))
    click("Flip X","Apply transform","Move layer","Red")
    drag(810,240,925,240)
    expect_red((840,240,210,210),(900,470,32,32))
    click("Move layer","Flip Y","Apply transform")
    expect_red((840,240,32,32),(840,524,210,210))
    reload()
    expect_red((840,240,32,32),(840,524,210,210))
    click("Undo")
    expect_red((840,240,210,210),(840,524,32,32))
    click("Undo","Undo")
    expect_red((180,240,32,32),(890,240,253,255))
    click("Undo")
    expect_red((610,95,32,32),(610,200,237,242),(610,340,253,255))
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    click("Move layer","Rotate left","Apply transform")
    expect_red((180,240,32,32),(320,240,228,231),(890,240,253,255))
    print("Passed flips and rotations, compact preview, cancellation, off-page data, paint, undo and replay")

    # Keep the selected page area registered to an offset image. Re-center
    # the resulting layer to exercise its new bounds after recovery.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer")
    drag(160,240,260,240)
    click("Move layer","Pixel brush","Rectangle")
    drag(170,180,310,335)
    click("Move layer","Crop")
    expect(button("Apply transform")).to_be_enabled()
    expect_red((150,240,28,28),(210,240,32,32),(330,240,235,235),(210,470,253,255))
    capture("crop-preview")
    click("Cancel transform")
    expect_red((150,240,32,32),(330,240,32,32),(210,470,32,32))
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Crop")).to_be_enabled()
    capture("crop-compact")
    click("Crop","Apply transform")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((150,240,28,28),(210,240,32,32),(330,240,235,235))
    reload()
    expect_red((150,240,28,28),(210,240,32,32),(330,240,235,235),(210,470,253,255))
    click("Undo")
    expect_red((150,240,32,32),(330,240,32,32),(210,470,32,32))
    click("Redo","Move layer","Center")
    expect_red((210,240,28,28),(510,380,32,32),(610,380,253,255))
    click("Move layer")
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    expect_red((210,240,28,28),(510,380,32,32),(610,380,253,255))
    print("Passed crop bounds, offset, compact preview, cancellation, undo, replay and copy")

    # Trim keeps even the translucent stripe, and does not move it.
    load(PAIR)
    click("Layers, layer 1")
    place_png(image)
    click("Move layer","Trim")
    expect(button("Apply transform")).to_be_enabled()
    expect(page.get_by_text("Preview · Trim 384 × 652",exact=True)).to_be_visible()
    click("Cancel transform")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    expect(button("Trim")).to_be_enabled()
    capture("trim-compact")
    click("Trim","Apply transform")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((180,240,32,32),(320,240,228,231),(420,240,235,235))
    click("Center")
    expect_red((180,240,28,28),(420,240,32,32),(610,240,238,242),(760,240,253,255))
    reload()
    expect_red((180,240,28,28),(420,240,32,32),(610,240,238,242),(760,240,253,255))
    click("Undo")
    expect_red((180,240,32,32),(420,240,235,235))
    click("Undo","Redo","Redo","Move layer","Trim")
    expect(page.get_by_text("No transparent margins to trim",exact=True)).to_be_visible()
    expect_red((180,240,28,28),(420,240,32,32),(610,240,238,242))
    click("Undo")
    expect_red((180,240,32,32),(420,240,235,235))
    print("Passed layer trim, compact controls, cancel, center, replay, no-op and undo")

    # Every 64-pixel row varies. Literal RGBA would exceed the 16 MiB
    # placement limit. Shared alpha fits, with all three color channels.
    load(PAIR)
    large_header = struct.pack(">IIBBBBB",2048,2048,8,2,0,0,0)
    detailed_row = b"\0"+b"".join(bytes((24+48*(x//512),x%256,190)) for x in range(2048))
    detailed = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",large_header)
                +png_chunk(b"IDAT",zlib.compress(detailed_row*2048))+png_chunk(b"IEND"))
    click("Layers, layer 1")
    place_png(detailed)
    expect(button("Pixel brush")).to_be_enabled(timeout=30000)
    expect_red((180,240,24,24),(900,240,72,72))
    click("Move layer","Flip X")
    expect(button("Apply transform")).to_be_enabled(timeout=30000)
    click("Apply transform")
    expect_red((180,240,168,168),(900,240,120,120))
    reload()
    expect_red((180,240,168,168),(900,240,120,120))
    click("Undo")
    expect_red((180,240,24,24),(900,240,72,72))
    click("Undo")
    expect_red((180,240,28,28),(900,240,253,255))
    click("Redo","Redo")
    expect_red((180,240,168,168),(900,240,120,120))
    print("Passed detailed 2048-square PNG placement, off-page flip, replay and history")

    # Hand-encode a mixed journal independently of the Mojo writer. The pixel
    # square crosses horizontal and vertical seams, with a vector on each side.
    load(SVG+b'<rect x="100" y="100" width="250" height="260" fill="#204080"/></svg>')
    patch = struct.pack("<BBBI",86,1,1,4)
    for ty in (3,4):
        for tx in (4,5):
            patch += struct.pack("<HHH",tx,ty,64)
            for row in range(64):
                patch += struct.pack("<HHI",64*row,0x8040,0xE0204080)
    rows = [struct.pack("<BBBII",85,1,1,1024,652), patch, bytes([5,2,100,1]),
            struct.pack("<IHHIIdddBB",40,1,0,0x00F090FF,1,300,218,20,6,2)]
    page.evaluate("""async rows => {
        const key='moxi-vector-editor', id=sessionStorage[key];
        const db = await new Promise((ok,fail) => {
            const req=indexedDB.open(key,1);
            req.onsuccess=()=>ok(req.result);
            req.onerror=()=>fail(req.error);
        });
        await new Promise((ok,fail)=>{
            const tx=db.transaction('records','readwrite'), store=tx.objectStore('records');
            const count=store.count(IDBKeyRange.bound([id,0],[id,Number.MAX_SAFE_INTEGER]));
            count.onsuccess=()=>rows.forEach((row,i)=>store.add(new Uint8Array(row),[id,count.result+i]));
            tx.oncomplete=ok;
            tx.onabort=()=>fail(tx.error);
        });
        db.close();
    }""",[list(row) for row in rows])
    page.reload()
    expect(button("Undo")).to_be_enabled()
    expect_red((300,278,0,0),(319,315,127,129),(320,316,127,129),(370,310,238,241))
    capture("mixed-stack")
    click(FILES)
    expect(button(MIXED_EDITABLE)).to_be_enabled()
    expect(button(PLAIN)).to_be_enabled()
    capture("mixed-export")
    click(FILES)
    svg = export("mixed-visible")
    editable = export("mixed-editable",MIXED_EDITABLE)
    root = ET.fromstring(svg)
    assert [layer.get("id") for layer in root] == ["layer1","layer2","layer3"]
    assert len(paths(svg)) == 2 and len(root[1]) == 1
    bitmap = root[1][0]
    assert ET.fromstring(editable).find(".//{*}image").attrib == bitmap.attrib
    assert len(paths(editable)) == 2
    assert bitmap.tag == "{http://www.w3.org/2000/svg}image"
    assert [bitmap.get(k) for k in ("x","y","width","height")] == ["256","192","128","128"]
    assert bitmap.get("{http://www.w3.org/1999/xlink}href").startswith("data:image/png;base64,")
    png = export(title="PNG  2048×1304")
    for mime,data in (("image/png",png),("image/svg+xml",svg),("image/svg+xml",editable)):
        colors = page.evaluate("""async ([mime,data]) => {
            const image = new Image();
            image.src = 'data:'+mime+';base64,'+data;
            await image.decode();
            const canvas = document.createElement('canvas');
            canvas.width=2048;
            canvas.height=1304;
            const c=canvas.getContext('2d');
            c.drawImage(image,0,0,2048,1304);
            return [[600,436],[639,511],[640,512],[740,500],[820,480]].map(
                ([x,y])=>[...c.getImageData(x,y,1,1).data]);
        }""",[mime,base64.b64encode(data).decode()])
        for actual,expected in zip(colors,([0,240,144,255],[128,48,96,255],[128,48,96,255],
                                           [224,32,64,128],[0,0,0,0])):
            assert all(abs(a-b)<=2 for a,b in zip(actual,expected)),(mime,colors)
    print("Passed mixed SVG and PNG rendering, vector paths and embedded layer geometry")
    click("2×")
    expect_red((128,242,127,129),(88,166,0,0))
    click("Fit","Layers, layer 3","+90°","Layers, layer 3")
    expect_red((582,190,127,129),(620,170,0,0))
    click("Fit","Layers, layer 3","↓","Hide")
    expect_red((320,316,32,32),(300,278,0,0))
    click("Show","Opacity 100%")
    expect_red((320,316,79,81))
    click("Lower")
    expect_red((320,316,32,32))
    click("Layers, layer 2","Undo")
    expect_red((320,316,79,81))
    click("Redo")
    reload()
    expect_red((320,316,32,32))
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    expect(button("Redo")).to_be_disabled()
    expect_red((320,316,32,32))
    click("Layers, layer 2","Raise","Layers, layer 2")
    expect_red((320,316,79,81))
    click("Undo")
    expect_red((320,316,32,32))
    click("Redo")
    reload()
    expect_red((320,316,79,81))
    print("Passed mixed journal, seams, PNG, visibility, opacity, reorder, copy and replay")

    # Reopen the actual downloads. The PNG in the mixed SVG is cropped and
    # translated, while the two surrounding paths must stay independent.
    load(pixel_svg,"Pixels · Layer 2")
    expect(button("Pixel brush")).to_be_enabled()
    expect_red((180,240,32,32),(320,240,236,242),(420,240,253,255))
    # An outside editor may start directly with an image and no vector base.
    first_image = ET.fromstring(pixel_svg).find(".//{*}image")
    load(SVG+ET.tostring(first_image)+b"</svg>","Pixels · Layer 2")
    expect_red((180,240,32,32),(320,240,236,242),(420,240,253,255))
    click("Red")
    drag(160,240,220,240)
    reload()
    expect_red((180,240,210,210))
    click("Undo")
    expect_red((180,240,32,32))
    load(svg)
    expect_red((300,278,0,0),(319,315,127,129),(320,316,127,129),(370,310,238,241))
    click("Layers, layer 3","↓","Hide")
    expect_red((320,316,32,32),(300,278,0,0))
    click("Show","Layers, layer 2","Red")
    expect(button("Pixel brush")).to_be_enabled()
    drag(275,316,360,316)
    expect_red((320,316,210,210),(300,278,0,0),(240,316,32,32))
    capture("mixed-reopened")
    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    damaged = svg.replace(b'data:image/png;base64,i',b'data:image/png;base64,j')
    assert damaged != svg
    chooser.value.set_files(dict(name="Broken.svg",mimeType="image/svg+xml",buffer=damaged))
    expect(page.get_by_text("Cannot import this SVG.",exact=False)).to_be_visible()
    page.reload()
    expect(button("Undo")).to_be_enabled()
    expect_red((320,316,210,210),(300,278,0,0))
    click("Undo")
    expect_red((320,316,127,129))
    click("Redo")
    reload()
    expect_red((320,316,210,210),(300,278,0,0))
    print("Passed reopening SVG pixel layers, independent editing, damaged image refusal and replay")

    # Center the 2:1 image in its square before applying the group scale.
    swatch = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",struct.pack(">IIBBBBB",2,1,8,6,0,0,0))
              +png_chunk(b"IDAT",zlib.compress(b"\0"+bg*2))+png_chunk(b"IEND"))
    fitted = (SVG+b'<g transform="translate(120 100) scale(2)">'
              +b'<image width="100" height="100" href="data:image/png;base64,'
              +base64.b64encode(swatch)+b'"/></g></svg>')
    load(fitted,"Pixels · Layer 2")
    expect_red((180,240,32,32))
    fitted_svg = export()
    fitted_image = ET.fromstring(fitted_svg).find(".//{*}image")
    assert tuple(int(fitted_image.get(k)) for k in ("x","y","width","height")) == (120,150,200,100)
    fitted_png = base64.b64decode(fitted_image.get("{http://www.w3.org/1999/xlink}href").split(",")[1])
    assert struct.unpack(">II",fitted_png[16:24]) == (200,100)
    click("Red")
    drag(160,240,220,240)
    reload()
    expect_red((180,240,210,210))
    capture("svg-fitted")
    click("Undo")
    assert export() == fitted_svg
    click("Redo")
    load(export(title=MIXED_EDITABLE),"Pixels · Layer 2")
    expect_red((180,240,210,210),(280,240,32,32))
    print("Passed scaled SVG image placement, painting, undo and editable reopen")

    # Baseline and progressive scans encode the same portrait. Both
    # must rotate before fitting, and export the same lossless pixels.
    def photo_svg(data):
        return (SVG+b'<image width="1024" height="652" href="data:image/jpeg;base64,'
                +base64.b64encode(data)+b'"/></svg>')

    load(photo_svg(baseline),"Pixels · Layer 2")
    photo_copy = export()
    assert b"data:image/png;base64," in photo_copy
    load(photo_svg(progressive),"Pixels · Layer 2")
    expect_red((180,240,183,183),(955,480,76,76))
    assert export() == photo_copy
    click("Red")
    drag(120,240,250,240)
    expect_red((180,240,210,210))
    capture("svg-jpeg")
    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    chooser.value.set_files(dict(name="Partial.svg",mimeType="image/svg+xml",
                                 buffer=photo_svg(progressive[:-2])))
    expect(page.get_by_text("Cannot import this SVG.",exact=False)).to_be_visible()
    page.reload()
    expect(button("Undo")).to_be_enabled()
    expect_red((180,240,210,210),(955,480,76,76))
    click("Undo")
    assert export() == photo_copy
    print("Passed embedded JPEG orientation, progressive scans, paint and failed import recovery")

    # A 4K gradient needs over 24 MiB of shared-alpha spans. Vertical
    # prediction keeps the placement within one 16 MiB recovery record.
    def graded_image():
        width, height = 3840, 2160
        header = struct.pack(">IIBBBBB",width,height,8,6,0,0,0)
        compressor = zlib.compressobj()
        rows = []
        for y in range(256):
            period = bytes(v for x in range(256)
                           for v in (x,(x+2*y)&255,(x-y)&255,255))
            rows.append(b"\0"+period*(width//256))
        payload = b"".join(compressor.compress(rows[y%256]) for y in range(height))
        return (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",header)
                +png_chunk(b"IDAT",payload+compressor.flush())+png_chunk(b"IEND"))

    def check_gradient(inverted=False):
        # Inspect channels on both sides of tile seams, away from the stroke.
        page.wait_for_function("""inverted => {
            const byte = v => (v & 255) ^ (inverted ? 255 : 0);
            const ctx = document.querySelector('canvas').getContext('2d');
            for (const x of [447,448,895,896]) {
                for (const y of [191,192,383,384]) {
                    const [r,g,b,a] = ctx.getImageData(x,y+56,1,1).data;
                    if (r !== byte(x) || g !== byte(x+2*y)
                        || b !== byte(x-y) || a !== 255) return false;
                }
            }
            return true;
        }""",arg=inverted,timeout=30000)

    load(PAIR)
    click("Layers, layer 1")
    place_png(graded_image())
    expect(button("Pixel brush")).to_be_enabled(timeout=30000)
    expect_red((180,240,180,180),(420,240,164,164))
    check_gradient()
    click("Red")
    drag(120,240,250,240)
    expect_red((180,240,210,210),(420,240,164,164))
    capture("placed-4k")
    reload(timeout=30000)
    check_gradient()
    expect_red((180,240,210,210),(420,240,164,164))
    click("Undo")
    expect_red((180,240,180,180))
    click("Undo")
    expect_red((180,240,28,28))
    click("Redo")
    expect_red((180,240,180,180))
    click("Redo")
    expect_red((180,240,210,210))
    check_gradient()
    print("Passed detailed 4K image placement, painting, reload and undo")

    # A full-color inversion would also exceed the patch limit. The
    # recovery record needs only the 256 values shared by R, G and B.
    load(PAIR)
    click("Layers, layer 1")
    place_png(graded_image())
    expect(button("Pixel brush")).to_be_enabled(timeout=30000)
    check_gradient()
    click("Pixel brush","Adjust","Invert RGB")
    expect(button("Apply")).to_be_enabled(timeout=30000)
    check_gradient(inverted=True)
    click("Apply")
    expect(button("Adjust")).to_be_enabled(timeout=30000)
    reload(timeout=30000)
    check_gradient(inverted=True)
    click("Undo")
    check_gradient()
    click("Redo")
    check_gradient(inverted=True)
    print("Passed detailed 4K RGB inversion, reload, undo and redo")

    # Whole-layer luma commands need seven bytes independent of image size.
    def check_luma_edit(effect):
        page.wait_for_function("""effect => {
            const ctx = document.querySelector('canvas').getContext('2d');
            for (const x of [447,448,895,896]) {
                for (const y of [191,192,383,384]) {
                    const gray = Math.round((2126*(x&255)+7152*((x+2*y)&255)+722*((x-y)&255))/10000);
                    const mid = effect === "Threshold" ? (gray >= 128 ? 255 : 0) : gray;
                    const half = effect === "Colorize" ? Math.min(gray,255-gray)/2 : 0;
                    const [r,g,b,a] = ctx.getImageData(x,y+56,1,1).data;
                    if (r !== Math.round(mid-half) || g !== Math.round(mid+half)
                        || b !== g || a !== 255) return false;
                }
            }
            return true;
        }""",arg=effect,timeout=30000)

    # One whole 4K edit used to leave just 16 tiles for the next preview.
    # Reverse the inversion and apply an unrelated edit in the same layer.
    click("Pixel brush","Adjust","Invert RGB")
    expect(button("Apply")).to_be_enabled(timeout=30000)
    check_gradient()
    click("Apply")
    expect(button("Adjust")).to_be_enabled(timeout=30000)
    click("Adjust","Grayscale")
    expect(button("Apply")).to_be_enabled(timeout=30000)
    check_luma_edit("Grayscale")
    click("Apply")
    expect(button("Adjust")).to_be_enabled(timeout=30000)
    reload(timeout=30000)
    check_luma_edit("Grayscale")
    click("Undo")
    check_gradient()
    click("Undo")
    check_gradient(inverted=True)
    click("Undo")
    check_gradient()
    click("Redo","Redo","Redo")
    check_luma_edit("Grayscale")
    print("Passed consecutive 4K inversions and Grayscale, reload and three-step history")

    for effect in ("Colorize","Grayscale","Threshold"):
        load(PAIR)
        click("Layers, layer 1")
        place_png(graded_image())
        expect(button("Pixel brush")).to_be_enabled(timeout=30000)
        check_gradient()
        click("Pixel brush","Adjust",effect)
        expect(button("Apply")).to_be_enabled(timeout=30000)
        check_luma_edit(effect)
        click("Apply")
        expect(button("Adjust")).to_be_enabled(timeout=30000)
        reload(timeout=30000)
        check_luma_edit(effect)
        click("Undo")
        check_gradient()
        click("Redo")
        check_luma_edit(effect)
        print(f"Passed detailed 4K {effect} preview, reload, undo and redo")

    # A detailed 4K patch would exceed the single-record limit. Compare the
    # same sampled edges through preview, replay and both history directions.
    def paper_edges():
        page.wait_for_function("""() => {
            const ctx = document.querySelector('canvas').getContext('2d');
            for (const x of [127,128,191,192,220]) {
                for (const y of [127,128,140,191,192]) {
                    const original = [x,(x+2*y)&255,(x-y)&255];
                    const removed = Math.min(...original);
                    const bg = [28,136,117];
                    const actual = ctx.getImageData(x,y+56,1,1).data;
                    if (actual[3] !== 255 || original.some((v,i) =>
                        Math.abs(actual[i]-(v-removed+bg[i]*removed/255)) > 1.5)) return false;
                }
            }
            return true;
        }""",timeout=30000)

    load(PAIR)
    click("Layers, layer 1")
    place_png(graded_image())
    expect(button("Pixel brush")).to_be_enabled(timeout=30000)
    check_gradient()
    click("Pixel brush","Adjust","To alpha")
    expect(button("Apply")).to_be_enabled(timeout=30000)
    paper_edges()
    click("Apply")
    expect(button("Adjust")).to_be_enabled(timeout=30000)
    reload(timeout=30000)
    paper_edges()
    click("Undo")
    check_gradient()
    expect_red((220,196,220,220))
    click("Redo")
    paper_edges()
    print("Passed detailed 4K color removal, reload, undo and redo")

    # Remove scanned paper over a colored vector layer. The soft gray edge
    # becomes half-transparent black, even when the input already has alpha.
    load(PAIR)
    click("Layers, layer 1")
    bands = (bytes.fromhex("FFFFFFFF")*128+bytes.fromhex("808080FF")*32
             +bytes.fromhex("000000FF")*32+bytes.fromhex("D24E39FF")*32
             +bytes.fromhex("80808080")*32+bytes(4)*768)
    paper_png = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",struct.pack(">IIBBBBB",1024,652,8,6,0,0,0))
                 +png_chunk(b"IDAT",zlib.compress((b"\0"+bands)*652))+png_chunk(b"IEND"))
    place_png(paper_png)
    original_paper = [(112,240,255,255),(144,240,128,128),(176,240,0,0),
                      (208,240,210,210),(236,240,77,79)]
    no_paper = [(112,240,28,28),(144,240,13,15),(176,240,0,0),(236,240,20,22)]
    expect_red(*original_paper)
    click("Red","Pixel brush","Adjust","To alpha")
    expect_red(*no_paper)
    click("Black")
    expect_red((112,240,255,255),(176,240,28,28))
    click("Ink color")
    expect_red((208,240,28,28),(176,240,0,0))
    click("White")
    expect_red(*no_paper)
    slider("Transparent range",0.75)
    expect_red((144,240,28,28),(176,240,0,0))
    click("Reset")
    slider("Opaque range",0.25)
    expect_red((144,240,128,128),(112,240,28,28))
    click("Cancel")
    expect_red(*original_paper)
    reload()
    expect_red(*original_paper)
    click("Pixel brush","Adjust","To alpha")
    expect_red(*no_paper)
    expect(page.get_by_text("Preview · To alpha 0–255",exact=True)).to_be_visible()
    capture("color-to-alpha")
    page.set_viewport_size(dict(width=375,height=740))
    expect(button("Apply")).to_be_in_viewport()
    expect(button("Ink color")).to_be_in_viewport()
    capture("color-to-alpha-compact")
    click("Apply")
    expect(button("Apply")).to_be_hidden()
    page.set_viewport_size(dict(width=1024,height=768))
    expect(button("Adjust")).to_be_enabled()
    reload()
    expect_red(*no_paper)
    page.wait_for_function("""() => {
        const ctx = document.querySelector('canvas').getContext('2d');
        const samples = [[112,28,136,117],[144,14,68,59],[176,0,0,0],[236,21,102,88]];
        return samples.every(([x,r,g,b]) => {
            const actual = ctx.getImageData(x,240,1,1).data;
            return [r,g,b,255].every((v,i) => Math.abs(v-actual[i]) <= 1);
        });
    }""")
    click("Undo")
    expect_red(*original_paper)
    click("Redo")
    expect_red(*no_paper)
    click("Layers, layer 2","Lock alpha","Layers, layer 2","Pixel brush","Adjust")
    expect(button("To alpha")).to_be_disabled()
    click("Cancel","Pixel brush")
    print("Passed color removal, thresholds, cancel, alpha lock and layer history")

    # The editable file keeps the entire original plane and alpha lock,
    # including when no visible image is available to reconstruct it.
    load(editable)
    expect_red((300,278,0,0),(320,316,127,129))
    assert export(title=MIXED_EDITABLE) == editable
    click("Layers, layer 3","↓","Lock alpha","Hide","Layers, layer 2")
    page.set_viewport_size(dict(width=375,height=740))
    click(FILES)
    expect(button(MIXED_EDITABLE)).to_be_enabled()
    expect(page.get_by_text("Includes off-page pixels",exact=True)).to_be_visible()
    capture("mixed-export-compact")
    click(FILES)
    page.set_viewport_size(dict(width=1024,height=768))
    hidden = export("mixed-hidden",MIXED_EDITABLE)
    assert not ET.fromstring(hidden).findall(".//{*}image")
    load(hidden,"Layer 2 hidden")
    expect_red((320,316,32,32))
    click("Layers, layer 2","Show")
    expect(button("Unlock alpha")).to_be_enabled()
    click("Unlock alpha","Layers, layer 2","Red")
    drag(390,316,470,316)
    expect_red((420,316,210,210),(320,316,127,129))
    capture("mixed-editable-reopened")
    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    damaged = editable.replace(b'data:image/png;base64,i',b'data:image/png;base64,j')
    assert damaged != editable
    chooser.value.set_files(dict(name="Broken.svg",mimeType="image/svg+xml",buffer=damaged))
    expect(page.get_by_text("Cannot import this editable drawing.",exact=False)).to_be_visible()
    reload()
    expect_red((420,316,210,210))
    click("Undo")
    expect_red((420,316,253,255),(320,316,127,129))
    click("Redo")
    reload()
    expect_red((420,316,210,210))
    print("Passed exact mixed SVG, hidden pixels, alpha lock, full bounds, damaged preview and replay")

    from openraster_fixtures import fixtures as ora_fixtures
    ora = next(ora_fixtures())[1]
    def choose_ora(data, *, damaged=False):
        click(FILES)
        with page.expect_file_chooser() as chooser:
            click("Open artwork")
        assert ".ora" in page.locator("input[type=file]").get_attribute("accept").split(",")
        file = dict(name="Studio.ora",mimeType="image/openraster",buffer=data)
        if damaged:
            chooser.value.set_files(file)
            expect(page.get_by_text("Cannot import this editable drawing.",exact=False)).to_be_visible()
        else:
            with page.expect_navigation():
                chooser.value.set_files(file)
            expect(button("Undo")).to_be_disabled()
            expect(button("Layers, layer 3, Shade & ink")).to_be_enabled()

    def save_ora():
        click(FILES)
        with page.expect_download() as download:
            click("OpenRaster")
        assert download.value.suggested_filename == "Drawing.ora"
        payload = download.value.path().read_bytes()
        with zipfile.ZipFile(io.BytesIO(payload)) as archive:
            assert archive.testzip() is None
            assert archive.read("mimetype") == b"image/openraster"
            assert b"Shade &amp; ink" in archive.read("stack.xml")
        return payload

    # Exercise both passes of the OpenRaster encoder beyond the deflate
    # window. Keep hidden RGB in the source and clear it in the composite.
    import openraster_fixtures as raster
    from png_lines_validate import unfilter, UP
    wide_w, wide_h = 8193, 18
    wide_stack = raster.STACK.replace(b'w="97" h="81"',b'w="8193" h="18"')
    wide_row = b"".join(bytes((i%256,255-i%256,37,255 if i%7 else 0)) for i in range(wide_w))
    wide_header = struct.pack(">IIBBBBB",wide_w,wide_h,8,6,0,0,0)
    wide_source = (b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",wide_header)
                   +png_chunk(b"IDAT",zlib.compress((b"\0"+wide_row)*wide_h))+png_chunk(b"IEND"))
    choose_ora(raster.archive([raster.MIME,("stack.xml",wide_stack),("data/c.png",wide_source),
                               *raster.LAYERS[1:],*raster.PREVIEWS]))
    wide_archive = save_ora()
    with zipfile.ZipFile(io.BytesIO(wide_archive)) as archive:
        paper = ET.fromstring(archive.read("stack.xml")).find("./stack/layer[@name='Paper']")
        for member in (paper.get("src"),"mergedimage.png"):
            packed = archive.read(member)
            pixels, filters = unfilter(packed,wide_w,wide_h)
            assert UP in filters and len(packed) < wide_w*wide_h
            expected = bytearray(wide_row)
            if member == "mergedimage.png":
                for offset in range(0,len(expected),7*4):
                    expected[offset:offset+4] = bytes(4)
            assert pixels == expected*wide_h
    choose_ora(wide_archive)
    assert save_ora() == wide_archive
    print("Passed wide OpenRaster export, hidden RGB, merged preview and byte-stable reopen")

    choose_ora(ora)
    expect_red((396,340,108,114),(650,340,229,231))
    page.set_viewport_size(dict(width=320,height=640))
    click(FILES)
    expect(button("OpenRaster")).to_be_enabled()
    capture("openraster-save-compact")
    click(FILES)
    original_archive = save_ora()
    page.set_viewport_size(dict(width=1024,height=768))
    choose_ora(original_archive)
    assert save_ora() == original_archive
    original_ora = export("openraster-original",MIXED_EDITABLE)
    drag(382,330,406,345)
    expect(button("Undo")).to_be_enabled()
    painted_ora = export(title=MIXED_EDITABLE)
    painted_archive = save_ora()
    assert painted_archive != original_archive
    assert painted_ora != original_ora
    reload()
    assert export(title=MIXED_EDITABLE) == painted_ora
    click("Undo")
    assert export(title=MIXED_EDITABLE) == original_ora
    assert save_ora() == original_archive
    click("Redo")
    choose_ora(ora[:-1],damaged=True)
    reload()
    assert export(title=MIXED_EDITABLE) == painted_ora
    assert save_ora() == painted_archive
    choose_ora(painted_archive)
    assert save_ora() == painted_archive
    click("Layers, layer 3, Shade & ink","Lock alpha","Layers, layer 3, Shade & ink")
    downloads = []
    def record_download(download):
        downloads.append(download.suggested_filename)
    page.on("download",record_download)
    try:
        click(FILES,"OpenRaster")
        expect(page.get_by_text("Use editable SVG to keep alpha locks",exact=True)).to_be_visible()
        assert not downloads
        click("Undo")
        assert save_ora() == painted_archive
        assert downloads == ["Drawing.ora"]
    finally:
        page.remove_listener("download",record_download)
    print("Passed layered ORA export, stable reimport, loss refusal and retry")
    load(original_ora,"Pixels · Shade & ink")
    assert export(title=MIXED_EDITABLE) == original_ora
    click("Layers, layer 3, Shade & ink")
    expect(page.get_by_text("3/4 · Shade & ink",exact=True)).to_be_visible()
    capture("openraster-layers")
    page.set_viewport_size(dict(width=360,height=720))
    expect(page.get_by_text("3/4 · Shade & ink",exact=True)).to_be_visible()
    click("↑")
    expect(button("Layers, layer 4, 風")).to_be_visible()
    expect(page.get_by_text("4/4 · 風 · Hidden",exact=True)).to_be_visible()
    capture("openraster-compact")
    click("↓")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed OpenRaster original layers, brush edit, undo, redo, failed import, replay and editable SVG")
    click("Layers, layer 3, Shade & ink")

    # Blend each layer once, against lower artwork and never the paper.
    source = (SVG+b'<rect x="100" y="100" width="400" height="260" fill="#805030"/>'
              b'<g xmlns:i="http://www.inkscape.org/namespaces/inkscape" i:groupmode="layer">'
              b'<rect x="200" y="125" width="200" height="200" fill="#c02030"/>'
              b'<rect x="300" y="150" width="400" height="200" fill="#4080f0"/></g></svg>')
    load(source)
    expect_red((350,260,64,64))
    click("Layers, layer 2","Adjust opacity","Next blend mode")
    expect(button("Multiply")).to_be_enabled()
    expect_red((250,260,95,97),(350,260,31,33),(580,260,63,65))
    click("Next blend mode")
    expect(button("Screen")).to_be_enabled()
    expect_red((350,260,159,161),(580,260,63,65))
    capture("screen-preview")
    click("Previous blend mode")
    slider("Layer opacity",0.5)
    expect_red((350,260,78,82),(580,260,156,162))
    click("Cancel")
    expect_red((350,260,64,64))
    expect(button("Undo")).to_be_disabled()
    click("Adjust opacity","Previous blend mode")
    expect(button("Luminosity")).to_be_enabled()
    click("Luminosity","Next blend mode","Apply")
    expect_red((350,260,31,33))
    capture("layer-blend")
    png = export(title="PNG  2048×1304")
    colors = page.evaluate("""async data => {
        const image = new Image();
        image.src = 'data:image/png;base64,' + data;
        await image.decode();
        const canvas = document.createElement('canvas');
        canvas.width = image.width;
        canvas.height = image.height;
        const c = canvas.getContext('2d');
        c.drawImage(image,0,0);
        return [350,580,720].map(x=>[...c.getImageData(2*x,400,1,1).data]);
    }""",base64.b64encode(png).decode())
    assert abs(colors[0][0]-32) <= 1 and colors[0][3] == 255, colors
    assert colors[1] == [64,128,240,255] and colors[2] == [0,0,0,0], colors
    saved = export("layer-blend")
    assert ET.fromstring(saved).findall("{*}g")[1].get("style") == "mix-blend-mode:multiply"
    click("Undo")
    expect(button("Undo")).to_be_disabled()
    expect_red((350,260,64,64))
    click("Redo")
    reload()
    expect_red((350,260,31,33))
    assert export() == saved
    load(export(title=EDITABLE))
    assert export() == saved
    load(saved)
    expect_red((350,260,31,33))
    assert export() == saved
    print("Passed layer blending, transparent backdrop, opacity, undo, replay and SVG")

    # Imported clipping boundaries stay editable independently of source definitions.
    masked = (SVG + b'<defs><clipPath id="ring" transform="translate(50 0)">'
              b'<path style="clip-rule:evenodd" d="M50 100H450V400H50Z M180 175H300V310H180Z"/>'
              b'</clipPath></defs><g transform="translate(50 0)" opacity=".5" clip-path="url(#ring)">'
              b'<rect width="600" height="440" fill="blue"/></g></svg>')
    load(masked)
    expect_red((110,260,250,255),(190,260,126,129),(350,260,250,255),(460,260,126,129))
    imported_clip = export("import-clip")
    # Inkscape 1.4.4 ignores transforms on clipPath. Check the source
    # against the browser's SVG renderer, independent of Ink's importer.
    assert page.evaluate("""async ([original, saved]) => {
        const render = async text => {
            const img = new Image();
            img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(text);
            await img.decode();
            const canvas = document.createElement("canvas");
            canvas.width = 1024;
            canvas.height = 652;
            const ctx = canvas.getContext("2d");
            ctx.drawImage(img,0,0,1024,652);
            return ctx.getImageData(0,0,1024,652).data;
        };
        const [a,b] = await Promise.all([render(original),render(saved)]);
        return a[4*(260*1024+190)+3] === 128 && a[4*(260*1024+350)+3] === 0 &&
            a.every((v,i) => v === b[i]);
    }""", [masked.decode(), imported_clip.decode()])
    load(imported_clip)
    assert export() == imported_clip
    click("Layers, layer 1","Release","Layers, layer 1")
    expect_red((110,260,126,129),(350,260,126,129))
    click("Undo")
    assert export() == imported_clip
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    assert export() == imported_clip
    load(export(title=EDITABLE))
    assert export() == imported_clip
    click("Layers, layer 1","Hide","Layers, layer 1")
    expect_red((190,260,250,255),(460,260,250,255))
    click("Undo")
    expect_red((190,260,126,129),(350,260,250,255))
    print("Passed ordinary clipping, layer opacity, plain and editable reopen, release and compact")

    # Draw Inside clips author ink without trimming it or filling compound holes.
    ring = (SVG + b'<path fill="#EB7740" fill-rule="evenodd" d="M150 180H560V390H150Z '
            b'M280 240H390V330H280Z"/></svg>')
    load(ring)
    original = export()
    click("Edit","Box","Select all","Align","Layer")
    expect(button("Inside")).to_be_enabled()
    capture("inside-panel")
    click("Inside")
    expect(button("Layers, layer 2")).to_be_enabled()
    click("Undo")
    assert export() == original
    click("Redo")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        const feed = (type,x) => canvas.dispatchEvent(new PointerEvent(type,
            {pointerType:"pen",pointerId:36,clientX:x,clientY:340,button:0,buttons:1,pressure:1}));
        feed("pointerdown",100);
        for (let i=1;i<=16550;i++) feed("pointermove",100+i/32);
        window.endLine=()=>feed("pointerup",655);
    }""")
    clipped = [(120,340,250,255),(190,340,0,110),(320,340,250,255),(510,340,0,110),(590,340,250,255)]
    expect_red(*clipped)
    page.evaluate("endLine()")
    expect_red(*clipped)
    capture("inside")
    shown = export("inside")
    root = ET.fromstring(shown)
    assert root.find(".//{*}clipPath/{*}path").get("clip-rule") == "evenodd"
    assert root.findall("{*}g")[-1].get("clip-path") == "url(#inkClip2)"
    png_name = "PNG  2048×1304"
    normal = export(title=png_name)
    reload()
    assert export() == shown
    expect_red(*clipped)
    click("Layers, layer 2","Release","Layers, layer 2")
    expect_red((120,340,0,110),(320,340,0,110),(590,340,0,110))
    assert b"clipPath" not in export()
    assert normal != export(title=png_name)
    click("Undo")
    expect_red(*clipped)
    assert export() == shown
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Undo")).to_be_disabled()
    assert export() == shown
    load(export(title=EDITABLE))
    assert export() == shown
    expect_red(*clipped)
    click("Layers, layer 2","Hide","Layers, layer 2")
    assert b"clipPath" not in export()
    load(export(title=EDITABLE),"Layer 2 hidden")
    click("Layers, layer 2","Show","Opacity 100%","Draw behind","Layers, layer 2")
    expect_red((190,340,130,138),(320,340,250,255))
    drag(115,364,615,364)
    expect_red((190,364,130,138),(320,364,250,255),(590,364,250,255))
    click("Undo","Brushes, Ink","Pen","Layers, layer 2","Draw behind","Layers, layer 2")
    page.mouse.click(95,320)
    page.mouse.click(640,320)
    expect_red((190,320,130,138),(320,320,250,255),(590,320,250,255))
    expect_guide(86,311,18,18,5)
    click("Cancel","Undo")
    assert export() == shown
    click("Layers, layer 2","Lock")
    expect(button("Release")).to_be_disabled()
    click("Unlock","Outline","Layers, layer 2")
    expect_red((320,340,0,210))
    assert normal == export(title=png_name)
    print("Passed Draw Inside, live and committed holes, release, PNG, undo, replay, copy and editable SVG")

    # One selection travels across layers and stays editable at the destination.
    load(STACK)
    before_transfer = export()
    original = paths(before_transfer)
    click("Edit","Box")
    drag(87,143,211,269)
    expect(button("Apply · 1")).to_be_visible()
    click("Align","Layer")
    expect(button("Below")).to_be_disabled()
    expect(button("Above")).to_be_disabled()
    click("Cancel","Layer")
    page.set_viewport_size(dict(width=320,height=640))
    expect(button("New layer")).to_be_visible()
    capture("transfer-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    click("New layer","Layer")
    expect(button("Below · 1")).to_be_enabled()
    click("Below · 1","Layer","Above · 2","Done")
    expect(button("Apply · 1")).to_be_visible()
    click("Clear")
    moved = export("transferred")
    groups = ET.fromstring(moved).findall("{*}g")
    assert [len(g.findall("{*}path")) for g in groups] == [2,1]
    assert paths(moved) == original[1:]+original[:1]
    expect_red((340,254,28,28))
    reload()
    assert export() == moved
    click("Undo","Undo")
    assert export() == moved
    click("Undo")
    assert export() == before_transfer
    click("Redo")
    assert export() == moved
    click(FILES)
    with page.expect_navigation():
        click("Save a copy without history")
    expect(button("Layers, layer 2")).to_be_enabled()
    expect(button("Undo")).to_be_disabled()
    assert export() == moved
    load(export(title=EDITABLE))
    assert export() == moved
    click("Layers, layer 2","↓","Lock","↑","Layers, layer 2")
    click("Edit","Box","Select all","Align","Layer")
    expect(button("Below · 1")).to_be_disabled()
    click("Cancel","Done","Clear")
    print("Passed move to layer, collect, locked neighbor, history, recovery, clean copy and editable SVG")

    # Stable IDs survive stack moves, history, the replay log and editable SVG.
    load(ART)
    click("Layers, layer 1","+ Layer","Layers, layer 2")
    drag(300,310,450,310)
    expect_red((370,310,31,33))
    click("Layers, layer 2")
    expect(button("Raise")).to_be_disabled()
    click("Lower")
    expect_red((370,310,28,28))
    expect(button("↓")).to_be_disabled()
    click("↑","Hide")
    expect_red((370,310,31,33))
    click("Show","↓","Raise")
    expect_red((370,310,31,33))
    click("+ Layer","↓","Bottom")
    expect(button("Lower")).to_be_disabled()
    page.set_viewport_size(dict(width=360,height=720))
    expect(button("Top")).to_be_enabled()
    capture("layers-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Top","Layers, layer 2")
    expect_red((370,310,31,33))
    click("Undo")
    expect_red((370,310,28,28))
    click("Redo")
    expect_red((370,310,31,33))
    click("Undo")
    reordered = export("layer-order")
    assert [g.get("id") for g in ET.fromstring(reordered).findall("{*}g")] == ["layer2","layer1","layer3"]
    reload()
    assert export() == reordered
    click("Redo")
    expect_red((370,310,31,33))
    click("Undo")
    load(export(title=EDITABLE))
    assert export() == reordered
    expect_red((370,310,28,28))
    click("Layers, layer 2","Top","Layers, layer 2")
    expect_red((370,310,31,33))
    # Isolate an active translucent middle layer between two cached images.
    click("Layers, layer 2","Opacity 100%","Lower")
    expect_red((370,310,29,31))
    click("Lower")
    expect_red((370,310,28,28))
    click("Raise")
    expect_red((370,310,29,31))
    click("Layers, layer 2")
    print("Passed layer navigation, ordering, visibility, history, replay and both SVGs")

    # Inkscape-style shared colors resolve independently on edit.
    load(SVG+b'<defs xmlns:xlink="http://www.w3.org/1999/xlink">'
             b'<linearGradient id="swatches">'
             b'<stop style="stop-color:#1048a9;stop-opacity:1" offset="0"/>'
             b'<stop style="stop-color:#ef9b56;stop-opacity:1" offset="1"/>'
             b'</linearGradient>'
             b'<linearGradient id="sky" gradientUnits="userSpaceOnUse" xlink:href="#swatches" x1="20" y1="30" x2="220" y2="30"/>'
             b'<radialGradient id="glow" xlink:href="#swatches" gradientUnits="userSpaceOnUse" cx="115" cy="165" r="48" fx="115" fy="165"/>'
             b'</defs>'
             b'<g style="fill:url(#sky)">'
             b'<rect x="20" y="20" width="200" height="70"/>'
             b'<rect x="40" y="110" width="150" height="110" style="fill:url(#glow)"/>'
             b'<rect x="195" y="110" width="25" height="110" style="fill:#1048a9"/>'
             b'</g>'+b'</svg>')
    templates = export("templates")
    graph = ET.fromstring(templates)
    assert len(graph.findall(".//{*}linearGradient")) == 1
    assert len(graph.findall(".//{*}radialGradient")) == 1
    assert graph.findall(".//{*}path")[2].get("fill") == "rgb(16,72,169)"
    assert b"href=" not in templates
    load(export(title=EDITABLE))
    assert export() == templates
    print("Passed shared template stops and group, inline and solid overrides")

    # Resolve each paint server in its own local geometry before editing.
    load(SVG+b'<defs>'
             b'<linearGradient id="sky" x1="10%" x2="90%">'
             b'<stop offset="0" stop-color="#154d97"/>'
             b'<stop offset="1" stop-color="#7bd7b8"/>'
             b'</linearGradient>'
             b'<radialGradient id="sun">'
             b'<stop offset="0%" stop-color="#ffd95b"/>'
             b'<stop offset="100%" stop-color="#de5820"/>'
             b'</radialGradient>'
             b'</defs>'
             b'<rect x="100" y="80" width="400" height="110" fill="url(#sky)"/>'
             b'<path d="M200 270C560 270 560 530 200 530Z" fill="url(#sky)"/>'
             b'<rect x="610" y="120" width="260" height="380" fill="url(#sun)"/>'+b'</svg>')
    fitted = export("fitted")
    graph = ET.fromstring(fitted)
    linear = graph.findall(".//{*}linearGradient")
    assert len(linear) == 2 and len(graph.findall(".//{*}radialGradient")) == 1
    for ramp, interval in zip(linear,[[140,460],[227,443]]):
        check_close([float(ramp.get(k)) for k in ("x1","x2")],interval)
    load(export(title=EDITABLE))
    assert export() == fitted
    click("Brushes, Ink","Shape","Pie")
    drag(500,346,590,466)
    reload()
    click("Undo")
    assert export() == fitted
    capture("fitted")
    print("Passed object-relative gradients, percentages, default radial, replay and local extrema")

    # General SVG arcs become editable cubics, including relative repeated commands.
    load(SVG+b'<path fill="#1c8875" d="M200 250 A120 80 35 1 1 380 260 L260 380 Z"/>'
             b'<path fill="none" stroke="#eb7740" stroke-width="9" stroke-linejoin="round" '
             b'stroke-linecap="round" d="M500 340 a20 10 -17 0 1 180 0 95 65 22 0 0 160 0"/></svg>')
    imported_arcs = export("import-arcs")
    face, wave = paths(imported_arcs)
    assert face.endswith("Z") and face.count("C") >= 5 and wave.count("C") >= 5
    check_close(numbers(wave)[:2]+numbers(wave)[-2:],[500,340,840,340])
    load(export(title=EDITABLE))
    assert export() == imported_arcs
    load(imported_arcs)
    assert paths(export()) == [face,wave]
    print("Passed rotated SVG arcs through ordinary and editable import and export")

    # Twist rotates only the valleys. Round keeps the anchors editable.
    load(LEAF)
    click("Brushes, Ink","Shape","Star")
    nib_value("Star twist",0.75)
    nib_value("Shape roundness",1)
    page.mouse.move(275,144)
    page.mouse.down()
    page.mouse.move(555,424,steps=5)
    expect_red((415,284,215,245))
    capture("star-twist-preview")
    page.keyboard.press("Escape")
    page.mouse.up()
    expect(button("Undo")).to_be_disabled()
    drag(275,144,555,424)
    star_art = export("star-twist")
    twisted = paths(star_art)[-1]
    assert len(paths(star_art)) == 2 and twisted.count("C") == 10 and twisted.endswith("Z")
    theta = 1.45*math.pi/5
    check_close(numbers(twisted)[:2]+numbers(twisted)[6:8],
                [415,88,415+70*math.sin(theta),228-70*math.cos(theta)])
    click("Polygon")
    expect(button("Star twist")).to_be_hidden()
    expect(button("Shape roundness")).to_have_value("0")
    nib_value("Shape roundness",0.5)
    drag(615,144,895,424)
    both = export("rounded-shapes")
    assert paths(both)[-1].count("C") == 6
    check_close(numbers(paths(both)[-1])[:4],[755,88,755+140*2/3*math.tan(math.pi/12),88])
    click("Star")
    expect(button("Shape roundness")).to_have_value("1")
    expect(button("Star twist")).to_have_value("0.75")
    capture("rounded-shapes")
    click("Undo")
    assert export() == star_art
    click("Redo")
    reload()
    assert export() == both
    click("Brushes, Ink","Shape","Star")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    nib_value("Star twist",0)
    nib_value("Shape roundness",1)
    for label in ("Star twist","Shape roundness","Star inner radius","More tips"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        rect = button(label).bounding_box()
        assert min(rect["width"],rect["height"]) >= 44
    capture("star-compact")
    slider("Star twist",0.5)
    expect(button("Star twist")).to_have_value("0.5")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed rounded polygons, star twist, preview cancellation, compact controls, undo and reload")

    # Editable spirals. Clockwise increases page angle from the inside out.
    load(LEAF)
    click("Brushes, Ink","Shape","Equal sides","Arc","Spiral")
    expect(button("Equal sides")).to_be_disabled()
    expect(button("Outlined shape")).to_be_disabled()
    page.mouse.click(350,306)
    expect(button("Undo")).to_be_disabled()
    page.mouse.move(350,306)
    page.mouse.down()
    page.mouse.move(490,306,steps=5)
    expect_red((489,306,215,245))
    capture("spiral-preview")
    page.keyboard.press("Escape")
    page.mouse.up()
    expect(button("Undo")).to_be_disabled()
    expect_red((489,306,255,255))
    drag(350,306,490,306)
    even = export()
    first = paths(even)[-1]
    assert len(paths(even)) == 2 and not first.endswith("Z") and first.count("C") >= 24
    check_close(numbers(first)[:2]+numbers(first)[-2:],[350,250,490,250])
    click("Coil","CW","More turns")
    expect(page.get_by_text("3.25 turns",exact=True)).to_be_visible()
    drag(746,306,746,446)
    coils = export("spirals")
    second = paths(coils)[-1]
    assert len(paths(coils)) == 3 and not second.endswith("Z") and second.count("C") >= 26
    check_close(numbers(second)[:2]+numbers(second)[-2:],[746-140*.8**3.25,250,746,390])
    capture("spiral-coil")
    click("Undo")
    assert export() == even
    click("Redo","Ellipse")
    expect(button("Arc start")).to_be_visible()
    expect(button("Equal sides")).to_have_attribute("aria-pressed","true")
    click("Full")
    expect(button("Filled shape")).to_be_enabled()
    click("Spiral")
    expect(button("CCW")).to_be_visible()
    nib_value("Radius retained",1)
    click("Even","Fewer turns")
    nib_value("Center opening",1)
    click("Coil")
    expect(button("Radius retained")).to_have_value("1")
    click("Even")
    expect(button("Center opening")).to_have_value("1")
    click("Layers, layer 1","+90°","Layers, layer 1")
    drag(300,310,450,310)
    points = numbers(paths(export())[-1])
    check_close(points[:2]+points[-2:],[440,403,440,388])
    click("Undo","Fit")
    assert export() == coils
    reload()
    assert export() == coils
    load(export(title=EDITABLE))
    assert export() == coils
    click("Edit")
    page.mouse.click(490,306)
    click("Path")
    drag(490,306,530,330)
    click("Done")
    edited = export()
    check_close(numbers(paths(edited)[1])[-2:],[530,274])
    assert paths(edited)[2] == second
    click("Undo")
    assert export() == coils
    load(coils)
    page.set_viewport_size(dict(width=320,height=680))
    click("Brushes, Ink","Shape","Spiral")
    nib_value("Spiral turns",1)
    expect(button("More turns")).to_be_disabled()
    for label in ("Spiral","Even","Coil","CW","Fewer turns","More turns","Spiral turns","Center opening","Type"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        rect = button(label).bounding_box()
        assert min(rect["width"],rect["height"]) >= 44
    capture("spiral-compact")
    nib_value("Spiral turns",0)
    expect(button("Fewer turns")).to_be_disabled()
    click("Type","Cancel")
    expect(button("Spiral turns")).to_be_enabled()
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed editable spirals, winding, preview, cancel, rotation, settings, compact, undo, recovery and nodes")

    # Ellipse sectors share the ordinary editable path format.
    load(LEAF)
    click("Brushes, Ink","Shape","Arc")
    expect(button("Outlined shape")).to_be_disabled()
    drag(250,156,450,356)
    click("Pie")
    expect(button("Filled shape")).to_be_enabled()
    drag(500,156,700,356)
    click("Chord","CW")
    drag(950,356,750,156)
    sectors = export("sectors")
    arcs = paths(sectors)
    assert len(arcs) == 4
    assert not arcs[1].endswith("Z") and arcs[1].count("C") == 2
    assert arcs[2].endswith("Z") and arcs[3].endswith("Z")
    check_close(numbers(arcs[1])[:2]+numbers(arcs[1])[-2:],[350,100,450,200])
    check_close(numbers(arcs[2])[-4:],[700,200,600,200])
    check_close(numbers(arcs[3])[-2:],[750,200])
    click("Undo")
    assert paths(export()) == arcs[:-1]
    click("Redo","CCW")
    slider("Arc start",.5)
    slider("Arc span",.5)
    capture("sectors")
    drag(300,386,600,526)
    semicircle = paths(export())[-1]
    check_close(numbers(semicircle)[:2]+numbers(semicircle)[-2:],[450,470,450,330])
    click("Full")
    drag(700,386,860,526)
    assert len(paths(export())) == 6
    click("Undo","Undo")
    reload()
    assert export() == sectors
    page.set_viewport_size(dict(width=340,height=730))
    click("Brushes, Ink","Shape","Pie")
    expect(button("Arc span")).to_be_visible()
    capture("sectors-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed open arc, pie, reverse chord, angle controls, full ellipse, undo and replay")

    # Outline is a presentation choice. The obscured edge should become visible.
    load(PAIR)
    original = export()
    png_name = "PNG  2048×1304"
    normal = export(title=png_name)
    assert normal.startswith(b"\x89PNG")
    expect_red((150,220,28,28),(380,220,235,235))
    click("Layers, layer 1","Outline")
    expect_red((150,220,250,255),(380,220,0,195),(370,220,250,255))
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=340,height=720))
    expect(button("Preview")).to_be_enabled()
    capture("outline-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Layers, layer 1")
    expect_red((380,220,0,195))
    assert export() == original
    assert export(title=png_name) == normal
    # A long opaque gesture can build a cached, colored live prefix. On
    # commit the same image must display only the single-point centerline.
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        const feed = (type,x) => canvas.dispatchEvent(new PointerEvent(type,
            {pointerType:"pen",pointerId:36,clientX:x,clientY:480,button:0,buttons:1,pressure:1}));
        feed("pointerdown",120);
        for (let i=1;i<=16550;i++) feed("pointermove",120+i/32);
        window.endLine=()=>feed("pointerup",665);
    }""")
    expect_red((210,478,0,110))
    page.evaluate("endLine()")
    expect(button("Undo")).to_be_enabled()
    expect_red((210,480,0,195),(210,478,250,255))
    capture("outline")
    click("Layers, layer 1","Preview","Layers, layer 1")
    expect_red((150,220,28,28),(380,220,235,235),(210,478,0,110))
    click("Undo")
    assert export()==original
    print("Passed Outline, obscured edges, PNG, SVG, live prefix and Preview")

    # Rotate the view without editing the drawing.
    load(ART)
    straight = export()
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        function touch(type,id,x,y) {
            canvas.dispatchEvent(new PointerEvent("pointer"+type,{pointerType:"touch",pointerId:id,
                clientX:x,clientY:y,button:0,buttons:type==="up"?0:1,pressure:.5}));
        }
        touch("down",41,412,382); touch("down",42,612,382);
        touch("move",41,512,282); touch("move",42,512,482);
        touch("up",41,512,282); touch("up",42,512,482);
    }""")
    expect(button("Fit")).to_be_enabled()
    expect_red((538,220,28,28),(610,500,235,235),(430,699,55,55),(75,250,0,50))
    expect(button("Undo")).to_be_disabled()
    assert export() == straight
    click("Layers, layer 1")
    capture("turned")
    click("−90°")
    expect_red((350,300,28,28),(538,220,250,255))
    click("+90°","Layers, layer 1")
    expect_red((538,220,28,28))
    drag(60,320,245,320)
    expect(button("Undo")).to_be_disabled()
    drag(300,310,450,310)
    expect_red((370,310,31,33))
    vertical = export()
    assert len(paths(vertical)) == 4
    points = numbers(paths(vertical)[-1])
    check_close(points[:2]+points[-2:],[440,538,440,388])
    click("Fit")
    expect_red((440,520,31,33),(350,300,28,28))
    click("Layers, layer 1")
    slider("View angle",.625)
    click("Layers, layer 1")
    expect_red((430,210,28,28))
    assert export() == vertical
    reload()
    expect(button("2×")).to_be_enabled()
    expect_red((440,520,31,33))
    click("Undo")
    assert export() == straight
    print("Passed two-finger twist, cache, clipping, angle control, inverse drawing, fit, SVG and reload")

    load(ART)
    initial = export()
    click("Edit")
    page.mouse.click(605,246)
    click("Path","Offset","Inset","Larger offset","Original")
    expect(button("Apply")).to_be_disabled()
    expect(button("Copy")).to_be_disabled()
    click("Preview")
    slider("Offset distance",0.9)
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    assert export()==initial
    click("Path","Offset","Inset","Apply")
    inset = export("inset")
    check_close(numbers(paths(inset)[1]),[613,198,662,198,662,262,613,262])
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==inset
    click("Edit")
    page.mouse.click(613,254)
    click("Path","Offset","Larger offset")
    expect(button("Copy")).to_be_enabled()
    capture("outset")
    click("Copy")
    expanded = export("outset")
    assert paths(expanded)[:-1]==paths(inset)
    check_close(numbers(paths(expanded)[-1]),[604,189,671,189,671,271,604,271])
    click("Undo")
    assert export()==inset
    click("Redo")
    reload()
    assert export()==expanded
    load(export(title=EDITABLE))
    assert export()==expanded
    print("Passed Offset comparison, refusal, inset, outset copy, undo and recovery")

    # Offset smooth curves and choose an outside join on a compact screen.
    load(SVG + b'<circle fill="#1c8875" cx="320" cy="250" r="100"/></svg>')
    disk = export()
    click("Edit")
    page.mouse.click(320,206)
    click("Path","Offset","Inset")
    slider("Offset distance",.95)
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Offset","Inset","Apply")
    smaller = export("offset-disk")
    assert "C" in paths(smaller)[0] and smaller != disk
    reload()
    assert export() == smaller
    click("Undo")
    assert export() == disk
    click("Redo")
    assert export() == smaller
    load(ART)
    original = export()
    click("Edit")
    page.mouse.click(605,246)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Path","Offset","Bevel","Miter","Round")
    for label in ("Inset","Outset","Miter","Round","Bevel"):
        box = button(label).bounding_box()
        assert box and box["width"] >= 44 and box["height"] >= 44
    capture("offset-round-compact")
    click("Copy")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    rounded = export("offset-round")
    assert paths(rounded)[:-1] == paths(original) and paths(rounded)[-1].count("C") == 4
    saved_round = export(title=EDITABLE)
    reload()
    assert export() == rounded
    click("Undo")
    assert export() == original
    load(saved_round)
    assert export() == rounded
    load(ART)
    click("Edit")
    page.mouse.click(605,246)
    click("Path","Offset","Bevel","Apply")
    bevel = export("offset-bevel")
    assert len(numbers(paths(bevel)[1])) == 16 and "C" not in paths(bevel)[1]
    reload()
    assert export() == bevel
    print("Passed curved inset, collapsed inset refusal, round copy and bevel replacement")

    # Offset a counter in the opposite direction to the outside edge.
    load(SVG + b'<path fill="#1c8875" fill-rule="evenodd" d="M180 150H480V450H180Z M250 220H410V380H250Z"/></svg>')
    box_ring = export()
    click("Edit")
    page.mouse.click(180,306)
    click("Path","Offset","Round","Original","Preview","Apply")
    rim = export("offset-hole")
    assert paths(rim)[0].count("M") == 2 and paths(rim)[0].count("C") == 4
    assert b'evenodd' in rim
    reload()
    assert export() == rim
    click("Undo")
    assert export() == box_ring
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == rim
    print("Passed compound Offset hole direction, fill rule, history and editable SVG")

    covered = (SVG + b'<path fill="#204060" d="M 200 200 L 320 200 L 320 320 L 200 320 Z"/>'
               b'<path fill="#E08040" d="M 100 100 L 500 100 L 500 400 L 100 400 Z"/></svg>')
    load(covered)
    original = export()
    click("Edit")
    page.mouse.click(242,298)
    def selected_color():
        return button("Selection color").input_value().lower()
    assert selected_color()=="#e08040"
    click("Behind")
    expect(button("Selection color")).to_have_value("#204060")
    capture("behind")
    click("Behind")
    expect(button("Selection color")).to_have_value("#e08040")
    click("Behind")
    expect(button("Selection color")).to_have_value("#204060")
    page.mouse.click(400,298)
    expect(button("Selection color")).to_have_value("#e08040")
    page.mouse.click(242,298)
    click("Behind")
    expect(button("Selection color")).to_have_value("#204060")
    expect(button("Undo")).to_be_disabled()
    drag(200,256,172,225)
    edited = export("covered")
    check_close(numbers(paths(edited)[0]),[172,169,320,200,320,320,200,320])
    assert paths(edited)[1]==paths(original)[1]
    click("Undo")
    assert export()==original
    click("Redo")
    reload()
    assert export()==edited
    print("Passed selection through cover, wrap, covered drag, original order, undo and recovery")

    endpoints = (SVG + b'<path fill="#204060" d="M 100 100 L 200 100 L 200 200 L 100 200 Z"/>'
                 b'<path fill="#E08040" d="M 700 300 L 800 300 L 800 400 L 700 400 Z"/></svg>')
    load(endpoints)
    initial = export()
    click("Edit","Box","Select all","Align","Blend","Next","Previous","Reverse","Reverse")
    click("Cancel","Done")
    expect(button("Undo")).to_be_disabled()
    assert export() == initial
    click("Align","Blend","Fewer steps","Fewer steps")
    expect(button("Fewer steps")).to_be_disabled()
    def blend_pixel():
        return page.evaluate("""() => Array.from(document.querySelector("canvas").getContext("2d")
                                                   .getImageData(450,306,1,1).data)""")
    assert blend_pixel()==[128,96,80,255]
    capture("blend")
    page.set_viewport_size(dict(width=420,height=760))
    page.wait_for_function("document.querySelector('canvas').width===420")
    expect(button("Fewer steps")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((450,306,128,128))
    click("Next","Next")
    expect(button("Apply")).to_be_disabled()
    assert blend_pixel()!=[128,96,80,255]
    click("Previous","Previous","Apply")
    result = export("blend")
    assert len(paths(result))==3 and paths(result)[:2]==paths(initial)
    check_close(numbers(paths(result)[2]),[400,200,500,200,500,300,400,300])
    assert ET.fromstring(result).findall(".//{*}path")[2].get("fill")=="rgb(128,96,80)"
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    load(export("blend-editable",EDITABLE))
    assert paths(export())==paths(result)
    print("Passed Blend phase, cancellation, collapsed preview, geometry, paint, single undo and recovery")

    unequal = (SVG + b'<path fill="#204060" d="M100 100 L220 100 L100 220 Z"/>'
               b'<path fill="#E08040" d="M700 300 L820 300 L820 420 L700 420 Z"/></svg>')
    load(unequal)
    initial = export()
    click("Edit","Box","Select all","Align","Blend","Next","Reverse","Cancel","Done")
    assert export()==initial
    expect(button("Undo")).to_be_disabled()
    click("Align","Blend","Fewer steps","Fewer steps","Next","Next","Next","Next")
    assert blend_pixel()==[128,96,80,255]
    capture("blend-triangle")
    click("Apply")
    result = export("blend-triangle")
    assert paths(result)[:2]==paths(initial) and len(paths(result))==3
    check_close(numbers(paths(result)[2]),[400,200,505,200,520,220,490,290,420,320,400,305])
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    load(export("blend-triangle-editable",EDITABLE))
    assert paths(export())==paths(result)

    arch = (SVG + b'<path fill="none" stroke="#204060" stroke-width="4" stroke-linecap="round" stroke-linejoin="round" d="M100 100 C100 180 220 180 220 100"/>'
            b'<path fill="none" stroke="#E08040" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M700 300 L760 360 L820 300"/></svg>')
    load(arch)
    initial = export()
    assert len(paths(initial))==2 and all("Z" not in d.upper() for d in paths(initial))
    click("Edit","Box","Select all","Align","Blend","Fewer steps","Fewer steps")
    expect(button("Next")).to_be_disabled()
    expect(button("Previous")).to_be_disabled()
    click("Reverse","Reverse","Apply")
    result = export("blend-arch")
    assert paths(result)[:2]==paths(initial) and len(paths(result))==3
    check_close(numbers(paths(result)[2]),[400,200,410,230,435,250,460,260,485,250,510,230,520,200])
    reload()
    assert export()==result
    print("Passed unequal Blend seams, triangle, exact split arch, original paths, undo and replay")

    load(endpoints)
    initial = export()
    click("Edit","Box","Select all")
    page.set_viewport_size(dict(width=320,height=700))
    click("Align","Blend","Spacing")
    expect(button("Even")).to_have_attribute("aria-pressed","true")
    expect(button("Cluster strength")).to_be_disabled()
    expect(button("Neutral")).to_be_disabled()
    click("Center")
    nib_value("Cluster strength",0.5)
    nib_value("Color bias",0)
    expect(button("Apply")).to_be_in_viewport()
    expect(button("Center")).to_be_in_viewport()
    capture("blend-spacing-compact")
    click("End","Ends","Neutral")
    expect(button("Neutral")).to_be_disabled()
    page.keyboard.press("Escape")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Done")
    expect(button("Undo")).to_be_disabled()
    assert export()==initial
    click("Align","Blend","Spacing","Start")
    def expect_blend_color(rgba):
        page.wait_for_function("""rgba => {
            const ctx = document.querySelector("canvas").getContext("2d");
            return ctx.getImageData(310,260,1,1).data.every((v,i)=>v===rgba[i]);
        }""", arg=rgba)
    expect_blend_color([80,80,88,255])
    nib_value("Cluster strength",0.5)
    expect_blend_color([255,255,255,255])
    click("Steps","More steps","Fewer steps","Spacing")
    assert float(button("Cluster strength").input_value())==0.5
    nib_value("Cluster strength",1)
    nib_value("Color bias",1)
    expect_blend_color([116,92,82,255])
    click("Neutral")
    expect_blend_color([80,80,88,255])
    nib_value("Color bias",1)
    click("Steps","Spacing")
    expect(button("Start")).to_have_attribute("aria-pressed","true")
    assert float(button("Color bias").input_value())==1
    capture("blend-spacing")
    click("Apply")
    result = export("blend-spacing")
    assert len(paths(result))==5 and paths(result)[:2]==paths(initial)
    for shape,x,y in zip(paths(result)[2:],[137.5,250,437.5],[112.5,150,212.5]):
        check_close(numbers(shape),[x,y,x+100,y,x+100,y+100,x,y+100])
    # The second step sits a quarter of the way across, with 7/16 front color.
    assert ET.fromstring(result).findall(".//{*}path")[3].get("fill")=="rgb(116,92,82)"
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    load(export("blend-spacing-editable",EDITABLE))
    assert paths(export())==paths(result)
    print("Passed Blend spacing, compact controls, color bias, Escape, undo and recovery")

    spine_art = (endpoints[:-6] + b'<path fill="none" stroke="#102040" stroke-width="3" '
                 b'stroke-linecap="round" stroke-linejoin="round" d="M480 80 L480 480"/></svg>')
    load(spine_art)
    initial = export()
    click("Edit","Box","Select all","Align","Blend")
    expect(button("Spine 1/1")).to_be_disabled()
    expect(page.get_by_text("Blend · 5 copies · Open",exact=True)).to_be_visible()
    expect_red((460,336,128,128))
    capture("blend-spine")
    click("Backwards","Follow")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width===360")
    for name in ("Backwards","Follow"):
        expect(button(name)).to_have_attribute("aria-pressed","true")
    expect(button("Apply")).to_be_in_viewport()
    capture("blend-spine-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    expect_red((460,136,224,224))
    expect(button("Follow")).to_have_attribute("aria-pressed","true")
    page.keyboard.press("Escape")
    click("Done")
    expect(button("Undo")).to_be_disabled()
    assert export()==initial
    click("Align","Blend","Follow","Backwards","Spacing","Start","Steps","Apply")
    result = export("blend-spine")
    assert len(paths(result))==8 and paths(result)[:3]==paths(initial)
    for shape,y in zip(paths(result)[3:],[480,455,380,255,80]):
        check_close(numbers(shape),[430,y+50,430,y-50,530,y-50,530,y+50])
    assert ET.fromstring(result).findall(".//{*}path")[5].get("fill")=="rgb(80,80,88)"
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    load(export("blend-spine-editable",EDITABLE))
    assert paths(export())==paths(result)

    loops = (endpoints[:-6] + b'<path fill="#4A7A8A" d="M340 80 L640 80 L640 480 L340 480 Z"/></svg>')
    load(loops)
    initial = export()
    click("Edit","Box","Select all","Align","Blend")
    expect(page.get_by_text("Blend · 5 copies · Loop",exact=True)).to_be_visible()
    click("Spine 1/3","Spine 2/3")
    expect(button("Spine 3/3")).to_be_enabled()
    click("Apply")
    result = export("blend-loop")
    assert len(paths(result))==8 and paths(result)[:3]==paths(initial)
    # Five equal intervals around a 1400-unit loop. The last returns to the seam.
    check_close(numbers(paths(result)[3]),[290,30,390,30,390,130,290,130])
    check_close(numbers(paths(result)[7]),[290,310,390,310,390,410,290,410])
    click("Undo")
    assert export()==initial
    print("Passed Blend spine choices, compact preview, rotation, travel, spacing, seam, undo and replay")

    palette_art = (SVG + b'<path fill="#1C8875" d="M100 100 L320 100 L320 300 L100 300 Z"/>'
        b'<path fill="#EB7740" d="M260 200 L440 200 L440 360 L260 360 Z"/>'
        b'<path fill="#3757AA" d="M500 100 L680 100 L680 220 L500 220 Z"/>'
        b'<path fill="none" stroke="#1C8875" opacity="0.5019607843137255" stroke-width="16" '
        b'stroke-linejoin="round" stroke-linecap="round" d="M510 330 L680 330"/>'
        b'<path fill="#1C8875" d="M800 100 L920 100 L920 200 L800 200 Z"/></svg>')
    load(palette_art)
    initial = export()
    click("Edit","Box")
    drag(80,132,714,450)
    expect(button("Apply · 4")).to_be_visible()
    click("Palette")
    expect(button("Apply")).to_be_disabled()
    expect(button("Replacement color")).to_have_value("#1c8875")
    click("Cycle colors")
    expect_red((175,210,233,237),(290,300,53,57),(563,210,26,30),(840,210,26,30))
    click("Original")
    expect_red((175,210,26,30),(290,300,233,237))
    click("Preview","Reset")
    expect(button("Apply")).to_be_disabled()
    click("Cycle colors","Cancel")
    assert export() == initial
    click("Palette","Cycle colors")
    page.keyboard.press("Escape")
    expect(button("Palette")).to_be_visible()
    assert export() == initial
    click("Palette")
    button("Replacement color").fill("#5b29bf")
    click("Pin","Cycle colors")
    expect(button("Replacement color")).to_be_disabled()
    expect_red((175,210,89,93),(290,300,53,57),(563,210,233,237),(580,386,171,175),(840,210,26,30))
    click("Next")
    expect(button("Replacement color")).to_have_value("#3757aa")
    click("Previous")
    capture("palette")
    click("Apply","Clear")
    result = export("palette")
    assert paths(result) == paths(initial)
    entries = ET.fromstring(result).findall(".//{*}path")
    assert entries[0].get("fill") == entries[3].get("stroke") == "rgb(91,41,191)"
    assert math.isclose(float(entries[3].get("opacity")),128/255)
    assert entries[4].get("fill") == "rgb(28,136,117)"
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == result
    load(export(title=EDITABLE))
    assert export() == result
    print("Passed grouped palette, pinned rotation, overlap preview, cancel, opacity, undo and replay")

    # Decimal paint opacity on ordinary art. A bad final shape must not replace it.
    translucent = (SVG + b'<rect x="100" y="100" width="120" height="120" fill="blue" fill-opacity=".5"/>'
                   b'<rect x="300" y="100" width="120" height="120" fill="green" opacity=".5"/>'
                   b'<path d="M100 300H420" fill="none" stroke="black" stroke-width="24" '
                   b'stroke-opacity=".125" stroke-linecap="round"/></svg>')
    load(translucent)
    expect_red((150,206,125,129),(350,206,125,129),(200,356,221,225))
    initial = export("decimal-alpha")
    load(initial)
    assert export() == initial
    load(export(title=EDITABLE))
    assert export() == initial
    click("Edit")
    page.mouse.click(150,206)
    click("Select same","Opacity")
    expect(button("Apply · 2")).to_be_visible()
    drag(150,206,300,206)
    shifted = export()
    expect_red((150,206,250,255),(300,206,125,129),(500,206,125,129),(200,356,221,225))
    reload()
    assert export() == shifted
    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    bad = translucent.replace(b'</svg>', b'<rect width="10" height="10" stroke="blue" opacity=".5"/></svg>')
    chooser.value.set_files(dict(name="Unsupported.svg",mimeType="image/svg+xml",buffer=bad))
    expect(page.get_by_text("Cannot import this SVG.",exact=False)).to_be_visible()
    # A failed import queues no journal writes, so aria-busy stays unset.
    expect(button("Undo")).to_be_enabled()
    expect_red((150,206,250,255),(500,206,125,129))
    page.reload()
    expect(button("Undo")).to_be_enabled()
    assert export() == shifted
    click("Undo")
    assert export() == initial
    print("Passed numeric opacity, selection, both SVG forms, rejected replacement, undo and recovery")

    def check_selection_move(initial,moved,count,slots):
        assert len(paths(initial)) == count and paths(initial) == paths(moved)
        root = ET.fromstring(moved)
        parents = {child: parent for parent in root.iter() for child in parent}
        for i,path in enumerate(root.findall(".//{*}path")):
            transform = parents[path].get("transform")
            if i in slots:
                assert transform and transform.startswith("translate(")
                check_close(numbers(transform),[10,10])
            else:
                assert transform is None

    # Select same, then move only the intended artwork.
    match_art = (SVG+
        b'<path fill="#125e98" stroke="#773344" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M100 100H210V210H100Z"/>'
        b'<path fill="#125e98" stroke="#773344" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M300 100H410V210H300Z"/>'
        b'<path fill="#125e98" fill-opacity="0.5019607843137255" d="M500 100H610V210H500Z"/>'
        b'<path fill="none" stroke="#773344" stroke-width="12" stroke-linecap="round" stroke-linejoin="round" d="M100 350H300"/>'
        b'<path fill="#773344" d="M690 100H800V210H690Z"/>'
        b'<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M450 350H650"/></svg>')
    for name, slots in (("Same RGB",(0,1,2,5)),("Fill color",(0,1,2)),
                        ("Stroke color",(0,1,3)),("Stroke weight",(0,1,5)),
                        ("Opacity",(0,1,3,4,5)),("Object kind",tuple(range(6))),
                        ("Fill & stroke",(0,1))):
        load(match_art)
        initial = export()
        click("Edit")
        page.mouse.click(100,156)
        click("Select same",name)
        expect(button(f"Apply · {len(slots)}")).to_be_visible()
        drag(145,205,155,215)
        moved = export("same-stroke" if name == "Stroke color" else None)
        check_selection_move(initial,moved,6,slots)
        if name == "Stroke color":
            reload()
            assert export() == moved
        click("Undo")
        assert export() == initial
    load(match_art)
    click("Edit")
    page.mouse.click(100,406)
    click("Select same")
    expect(button("Fill color")).to_be_disabled()
    expect(button("Stroke weight")).to_be_enabled()
    click("Back","Box","Select all","Select same")
    page.keyboard.press("Escape")
    expect(button("Apply · 6")).to_be_visible()
    click("Select same")
    page.mouse.click(900,180)
    expect(button("Apply · 6")).to_be_visible()
    click("Select same","Fill color")
    expect(button("Apply · 3")).to_be_visible()
    load(match_art)
    page.set_viewport_size(dict(width=360,height=700))
    click("Edit","Box","All","Select same")
    for label in ("Same RGB","Fill","Stroke","Weight","Opacity","Kind","Paint","Back"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["height"] >= 44
    capture("same-compact")
    click("Back")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed Select same by seven properties, cancellation, compact controls, undo and replay")

    # Invert uses the current layer, including objects outside the original box.
    load(match_art)
    initial = export()
    click("Edit","Box","Invert")
    expect(button("Apply · 6")).to_be_visible()
    click("Invert")
    expect(button("Delete selection")).to_be_hidden()
    drag(70,135,240,295)
    expect(button("Apply · 1")).to_be_visible()
    click("Select same","Same RGB","Invert")
    expect(button("Apply · 2")).to_be_visible()
    # The lower left of the red square and upper right of the red line
    # are both well inside the shared frame. Only selected art gets corners.
    expect_guide(686,259,12,12,10)
    expect_guide(298,397,12,12,10)
    capture("inverse-selection")
    click("Invert")
    expect(button("Apply · 4")).to_be_visible()
    expect_guide(686,259,12,12,0)
    expect_guide(298,397,12,12,0)
    click("Invert")
    page.mouse.move(200,406)
    page.mouse.down()
    page.mouse.move(210,416,steps=5)
    expect_guide(696,269,12,12,10)
    page.mouse.up()
    moved = export()
    check_selection_move(initial,moved,6,(3,4))
    reload()
    assert export() == moved
    click("Undo")
    assert export() == initial
    load(match_art)
    page.set_viewport_size(dict(width=320,height=620))
    click("Edit","Lasso","Inv")
    expect(button("Apply · 6")).to_be_visible()
    expect(button("Lasso")).to_have_attribute("aria-pressed","true")
    click("Inv","All","Select same","Same RGB","Inv")
    expect(button("Apply · 2")).to_be_visible()
    expect(button("Box")).to_have_attribute("aria-pressed","true")
    capture("inverse-compact")
    click("Inv")
    expect(button("Apply · 4")).to_be_visible()
    click("Clear")
    expect(button("Delete selection")).to_be_hidden()
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed current-layer inverse, repeated inversion, compact controls, undo and recovery")

    # The object limit switches off the entire set of indicators.
    for count in (64,65):
        load(SVG + b"".join(
            f'<rect x="{100+(i%9)*90}" y="{80+(i//9)*59}" width="42" height="31" fill="#773344"/>'.encode()
            for i in range(count)) + b"</svg>")
        click("Edit","Box","Select all")
        expect(button(f"Apply · {count}")).to_be_visible()
        expect_guide(456,309,12,12,10 if count == 64 else 0)
        capture(f"selection-corners-{count}")
    print("Passed selection corners at the object limit and whole-set fallback")

    # Two distant hits separated by a field of unrelated objects.
    tiles = b"".join(
        f'<rect x="{50+(i%64)*14}" y="{300+(i//64)*14}" width="9" height="9" fill="#887766"/>'.encode()
        for i in range(1024)
    )
    load(SVG+b'<rect x="100" y="100" width="110" height="110" fill="#125e98"/>'+tiles+
         b'<rect x="300" y="100" width="110" height="110" fill="#125e98"/></svg>')
    initial = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Select same","Fill color")
    expect(button("Apply · 2")).to_be_visible()
    drag(145,205,155,215)
    moved = export()
    check_selection_move(initial,moved,1026,(0,1025))
    click("Undo")
    assert export() == initial
    click("Redo")
    assert export() == moved
    reload()
    assert export() == moved
    click("Undo")
    assert export() == initial
    print("Passed sparse fill matching, independent movement, undo, redo and reopen")

    # A shade can match a neighbor without matching the reference.
    shades = (SVG+
        b'<path fill="#204080" stroke="#993355" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M100 100H210V210H100Z"/>'
        b'<path fill="#23437d" stroke="#963658" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M300 100H410V210H300Z"/>'
        b'<path fill="#244080" fill-opacity=".99" d="M500 100H610V210H500Z"/>'
        b'<path fill="none" stroke="#963658" stroke-opacity=".5" stroke-width="12" stroke-linecap="round" stroke-linejoin="round" d="M100 350H300"/>'
        b'<path fill="#993355" fill-opacity=".9" d="M690 100H800V210H690Z"/>'
        b'<path fill="none" stroke="#21427f" stroke-opacity=".5" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M450 350H650"/></svg>')
    for name, slots in (("Similar RGB",(0,1,5)),("Similar fill",(0,1)),
                        ("Similar stroke",(0,1,3)),("Similar opacity",(0,1,2)),
                        ("Fill & stroke",(0,))):
        load(shades)
        initial = export()
        click("Edit")
        page.mouse.click(100,156)
        click("Select same")
        expect(button("Lower tolerance")).to_be_disabled()
        click("Raise tolerance","Raise tolerance","Raise tolerance","Raise tolerance","Lower tolerance")
        expect(page.get_by_text("Tolerance 3",exact=True)).to_be_visible()
        click(name)
        expect(button(f"Apply · {len(slots)}")).to_be_visible()
        drag(145,205,155,215)
        moved = export()
        check_selection_move(initial,moved,6,slots)
        click("Undo")
        assert export() == initial
        if name == "Similar fill":
            click("Redo")
            assert export() == moved
            reload()
            assert export() == moved
    load(shades)
    click("Edit","Box","Select all","Select same")
    slider("Match tolerance",.5)
    button("Match tolerance").focus()
    expect(button("Similar fill")).to_be_visible()
    capture("similar")
    page.keyboard.press("Escape")
    expect(button("Apply · 6")).to_be_visible()
    click("Select same")
    expect(button("Lower tolerance")).to_be_disabled()
    nib_value("Match tolerance",1)
    expect(button("Raise tolerance")).to_be_disabled()
    click("Back","Select same","Raise tolerance")
    page.mouse.click(900,180)
    expect(button("Apply · 6")).to_be_visible()
    click("Select same","Raise tolerance","Raise tolerance","Raise tolerance")
    page.set_viewport_size(dict(width=320,height=640))
    # Resizing abandons the transient chooser but retains the selection.
    expect(button("Apply · 6")).to_be_visible()
    click("Select same")
    expect(button("Lower tolerance")).to_be_disabled()
    click("Raise tolerance","Raise tolerance","Raise tolerance")
    click("Raise weight tolerance")
    for name in ("Match tolerance","Lower tolerance","Raise tolerance","± RGB","± Fill",
                 "Weight tolerance","Lower weight tolerance","Raise weight tolerance",
                 "± Stroke","± Opacity","± Weight","Kind","Paint","Back"):
        expect(button(name)).to_be_in_viewport(ratio=1)
        box = button(name).bounding_box()
        assert min(box["width"],box["height"]) >= 44
    capture("similar-compact")
    click("± Fill")
    expect(button("Apply · 2")).to_be_visible()
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed tolerance threshold, colors, alpha, fixed paint, first reference, cancellation, compact, edit and recovery")

    # Width uses page units and never changes color or combined paint matching.
    load(shades)
    initial = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Select same")
    expect(button("Lower weight tolerance")).to_be_disabled()
    nib_value("Weight tolerance",1)
    expect(button("Raise weight tolerance")).to_be_disabled()
    click("Back","Select same")
    expect(button("Lower weight tolerance")).to_be_disabled()
    nib_value("Weight tolerance",4/64)
    click("Lower weight tolerance")
    expect(page.get_by_text("Weight ±3.75",exact=True)).to_be_visible()
    expect(button("Lower tolerance")).to_be_disabled()
    click("Similar weight")
    expect(button("Apply · 3")).to_be_visible()
    click("Select same")
    nib_value("Weight tolerance",4/64)
    click("Lower weight tolerance","Raise weight tolerance","Raise tolerance")
    capture("similar-weight")
    click("Similar weight")
    expect(button("Apply · 4")).to_be_visible()
    drag(145,205,155,215)
    moved = export()
    check_selection_move(initial,moved,6,(0,1,3,5))
    click("Undo")
    assert export() == initial
    click("Redo")
    assert export() == moved
    reload()
    assert export() == moved
    load(shades)
    click("Edit")
    page.mouse.click(500,156)
    click("Select same")
    expect(button("Stroke weight")).to_be_disabled()
    expect(button("Weight tolerance")).to_have_count(0)
    click("Back")
    print("Passed independent weight tolerance, boundaries, reset, fixed widths, undo and recovery")

    # Combine tests every property on the same object. The first two
    # outlines match the color and width. The third needs a wider range
    # and differs in opacity. The final line matches only the weight.
    load(shades)
    initial = export()
    click("Edit","Box","Select all","Select same","Combine")
    expect(button("Select matches")).to_be_disabled()
    click("Stroke color","Stroke color")
    expect(button("Select matches")).to_be_disabled()
    click("Same RGB","Combine")
    expect(button("Select matches")).to_have_count(0)
    click("Combine")
    expect(button("Select matches")).to_be_disabled()
    click("Stroke color","Stroke weight","Raise tolerance","Raise tolerance","Raise tolerance")
    expect(button("Select matches")).to_be_enabled()
    capture("combined-stroke")
    click("Select matches")
    expect(button("Apply · 2")).to_be_visible()
    drag(145,205,155,215)
    moved = export()
    check_selection_move(initial,moved,6,(0,1))
    reload()
    assert export() == moved
    click("Undo")
    assert export() == initial
    load(shades)
    click("Edit","Box","Select all","Select same","Combine","Stroke weight","Stroke color")
    page.keyboard.press("Escape")
    expect(button("Apply · 6")).to_be_visible()
    click("Select same")
    expect(button("Select matches")).to_have_count(0)
    click("Combine","Stroke weight","Stroke color","Raise tolerance","Raise tolerance","Raise tolerance")
    nib_value("Weight tolerance",4/64)
    click("Select matches")
    expect(button("Apply · 3")).to_be_visible()
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Select same","Combine","Stroke","Weight","Opacity","Raise tolerance","Raise tolerance","Raise tolerance")
    nib_value("Weight tolerance",4/64)
    for label in ("Combine","Select matches","± Weight","± Stroke","± Opacity","Back"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        box = button(label).bounding_box()
        assert min(box["width"],box["height"]) >= 44
    capture("combined-compact")
    click("Select matches")
    expect(button("Apply · 2")).to_be_visible()
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed combined matching, toggles, cancellation, color, weight, opacity, compact, editing, reload and undo")

    # Recolor complete gradients without pulling in similar, unselected paint.
    shaded = (SVG+b'<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="120" y1="100" x2="400" y2="100">'
        b'<stop offset="0" stop-color="#ff0000"/><stop offset=".5" stop-color="#00ff00" stop-opacity="0"/>'
        b'<stop offset="1" stop-color="#0000ff"/></linearGradient></defs>'
        b'<path fill="url(#g)" stroke="#660066" stroke-width="16" stroke-linejoin="round" stroke-linecap="round" '
        b'd="M100 100H420V320H100Z"/><rect x="750" y="100" width="140" height="140" fill="#660066"/></svg>')
    load(shaded)
    initial = export()
    click("Edit","Box")
    drag(70,125,490,410)
    click("Palette","All paints","Cycle colors")
    expect_red((116,221,100,104),(405,245,253,255),(202,156,0,2),(790,220,100,104))
    click("Original")
    expect_red((116,221,253,255),(405,245,0,2),(202,156,100,104))
    click("Preview","Next","Pin","All paints")
    expect_red((116,221,100,104),(405,245,0,2),(202,156,100,104))
    click("All paints","Next")
    expect(button("Unpin")).to_be_visible()
    expect(button("Replacement color")).to_have_value("#00ff00")
    click("Adjust","Back")
    capture("all-paints")
    click("Cancel")
    assert export() == initial
    page.set_viewport_size(dict(width=360,height=700))
    click("RGB","Paints","Cycle")
    expect(button("Replacement color")).to_have_value("#660066")
    capture("paints-compact")
    click("Apply")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Clear")
    result = export("all-paints")
    root = ET.fromstring(result)
    stops = root.findall(".//{*}stop")
    assert [s.get("stop-color") for s in stops] == ["rgb(102,0,102)","rgb(0,0,255)","rgb(255,0,0)"]
    assert float(stops[1].get("stop-opacity")) == 0
    assert root.findall(".//{*}path")[0].get("stroke") == "rgb(0,255,0)"
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == result
    load(export(title=EDITABLE))
    assert export() == result
    print("Passed all paints, border, invisible stop, preview, compact controls and replay")

    # Limit pending colors. Keep pinned warm and cool inks, including the
    # blue well chosen by hand before reducing the rest of the selection.
    limited = (SVG+b'<rect x="100" y="100" width="130" height="200" fill="#ff0000"/>'
        b'<rect x="240" y="100" width="130" height="200" fill="#111177"/>'
        b'<rect x="380" y="100" width="130" height="200" fill="#e01310"/>'
        b'<rect x="520" y="100" width="130" height="200" fill="#3311ef" opacity=".5019607843137255"/>'
        b'<rect x="800" y="100" width="100" height="200" fill="#e01310"/></svg>')
    load(limited)
    initial = export()
    click("Edit","Box")
    drag(75,130,690,395)
    click("Palette","Limit")
    expect(button("More")).to_be_enabled()
    click("More")
    expect(button("Apply")).to_be_disabled()
    expect(button("More")).to_be_disabled()
    slider("Color count",.01)
    expect(button("Fewer")).to_be_disabled()
    click("Reset","Back","Pin","Next")
    button("Replacement color").fill("#0000ff")
    click("Pin","Limit","Fewer")
    expect(button("Fewer")).to_be_disabled()
    expect_red((150,230,255,255),(280,230,0,0),(460,230,255,255),(620,230,126,128),(840,230,224,224))
    click("Original")
    expect_red((280,230,17,17),(460,230,224,224))
    click("Preview","More","More","Back")
    expect(button("Replacement color")).to_have_value("#0000ff")
    expect(button("Unpin")).to_be_enabled()
    click("Limit","Fewer","Back")
    expect(button("Limit")).to_be_disabled()
    click("Cancel")
    assert export() == initial
    page.set_viewport_size(dict(width=360,height=700))
    click("RGB","Pin","Next")
    button("Replacement color").fill("#0000ff")
    click("Pin","Limit")
    button("Color count").fill("0")
    expect(button("Fewer")).to_be_disabled()
    capture("limit-compact")
    click("Apply")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Clear")
    result = export("limit")
    colors = ET.fromstring(result).findall(".//{*}path")
    assert [p.get("fill") for p in colors] == ["rgb(255,0,0)","rgb(0,0,255)"]*2+["rgb(224,19,16)"]
    assert math.isclose(float(colors[3].get("opacity")),128/255)
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    load(export(title=EDITABLE))
    assert export()==result
    print("Passed limited palettes, protected colors, manual edits, count scrub, replay and re-import")

    # Relative HSL starts from the pending replacements on each visit.
    harmony = (SVG + b'<rect fill="#ff0000" x="100" y="100" width="220" height="200"/>'
        b'<rect fill="#00ff00" x="260" y="200" width="180" height="160"/>'
        b'<rect fill="#0000ff" x="500" y="100" width="180" height="120"/>'
        b'<path fill="none" stroke="#ff0000" opacity="0.5019607843137255" stroke-width="16" '
        b'stroke-linejoin="round" stroke-linecap="round" d="M510 330 L680 330"/>'
        b'<rect fill="#444444" x="800" y="100" width="120" height="100"/></svg>')
    load(harmony)
    initial = export()
    click("Edit","Box","Select all","Palette","Adjust")
    slider("Hue",.75)
    slider("Lightness",.25)
    slider("Saturation",.33)
    expect(button("Apply")).to_be_enabled()
    click("Reset")
    expect(button("Apply")).to_be_disabled()
    button("Hue").fill("1")
    expect_red((175,210,0,1),(290,300,254,255),(563,210,254,255),(840,210,67,69))
    click("All colors")
    expect_red((175,210,0,1),(290,300,0,1),(563,210,0,1))
    click("One color","Back")
    expect(button("Replacement color")).to_have_value("#00ffff")
    click("Adjust")
    button("Hue").fill("0")
    expect(button("Apply")).to_be_disabled()
    click("Reset","Back")
    expect(button("Replacement color")).to_have_value("#00ffff")
    click("Cancel")
    assert export()==initial
    click("Palette","Next")
    button("Replacement color").fill("#ff0000")
    click("Pin","Adjust")
    expect(button("All colors")).to_be_disabled()
    button("Hue").fill("1")
    expect_red((175,210,0,1),(290,300,254,255),(563,210,254,255),(580,386,125,129))
    click("Original")
    expect_red((175,210,254,255),(290,300,0,1),(563,210,0,1))
    click("Preview")
    capture("harmony")
    click("Apply","Clear")
    result = export("harmony")
    entries = ET.fromstring(result).findall(".//{*}path")
    assert paths(result)==paths(initial)
    assert [p.get("fill") for p in entries[:3]]==["rgb(0,255,255)","rgb(255,0,0)","rgb(255,255,0)"]
    assert entries[3].get("stroke")=="rgb(0,255,255)" and math.isclose(float(entries[3].get("opacity")),128/255)
    assert entries[4].get("fill")=="rgb(68,68,68)"
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    click("Undo","Edit","Box","Select all","Palette","Adjust")
    button("Saturation").fill("0")
    click("Apply","Clear")
    expect(button("Redo")).to_be_disabled()
    gray = export()
    assert gray.count(b"rgb(128,128,128)") == 4
    load(export(title=EDITABLE))
    assert export()==gray
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Edit","Box","All","RGB","Adjust")
    slider("Lightness",.8)
    expect(button("Apply")).to_be_enabled()
    capture("harmony-compact")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export()==gray
    print("Passed linked and local HSL, snapshots, pins, cancel, opacity, branching, compact and replay")

    # Swatches travel between documents independently of brush favorites.
    load(ART)
    click(FILES,"Drawings")
    with page.expect_navigation():
        page.get_by_role("button",name="New drawing").click()
    expect(button("Undo")).to_be_disabled()
    button("Ink color").fill("#125e98")
    ink_blue = "Swatch 1 · RGB 18, 94, 152"
    paper_white = "Swatch 12 · RGB 255, 255, 255"
    copper = "Swatch 2 · RGB 182, 77, 28"
    click("Brushes, Ink","Eyedropper","Swatches")
    expect(button("Clear")).to_be_disabled()
    click("Store","1")
    expect(button(ink_blue)).to_be_enabled()
    click("Back","Cancel","Brushes, Ink")
    button("Ink color").fill("#ffffff")
    click("Brushes, Ink","Eyedropper","Swatches","Store","12")
    expect(button(paper_white)).to_be_enabled()
    click("Back","Cancel")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    click("Eyedropper","Colors")
    for label in (ink_blue,paper_white,"2","11","Store","Clear","Back"):
        expect(button(label)).to_be_in_viewport()
        bounds = button(label).bounding_box()
        assert bounds["height"] >= 44 and bounds["width"] >= 44
    capture("swatches-compact")
    page.keyboard.press("Escape")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    expect(button("Undo")).to_be_disabled()
    expect(button("Ink color")).to_have_value("#ffffff")
    load(SVG+b'<rect x="100" y="80" width="260" height="200" fill="#003388" opacity="0.5019607843137255"/></svg>')
    click("Brushes, Ink","Eyedropper","With alpha")
    page.mouse.click(180,210)
    click("Brushes, Ink","Eyedropper","Swatches")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const type of ["pointerdown","pointerup"])
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:99,
                clientX:180,clientY:210,button:0,buttons:type==="pointerdown"?1:0,pressure:.5}));
    }""")
    page.mouse.click(180,210)
    click(ink_blue)
    expect(button("Ink color")).to_have_value("#125e98")
    drag(420,230,850,230)
    stroke = ET.fromstring(export()).findall(".//{*}path")[-1]
    assert stroke.get("stroke") == "rgb(18,94,152)" and math.isclose(float(stroke.get("opacity")),128/255)
    click("Undo")
    expect(button("Undo")).to_be_disabled()
    swatch_art = (SVG+b'<defs><linearGradient id="g"><stop offset="0" stop-color="#ff0000"/>'
                  b'<stop offset=".5" stop-color="#009977" stop-opacity=".4"/>'
                  b'<stop offset="1" stop-color="#0000ff"/></linearGradient></defs>'
                  b'<rect x="100" y="70" width="200" height="200" fill="url(#g)" stroke="#402280" '
                  b'stroke-opacity=".6" stroke-width="12" stroke-linejoin="round"/></svg>')
    load(swatch_art)
    initial = export()
    click("Edit")
    page.mouse.click(100,126)
    click("Path","Paint","Stroke")
    button("Path color").fill("#b64d1c")
    click("Eyedropper","Swatches","Store","2","Back","Cancel","Cancel","Done")
    assert export() == initial
    page.reload()
    expect(button("Undo")).to_be_disabled()
    click("Edit")
    page.mouse.click(100,126)
    click("Path","Paint","Stops","Eyedropper","Style","Swatches",ink_blue)
    expect(button("Path color")).to_have_value("#125e98")
    click("Stroke","Eyedropper","Swatches",copper,"Apply","Done")
    result = export("swatches")
    assert result != initial
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == result
    load(export(title=EDITABLE))
    assert export() == result

    # An external change while the panel is open requires another choice.
    click("Brushes, Ink","Eyedropper","Swatches")
    page.evaluate("""() => {
        const key="moxi.preference.vector-editor.";
        localStorage.setItem(key+"4",localStorage.getItem(key+"15"));
    }""")
    click(ink_blue)
    expect(page.get_by_text("Swatch changed · Choose again",exact=True)).to_be_visible()
    changed = "Swatch 1 · RGB 255, 255, 255"
    click("Store",changed)
    midnight = "Swatch 1 · RGB 32, 35, 50"
    expect(button(midnight)).to_be_enabled()
    page.evaluate("""() => {
        localStorage.setItem("moxi.preference.vector-editor.6","AAAA");
        window.swatchSet=Storage.prototype.setItem;
        window.swatchRemove=Storage.prototype.removeItem;
        for (const method of ["setItem","removeItem"]) {
            const original=Storage.prototype[method];
            Storage.prototype[method]=function(k,...args) {
                if (k.startsWith("moxi.preference.")) throw new Error("quota");
                return original.call(this,k,...args);
            };
        }
    }""")
    click("Back","Swatches")
    expect(button("3 ?")).to_be_disabled()
    click("Store","4")
    expect(page.get_by_text("Cannot save swatches",exact=True)).to_be_visible()
    expect(button("4")).to_be_disabled()
    click("Clear",copper)
    expect(button(copper)).to_be_enabled()
    page.evaluate("""() => {
        Storage.prototype.setItem=window.swatchSet;
        Storage.prototype.removeItem=window.swatchRemove;
        delete window.swatchSet;
        delete window.swatchRemove;
    }""")
    page.evaluate("""() => {
        window.swatchGet=Storage.prototype.getItem;
        Storage.prototype.getItem=function(k) {
            if (k.startsWith("moxi.preference.")) throw new Error("blocked");
            return window.swatchGet.call(this,k);
        };
    }""")
    click("Back","Swatches")
    expect(page.get_by_text("Swatch storage unavailable",exact=True)).to_be_visible()
    click("Store")
    expect(button("1 ?")).to_be_disabled()
    page.evaluate("Storage.prototype.getItem=window.swatchGet; delete window.swatchGet")
    click("Back","Swatches")
    expect(button(midnight)).to_be_enabled()
    page.evaluate("""() => {
        const base="moxi.preference.vector-editor.";
        localStorage.setItem(base+"7","!");
        localStorage.setItem(base+"8","");
        localStorage.setItem(base+"9","a".repeat(345));
    }""")
    click("Back","Swatches")
    expect(page.get_by_text("Unreadable swatch",exact=True)).to_be_visible()
    for slot in ("4","5","6"):
        expect(button(slot+" ?")).to_be_disabled()
        click("Clear",slot+" ?")
        expect(button(slot)).to_be_disabled()
    click("Clear","3 ?","Clear",midnight,"Clear",paper_white,"Clear",copper)
    expect(button("Clear")).to_be_disabled()
    click("Back","Cancel","Brushes, Ink")
    assert export() == result
    print("Passed swatch storage, stale and damaged colors, pen, blank page, opacity, paint, cancellation and replay")

    # Match a drawing to a palette saved from an earlier selection.
    donor = (SVG+b'<rect x="90" y="90" width="150" height="120" fill="#e64422"/>'
        b'<rect x="290" y="90" width="150" height="120" fill="#125e98"/></svg>')
    load(donor)
    warm = "Swatch 1 · RGB 230, 68, 34"
    cool = "Swatch 2 · RGB 18, 94, 152"
    click("Edit","Box","Select all","Palette","Swatches")
    expect(button("Match all")).to_be_disabled()
    click("Store","1","Back","Next","Pin","Swatches","Store","2")
    expect(button(warm)).to_be_disabled()
    expect(button(cool)).to_be_disabled()
    click("Back","Next","Pin","Swatches")
    expect(button("Match all")).to_be_disabled()
    click("Back","Cancel","Clear")
    expect(button("Undo")).to_be_disabled()
    target_art = (SVG+b'<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="120" y1="100" x2="400" y2="100">'
        b'<stop offset="0" stop-color="#ff0000"/><stop offset=".5" stop-color="#44aa00" stop-opacity=".4"/>'
        b'<stop offset="1" stop-color="#0022cc"/></linearGradient></defs>'
        b'<path fill="url(#g)" stroke="#124480" stroke-width="16" stroke-linejoin="round" stroke-linecap="round" '
        b'd="M100 100H420V320H100Z"/><rect x="750" y="100" width="140" height="140" fill="#ff0000"/></svg>')
    load(target_art)
    initial = export()
    click("Edit","Box")
    drag(70,125,490,410)
    click("Palette","All paints","Swatches",cool)
    expect(button("Replacement color")).to_have_value("#125e98")
    click("Reset","Swatches")
    page.evaluate("""() => {
        const base="moxi.preference.vector-editor.";
        localStorage.setItem(base+"6",localStorage.getItem(base+"4"));
    }""")
    click("Match all")
    expect(page.get_by_text("Swatch changed · Choose again",exact=True)).to_be_visible()
    click("Clear","Swatch 3 · RGB 230, 68, 34","Back")
    expect(button("Apply")).to_be_disabled()
    click("Next","Next","Pin")
    expect(button("Replacement color")).to_have_value("#44aa00")
    click("Swatches","Match all")
    expect_red((116,221,229,231),(405,245,17,19),(202,156,17,19),(790,220,254,255))
    click("Original")
    expect_red((116,221,254,255),(405,245,0,2))
    click("Preview","Cancel")
    assert export() == initial
    page.set_viewport_size(dict(width=320,height=700))
    click("RGB","Paints","Next","Next","Pin")
    for label in ("Prev","Next","Replacement color","Colors","Paints","Adjust"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("match-row")
    click("Colors")
    for label in ("Match all","Store","Clear","Back",warm,cool):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("match-library")
    click("Match all","Colors","Match all","Apply")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Clear")
    result = export("match-library")
    root = ET.fromstring(result)
    stops = root.findall(".//{*}stop")
    assert [s.get("stop-color") for s in stops] == ["rgb(230,68,34)","rgb(68,170,0)","rgb(18,94,152)"]
    assert math.isclose(float(stops[1].get("stop-opacity")),.4)
    assert root.findall(".//{*}path")[0].get("stroke") == "rgb(18,94,152)"
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == result
    click("Edit","Box","Select all","Palette","Swatches","Clear",warm,"Clear",cool,"Back","Cancel","Clear")
    assert export() == result
    load(export(title=EDITABLE))
    assert export() == result
    print("Passed library match, stale colors, pinned stop, compact controls, cancellation and replay")

    # Half-opacity paint on white must produce the same red channel on an
    # imported path, a join under a live nib, a fill and a converted path.
    translucent = SVG+b'<path fill="#003388" opacity="0.5019607843137255" d="M100 100 L300 100 L300 300 L100 300 Z"/></svg>'
    load(translucent)
    expect_red((170,240,125,129))
    click("Brushes, Ink","Eyedropper","With alpha")
    page.mouse.click(170,240)
    page.mouse.move(470,240)
    page.mouse.down()
    page.mouse.move(870,240,steps=5)
    nibs = [(x,240,125,129) for x in (470,550,575,630,690)]
    expect_red(*nibs)
    page.mouse.up()
    expect_red(*nibs)
    click("Brushes, Ink","Fill","Eyedropper","With alpha")
    page.mouse.click(170,240)
    page.mouse.move(400,330)
    page.mouse.down()
    for x,y in ((700,330),(700,505),(400,505),(400,330)):
        page.mouse.move(x,y,steps=4)
    page.mouse.up()
    expect_red((525,405,125,129))
    click("Edit")
    page.mouse.click(525,405)
    click("To path")
    expect(button("Path")).to_be_visible()
    expect_red((525,405,125,129))
    capture("alpha-fill")
    reload()
    expect_red(*nibs,(525,405,125,129),(170,240,125,129))
    print("Passed sampled alpha, nib, strip, Fill, To path and recovery pixel checks")

    # Carry a path appearance into a different document without a live link.
    source = (SVG+b'<defs><radialGradient id="r">'
        b'<stop offset="0" stop-color="#ff0000"/><stop offset=".5" stop-color="#009977" stop-opacity="0.4"/>'
        b'<stop offset="1" stop-color="#0000ff"/></radialGradient></defs>'
        b'<rect x="100" y="70" width="200" height="200" fill="url(#r)" stroke="#402280" '
        b'stroke-opacity=".6" stroke-width="12" stroke-linejoin="round"/></svg>')
    load(source)
    initial = export()
    click("Edit")
    page.mouse.click(100,126)
    click("Path","Paint","Stroke","Thicker stroke","Eyedropper","Style","Saved styles")
    expect(button("1 · Empty")).to_be_disabled()
    click("Store","1 · Empty")
    expect(button("1 · Radial")).to_be_enabled()
    click("Back","Cancel","Cancel","Done")
    assert export()==initial
    page.reload()
    expect(button("Undo")).to_be_disabled()
    load(OUTLINE)
    initial = export()
    click("Edit")
    page.mouse.click(140,356)
    click("Path","Paint","Eyedropper","Style","Saved styles","1 · Radial")
    expect(page.get_by_text("Style needs a compatible path",exact=True)).to_be_visible()
    click("Store","6 · Empty","Back","Cancel")
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    assert export()==initial
    target = SVG+b'<rect x="400" y="130" width="420" height="110" fill="#eb7740"/></svg>'
    load(target)
    initial = export()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    click("Edit")
    page.mouse.click(125,287)
    click("Path","Paint","Eyedropper","Style","Saved styles")
    for name in ("Store","Clear","Back","1 · Radial","6 · Stroke","2 · Empty"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    capture("saved-styles-compact")
    click("6 · Stroke")
    expect(button("Path color")).to_have_value("#125e98")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Path","Paint","Eyedropper","Style","Saved styles","1 · Radial")
    expect(button("Path color")).to_have_value("#ff0000")
    capture("saved-style-preview")
    click("Apply","Done")
    result = export("saved-style")
    root = ET.fromstring(result)
    assert paths(result)==paths(initial)
    shape = root.find(".//{*}path")
    assert shape.get("stroke")=="rgb(64,34,128)" and float(shape.get("stroke-opacity"))==.6
    assert float(shape.get("stroke-width"))==12.25, shape.attrib
    assert len(root.find(".//{*}radialGradient"))==3
    reload()
    assert export()==result
    click("Undo")
    assert export()==initial
    click("Redo")
    assert export()==result

    # Concurrent slot replacement must not silently overwrite the new style.
    click("Edit")
    page.mouse.click(400,186)
    click("Path","Paint","Eyedropper","Style","Saved styles","Store")
    page.evaluate("""() => {
        const base="moxi.preference.vector-editor.";
        localStorage.setItem(base+"16",localStorage.getItem(base+"21"));
    }""")
    click("1 · Radial")
    expect(page.get_by_text("Style changed · Choose again",exact=True)).to_be_visible()
    click("Store","1 · Stroke")
    expect(button("1 · Radial")).to_be_enabled()
    click("Back")
    page.evaluate("""() => {
        localStorage.setItem("moxi.preference.vector-editor.17","AAAA");
        window.styleSet=Storage.prototype.setItem;
        Storage.prototype.setItem=function(k,v) {
            if (k.startsWith("moxi.preference.")) throw new Error("quota");
            return window.styleSet.call(this,k,v);
        };
    }""")
    click("Saved styles","Store")
    expect(button("2 · Damaged")).to_be_disabled()
    click("6 · Stroke")
    expect(page.get_by_text("Cannot save styles",exact=True)).to_be_visible()
    page.evaluate("Storage.prototype.setItem=window.styleSet; delete window.styleSet")
    click("Clear","2 · Damaged","Clear","1 · Radial","Clear","6 · Stroke")
    expect(button("Clear")).to_be_disabled()
    click("Back")
    page.evaluate("""() => {
        window.styleGet=Storage.prototype.getItem;
        Storage.prototype.getItem=function(k) {
            if (k.startsWith("moxi.preference.")) throw new Error("blocked");
            return window.styleGet.call(this,k);
        };
    }""")
    click("Saved styles","Store")
    expect(button("1 · Offline")).to_be_disabled()
    page.evaluate("Storage.prototype.getItem=window.styleGet; delete window.styleGet")
    click("Back","Cancel","Cancel","Done")
    assert export()==result
    load(export(title=EDITABLE))
    assert export()==result
    print("Passed saved styles, pending paint, independent history, two documents, refusal, storage damage and replay")

    # Borrow a shaded appearance, even when the hit is on the border.
    styles = (SVG+b'<defs><radialGradient id="r">'
        b'<stop offset="0" stop-color="#ff0000"/><stop offset=".5" stop-color="#009977" stop-opacity="0.4"/>'
        b'<stop offset="1" stop-color="#0000ff"/></radialGradient></defs>'
        b'<rect x="100" y="70" width="200" height="200" fill="url(#r)" stroke="#402280" '
        b'stroke-opacity=".6" stroke-width="12" stroke-linejoin="round"/>'
        b'<rect x="400" y="130" width="420" height="110" fill="#eb7740"/>'
        b'<path d="M120 350H660" fill="none" stroke="#663399" stroke-width="14" stroke-linecap="round"/></svg>')
    load(styles)
    initial = export()
    click("Brushes, Ink","Eyedropper")
    expect(button("Style")).to_be_hidden()
    click("Cancel","Edit")
    page.mouse.click(400,186)
    click("Path","Paint","Linear gradient","Add stop","Eyedropper","Style")
    page.mouse.click(930,136)
    expect(page.get_by_text("No paint here · Tap again",exact=True)).to_be_visible()
    click("Cancel")
    expect(button("Stop 1")).to_be_visible()
    click("Eyedropper","Style")
    page.mouse.click(96,200)
    expect(button("Path color")).to_have_value("#ff0000")
    click("Stroke")
    expect(button("Path color")).to_have_value("#402280")
    click("Cancel","Done")
    assert export()==initial
    click("Path","Paint","Eyedropper","Style")
    page.mouse.click(200,225)
    expect(button("Path color")).to_have_value("#ff0000")
    capture("sample-style")
    click("Apply","Done")
    result = export("sample-style")
    root = ET.fromstring(result)
    assert paths(result)==paths(initial)
    ramps = root.findall(".//{*}radialGradient")
    assert len(ramps)==2 and [s.attrib for s in ramps[0]]==[s.attrib for s in ramps[1]]
    left,right,line = root.findall(".//{*}path")
    assert right.get("stroke")==left.get("stroke")=="rgb(64,34,128)"
    assert float(right.get("stroke-width"))==12 and float(right.get("stroke-opacity"))==.6
    expect_red((610,241,249,255),(807,241,0,20))
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    load(export(title=EDITABLE))
    assert export()==result
    click("Edit")
    page.mouse.click(260,406)
    click("Path","Paint","Eyedropper","Style")
    page.mouse.click(200,225)
    expect(page.get_by_text("Style needs a compatible path",exact=True)).to_be_visible()
    click("Cancel")
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    assert export()==result
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    page.mouse.click(140,300)
    click("Path","Paint","Eyedropper","Style")
    expect(page.get_by_text("Tap a path to copy its style",exact=True)).to_be_visible()
    capture("sample-style-compact")
    click("Cancel","Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    print("Passed Style eyedropper on border and gradient, miss and stop recovery, refusal, compact and replay")

    sample_art = PAIR.replace(b'fill="#EB7740"',b'fill="#EB7740" opacity="0.5019607843137255"')
    load(sample_art)
    initial = export()
    click("Brushes, Ink","Eyedropper","With alpha")
    page.mouse.click(800,320)
    expect(page.get_by_text("No paint here · Tap again",exact=True)).to_be_visible()
    capture("eyedropper")
    page.mouse.click(300,216)
    expect(button("With alpha")).to_be_hidden()
    expect(button("Undo")).to_be_disabled()
    drag(580,226,886,226)
    sampled = export("sampled")
    stroke = ET.fromstring(sampled).findall(".//{*}path")[-1]
    assert stroke.get("stroke") == "rgb(235,119,64)" and math.isclose(float(stroke.get("opacity")),128/255)
    click("Undo")
    assert export()==initial
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Paint","Eyedropper","With alpha","Cancel")
    expect(button("Apply")).to_be_disabled()
    click("Eyedropper","RGB")
    page.mouse.click(300,216)
    click("Apply","Done")
    recolored = export("dropper")
    first = ET.fromstring(recolored).findall(".//{*}path")[0]
    assert first.get("fill") == "rgb(235,119,64)" and first.get("opacity","1") == "1"
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export()==recolored
    print("Passed eyedropper miss, overlap, alpha choice, paint cancellation, undo and replay")

    load(LEAF)
    click("Brushes, Ink","Fill","Brushes, Fill")
    page.mouse.move(300,210)
    page.mouse.down()
    for x,y in ((520,210),(520,360),(300,360),(300,210)):
        page.mouse.move(x,y,steps=4)
    page.mouse.up()
    raw = export("raw-fill")
    assert len(paths(raw)) == 2
    click("Edit")
    page.mouse.click(410,280)
    click("To path")
    expect(button("Path")).to_be_visible()
    converted = export("converted-fill")
    assert len(paths(converted)) == 2 and paths(converted)[1].endswith("Z")
    click("Undo")
    assert export() == raw
    click("Redo")
    reload()
    assert export() == converted
    click("Edit")
    page.mouse.click(410,280)
    click("Path","Reverse","Done")
    assert export() != converted
    click("Undo")
    assert export() == converted
    print("Passed raw Fill conversion, single history entry, recovery and path editing")

    load(LEAF)
    drag(120,280,880,280)
    original = export()
    click("Edit")
    page.mouse.click(360,280)
    click("Outline")
    expect(button("Path")).to_be_visible()
    capture("expanded")
    expanded = export("expanded")
    boundary = ET.fromstring(expanded).findall(".//{*}path")[1]
    assert boundary.get("fill") == "rgb(32,35,50)" and paths(expanded)[1].endswith("Z")
    assert paths(expanded)[1].count("C")==4
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == expanded
    click("Edit")
    page.mouse.click(120,280)
    click("Path","Reverse","Done")
    assert export() != expanded
    click("Undo")
    assert export() == expanded

    # Independent arrowheads remain one editable, translucent path.
    shaft = (SVG + b'<path fill="none" stroke="#125e98" stroke-width="20" stroke-opacity=".6" '
             b'stroke-linecap="round" stroke-linejoin="round" d="M200 200H720"/></svg>')
    load(shaft)
    initial = export()
    click("Edit")
    page.mouse.click(300,256)
    click("Outline","Arrows")
    expect(button("Swap")).to_be_disabled()
    click("Arrow")
    button("Arrow size").fill("0.4")
    click("Start","Bar")
    expect_red([210,230,111,115],[610,222,111,115],[720,256,245,255])
    click("Swap")
    expect_red([710,230,111,115],[310,222,111,115],[610,222,245,255])
    click("Swap","End","Original")
    expect_red([210,230,245,255],[610,222,245,255])
    expect(button("Expand")).to_be_disabled()
    click("Preview","Stroke","Square","Arrows")
    expect_red([210,230,111,115],[610,222,111,115])
    capture("arrow-preview")
    click("Cancel")
    assert export() == initial
    click("Outline","Arrows","Arrow")
    button("Arrow size").fill("0.4")
    click("Start","Bar","Expand")
    arrows = export("arrow-bar")
    assert len(paths(arrows)) == 1 and paths(arrows)[0].count("Z") == 1
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == arrows
    load(export(title=EDITABLE))
    assert export() == arrows
    click("Edit")
    page.mouse.click(720,256)
    click("Path","Paint")
    button("Path color").fill("#fa4214")
    click("Apply","Done")
    recolored = export()
    assert b"rgb(250,66,20)" in recolored and paths(recolored) == paths(arrows)
    drag(720,256,760,271)
    moved_tip = export()
    assert paths(moved_tip) != paths(arrows)
    click("Undo")
    assert export() == recolored
    load(shaft)
    click("Edit")
    page.mouse.click(300,256)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Outline","Arrows","Circle","Swept","Extend","Start","Diamond","Larger arrow","Smaller arrow")
    for label in ("Start","End","Swap","None","Arrow","Swept","Diamond","Circle","Bar",
                  "Smaller arrow","Larger arrow","At tip","Extend","Stroke","Expand"):
        box = button(label).bounding_box()
        assert box and box["width"] >= 44 and box["height"] >= 44
        expect(button(label)).to_be_in_viewport()
    capture("arrow-compact")
    click("Expand")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    extended = export("arrow-swept")
    assert len(paths(extended)) == 1
    load(shaft.replace(b'H720',b'H245'))
    click("Edit")
    page.mouse.click(210,256)
    click("Outline","Arrows","Arrow")
    expect(button("Expand")).to_be_disabled()
    click("Extend")
    expect(button("Expand")).to_be_enabled()
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    print("Passed independent arrowheads, placement, scaling, short shaft, edit and replay")

    # Expand a uniform Pen stroke and preserve the empty center of a ring.
    elbow = (SVG + b'<path fill="none" stroke="#125e98" stroke-width="40" stroke-linecap="round" '
             b'stroke-linejoin="round" d="M200 200H500V400"/></svg>')
    load(elbow)
    initial = export()
    click("Edit")
    page.mouse.click(300,256)
    click("Outline","Butt","Miter")
    expect_red([184,256,245,255],[517,239,16,20])
    click("Original")
    expect_red([184,256,16,20],[517,239,245,255])
    expect(button("Expand")).to_be_disabled()
    click("Preview","Cancel")
    assert export() == initial
    click("Outline","Square","Miter")
    slider("Miter limit",0.01)
    expect_red([183,239,16,20],[517,239,245,255])
    click("Raise miter limit")
    expect_red([183,239,16,20],[517,239,16,20])
    capture("stroke-miter")
    click("Expand")
    expanded = export("stroke-square")
    assert "C" not in paths(expanded)[0] and paths(expanded)[0].endswith("Z")
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == expanded
    load(export(title=EDITABLE))
    assert export() == expanded
    load(elbow)
    click("Edit")
    page.mouse.click(300,256)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Outline","Square","Butt","Bevel")
    for label in ("Butt","Square","Round cap","Miter","Round join","Bevel","Expand"):
        box = button(label).bounding_box()
        assert box and box["width"] >= 44 and box["height"] >= 44
    capture("stroke-compact")
    click("Expand")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    bevel = export("stroke-flat")
    assert paths(bevel)[0].endswith("Z") and "C" not in paths(bevel)[0]
    load(elbow.replace(b'H500V400',b'H500V400H200Z'))
    click("Edit")
    page.mouse.click(300,256)
    click("Outline")
    expect(button("Square")).to_be_hidden()
    expect_red([300,256,16,20],[300,356,245,255])
    click("Outside")
    expect_red([300,226,16,20],[300,266,245,255])
    click("Inside")
    expect_red([300,246,245,255],[300,286,16,20])
    capture("stroke-inside")
    click("Center","Expand")
    ring = export("stroke-frame")
    assert paths(ring)[0].count("Z") == 2
    reload()
    assert export() == ring
    expect_red([300,256,16,20],[300,356,245,255])

    for side in ("Inside","Outside"):
        load(elbow.replace(b'H500V400',b'H500V400H200Z'))
        before = export()
        click("Edit")
        page.mouse.click(300,256)
        click("Outline",side,"Miter","Expand")
        aligned = export("stroke-"+side.lower())
        assert paths(aligned)[0].count("Z") == 2
        click("Undo")
        assert export() == before
        click("Redo")
        reload()
        assert export() == aligned

    # Imported defaults, group styles, miter fallback, translucent border and stacking.
    imported = (SVG + b'<g stroke="#125e98" stroke-width="24" fill="none">'
                b'<path d="M120 100H390V270"/><path stroke-miterlimit="1.1" stroke-linecap="square" '
                b'd="M550 100H830V270"/><rect x="150" y="320" width="450" height="180" '
                b'fill="#eb7740" stroke-opacity=".6"/></g><circle cx="590" cy="340" r="40" fill="#1c8875"/></svg>')
    load(imported)
    borders = export("stroke-import")
    assert len(paths(borders)) == 5 and paths(borders)[3].count("Z") == 2
    load(export(title=EDITABLE))
    assert export() == borders
    print("Passed stroke ends, joins, miter limit, separate border, compact, undo and replay")

    load(OUTLINE)
    initial = export()
    click("Edit")
    page.mouse.click(140,356)
    click("Outline","Expand")
    expect(button("Outline")).to_be_hidden()
    curved = export("expanded-curve")
    assert paths(curved)[0].endswith("Z")
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == curved
    print("Passed editable stroke outlines, curves, history and replay")

    load(ART)
    before_redraw = export()
    click("Edit")
    page.mouse.click(620,270)
    click("Path","Redraw")
    drag(500,260,638,246)
    expect(button("Apply")).to_be_disabled()
    def redraw_corner():
        page.mouse.move(605,294)
        page.mouse.down()
        page.mouse.move(638,246)
        page.mouse.up()
        expect(button("Apply")).to_be_enabled()
    redraw_corner()
    expect_red([610,252,245,255],[650,310,230,240])
    capture("redraw")
    click("Original")
    expect_red([610,252,230,240])
    expect(button("Apply")).to_be_disabled()
    click("Preview","Other side")
    expect_red([610,252,230,240],[650,310,245,255])
    click("Cancel","Done")
    assert export() == before_redraw
    click("Path","Redraw")
    redraw_corner()
    click("Apply","Done")
    redrawn = export("redrawn")
    check_close(numbers(paths(redrawn)[1]),[638,190,670,190,670,270,605,270,605,238])
    click("Undo")
    assert export() == before_redraw
    click("Redo")
    reload()
    assert export() == redrawn

    load(OUTLINE)
    click("Edit")
    page.mouse.click(140,356)
    click("Path","Redraw")
    def redraw_pen(stop, inverted=False):
        page.evaluate("""([stop,inverted]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,y] of [["pointerdown",540,256],["pointermove",450,346],[stop,360,356]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:42,
                    clientX:x,clientY:y,button:inverted?5:0,buttons:inverted?32:1,pressure:.5}));
            }
        }""",[stop,inverted])
    redraw_pen("pointercancel")
    expect(button("Apply")).to_be_disabled()
    redraw_pen("pointerup",True)
    expect(button("Apply")).to_be_disabled()
    redraw_pen("pointerup")
    expect(button("Extend")).to_be_enabled()
    click("Apply","Done")
    repaired = export()
    values = numbers(paths(repaired)[0])
    check_close(values[:8],[140,300,200,120,300,120,360,300])
    check_close(values[-8:],[540,200,600,120,750,220,820,300])
    assert len(values) > 16
    reload()
    assert export() == repaired
    print("Passed loop redraw, both routes, reverse pen redraw, cancellation, inversion and replay")

    load(LEAF)
    click("Brushes, Ink","Pencil")
    slider("Smoothing",0.5)
    capture("pencil-tools")
    click("Brushes, Pencil")
    drag(120,280,880,280)
    pen_line = export("pencil")
    assert len(paths(pen_line))==2
    check_close(numbers(paths(pen_line)[1]),[120,224,880,224])
    page.mouse.move(120,420)
    page.mouse.down()
    for i in range(1,41):
        page.mouse.move(120+12*i,420-100*math.sin(math.pi*i/40))
    page.mouse.up()
    page.mouse.click(706,419)
    with_dot = export()
    assert len(paths(with_dot)) == 4 and "C" in paths(with_dot)[2]
    click("Undo")
    smooth = export()
    assert len(paths(smooth))==3
    click("Undo")
    assert export() == pen_line
    click("Redo")
    reload()
    assert export() == smooth
    load(export(title=EDITABLE))
    assert export() == smooth
    click("Edit")
    page.mouse.click(120,420)
    click("Path")
    capture("pencil-nodes")
    click("Reverse","Done")
    assert paths(export())[2] != paths(smooth)[2]
    click("Undo")
    assert export() == smooth
    print("Passed Pencil paths, dot fallback, curve editing, undo, redo and both recovery paths")

    # Continue from either endpoint. The existing cubic controls never move.
    load(OUTLINE)
    before_extension = export()
    click("Edit")
    page.mouse.click(140,356)
    click("Path","Redraw","Extend")
    drag(360,356,440,500)
    expect(button("Apply")).to_be_disabled()
    page.mouse.click(825,356)
    expect(button("Apply")).to_be_disabled()
    click("Nearest")
    drag(820,356,910,490)
    expect(button("Apply")).to_be_disabled()
    click("Start")
    def continue_pen(stop):
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,y] of [["pointerdown",827,356],["pointermove",850,440],[stop,940,456]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:68,
                    clientX:x,clientY:y,button:0,buttons:1,pressure:.45}));
            }
        }""",stop)
    continue_pen("pointercancel")
    expect(button("Apply")).to_be_disabled()
    continue_pen("pointerup")
    expect(button("Apply")).to_be_enabled()
    expect_red((850,440,15,22))
    click("Straight")
    expect_red((850,440,250,255),(880,406,15,22))
    click("Original")
    expect_red((880,406,250,255))
    expect(button("Apply")).to_be_disabled()
    click("Preview","Straight")
    expect_red((850,440,15,22))
    click("Straight")
    expect_red((880,406,15,22))
    capture("extend-end")
    click("Apply","Done")
    longer = export()
    check_close(numbers(paths(longer)[0]),numbers(paths(before_extension)[0])+[940,400])
    click("Undo")
    assert export() == before_extension
    click("Redo")
    reload()
    assert export() == longer
    click("Edit")
    page.mouse.click(140,356)
    click("Path","Redraw","Extend","Straight")
    drag(130,356,55,436)
    click("Apply","Done")
    complete = export("extend-both")
    check_close(numbers(paths(complete)[0]),[55,380]+numbers(paths(longer)[0]))
    reload()
    assert export() == complete
    load(export(title=EDITABLE))
    assert export() == complete
    click("Edit")
    page.mouse.click(55,436)
    drag(55,436,75,420)
    assert paths(export())[0] != paths(complete)[0]
    click("Undo")
    assert export() == complete
    load(OUTLINE)
    click("Edit")
    page.mouse.click(140,356)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Path","Draw","Extend")
    for label in ("Warp","Straight","Nearest","Extend"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("extend-compact")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export() == before_extension
    print("Passed Pencil continuation at both ends, fitted and straight, cancel, undo and recovery")

    # Sketch a line or a closed shape in one pass with opt-in correction.
    load(LEAF)
    sketch_source = export()
    click("Brushes, Ink","Pencil")
    expect(button("Shapes")).to_have_attribute("aria-pressed","false")
    button("Smoothing").fill("0")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    for label in ["Open","Loop","Fill loop","12 pt","Shapes"]:
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    click("Shapes")
    expect(button("Shapes")).to_have_attribute("aria-pressed","true")
    capture("sketch-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Brushes, Pencil")

    def sketch(points, cancel=False):
        page.evaluate("""([points,cancel]) => {
            const canvas = document.querySelector("canvas");
            points.forEach(([x,y],i) => {
                const type = !i ? "pointerdown" : i+1 < points.length ? "pointermove"
                    : cancel ? "pointercancel" : "pointerup";
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:63,
                    clientX:x,clientY:y+56,button:0,buttons:1,pressure:.6}));
            });
        }""",[points,cancel])

    sketch([(300,260),(430,262),(530,258),(600,260)])
    check_close(numbers(paths(export())[1]),[300,260,600,260])
    click("Undo")
    sketch([(300,260),(430,262),(530,220),(600,260)])
    check_close(numbers(paths(export())[1]),[300,260,430,262,530,220,600,260])
    click("Undo")
    click("Brushes, Pencil","Fill loop","Brushes, Pencil")
    corners = [(300,200),(398,203),(600,200),(598,306),(600,400),(431,398),(300,400),(303,308),(300,203)]
    sketch(corners,True)
    assert export() == sketch_source
    sketch(corners)
    box = export("sketch-box")
    check_close(numbers(paths(box)[1]),[300,200,600,200,600,400,300,400])
    expect_red((400,322,25,40))
    click("Undo")
    assert export() == sketch_source
    click("Redo")
    reload()
    assert export() == box
    load(export(title=EDITABLE))
    assert export() == box
    click("Edit")
    page.mouse.click(300,256)
    drag(300,256,280,246)
    assert paths(export())[1] != paths(box)[1]
    click("Undo")
    assert export() == box
    load(LEAF)
    click("Brushes, Ink","Pencil","Loop","Shapes")
    button("Smoothing").fill("0")
    click("Brushes, Pencil")
    sketch([(500+120*math.cos(i*math.pi/32),300+70*math.sin(i*math.pi/32)) for i in range(65)])
    oval = export("sketch-oval")
    assert paths(oval)[1].count("C") == 8 and paths(oval)[1].endswith("Z")
    reload()
    assert export() == oval
    load(LEAF)
    click("Layers, layer 1","Draw behind","Layers, layer 1")
    click("Brushes, Ink","Pencil","Fill loop","Shapes","Mirror")
    button("Smoothing").fill("0")
    click("Brushes, Pencil")
    sketch([(310,210),(356,291),(410,370),(308,368),(210,370),(258,288),(311,211)])
    twins = export("sketch-twins")
    assert len(paths(twins)) == 3 and paths(twins)[-1] == paths(sketch_source)[0]
    assert all(d.count("L") == 2 and d.endswith("Z") for d in paths(twins)[:2])
    click("Undo")
    assert export() == sketch_source
    click("Redo")
    reload()
    assert export() == twins
    print("Passed Pencil shape correction, opt-in, miss, box, ellipse, mirrored triangles and recovery")

    # Regular edges, opposite winding, noisy samples, seam in the middle of a side.
    for sides, mode in ((5,"Loop"), (6,"Fill loop"), (7,"Fill loop"), (8,"Loop")):
        load(LEAF)
        click("Brushes, Ink","Pencil",mode,"Shapes","Brushes, Pencil")
        step = (-1 if sides % 2 else 1)*math.tau/sides
        corners = [(510+124*math.cos(i*step+.3),300+124*math.sin(i*step+.3))
                   for i in range(sides)]
        trace = []
        for i, (x,y) in enumerate(corners):
            u,v = corners[(i+1)%sides]
            trace.extend([(x+math.cos(3*i),y+math.sin(3*i)),((x+u)/2,(y+v)/2)])
        trace = trace[1:]+trace[:2]
        sketch(trace)
        shape = export("sketch-regular-"+str(sides))
        d = paths(shape)[1]
        assert d.count("L") == sides-1 and d.endswith("Z"), d
        coords = numbers(d)
        nodes = list(zip(coords[::2],coords[1::2]))
        lengths = [math.dist(a,b) for a,b in zip(nodes,nodes[1:]+nodes[:1])]
        assert max(lengths)-min(lengths) < .01 and min(lengths) > 85
        if sides == 6:
            capture("sketch-hexagon")
            click("Undo")
            assert export() == sketch_source
            click("Redo")
            reload()
            assert export() == shape
            load(export(title=EDITABLE))
            assert export() == shape
            x,y = nodes[0]
            click("Edit")
            page.mouse.click(x,y+56)
            drag(x,y+56,x+22,y+44)
            adjusted = numbers(paths(export())[1])
            check_close(adjusted[2:],coords[2:])
            assert math.dist(adjusted[:2],coords[:2]) > 20
            click("Undo")
            assert export() == shape
    print("Passed editable regular Pencil polygons, loop and fill with recovery")

    # Draw a star along its outline, starting halfway to the first valley.
    for tips, mode in ((4,"Loop"), (5,"Fill loop"), (8,"Loop")):
        load(LEAF)
        click("Brushes, Ink","Pencil",mode,"Shapes","Brushes, Pencil")
        step = (-1 if tips % 2 else 1)*math.pi/tips
        corners = [(510+r*math.sin(i*step),300-r*math.cos(i*step))
                   for i in range(2*tips) for r in [62 if i%2 else 145]]
        trace = []
        for i, (x,y) in enumerate(corners):
            u,v = corners[(i+1)%len(corners)]
            trace.extend([(x+math.cos(i),y+math.sin(i)),((x+u)/2,(y+v)/2)])
        trace = trace[1:]+trace[:2]
        sketch(trace,True)
        assert export() == sketch_source
        sketch(trace)
        shape = export("sketch-star-"+str(tips))
        d = paths(shape)[1]
        assert d.count("L") == 2*tips-1 and d.endswith("Z"), d
        coords = numbers(d)
        nodes = list(zip(coords[::2],coords[1::2]))
        lengths = [math.dist(a,b) for a,b in zip(nodes,nodes[1:]+nodes[:1])]
        assert max(lengths)-min(lengths) < .01
        radii = [math.dist(node,(510,300)) for node in nodes]
        for a,b in zip(radii,radii[1:]+radii[:1]):
            assert abs(min(a,b)-62) < 2 and abs(max(a,b)-145) < 2
        if tips == 5:
            capture("sketch-star")
            click("Undo")
            assert export() == sketch_source
            click("Redo")
            reload()
            assert export() == shape
            load(export(title=EDITABLE))
            assert export() == shape
            x,y = nodes[0]
            click("Edit")
            page.mouse.click(x,y+56)
            drag(x,y+56,x+22,y+44)
            adjusted = numbers(paths(export())[1])
            check_close(adjusted[2:],coords[2:])
            assert math.dist(adjusted[:2],coords[:2]) > 20
            click("Undo")
            assert export() == shape
    print("Passed editable Pencil star outlines, cancellation, fill and recovery")

    # Trace a circular arc without returning to contact. Shapes should keep it open.
    load(LEAF)
    click("Brushes, Ink","Pencil")
    button("Smoothing").fill("0")
    click("Brushes, Pencil")
    arc_points = [(round(500+120*math.cos(i*math.pi/36)),round(300+120*math.sin(i*math.pi/36))) for i in range(49)]
    sketch(arc_points)
    raw = paths(export())[1]
    assert raw.count("L") >= 40 and "C" not in raw
    click("Undo","Brushes, Pencil","Shapes","Brushes, Pencil")
    sketch(arc_points,True)
    assert export() == sketch_source
    sketch(arc_points)
    arc_svg = export("sketch-arc")
    arc_path = paths(arc_svg)[1]
    assert arc_path.count("C") == 6 and "L" not in arc_path and "Z" not in arc_path
    arc_xy = numbers(arc_path)
    check_close(arc_xy[:2],arc_points[0])
    check_close(arc_xy[-2:],arc_points[-1])
    for j in range(7):
        x,y = arc_xy[6*j:6*j+2]
        angle = math.radians(j*40)
        assert math.hypot(x-500-120*math.cos(angle),y-300-120*math.sin(angle)) < 1
    click("Undo")
    assert export() == sketch_source
    click("Redo")
    reload()
    assert export() == arc_svg
    load(export(title=EDITABLE))
    assert export() == arc_svg
    click("Edit")
    page.mouse.click(620,356)
    expect(button("Path")).to_be_enabled()
    capture("sketch-arc-nodes")
    drag(620,356,650,372)
    check_close(numbers(paths(export())[1])[:2],[650,316])
    click("Undo")
    assert export() == arc_svg
    print("Passed Pencil arc opt-in, geometry, cancellation, recovery and node editing")

    # A shaky open Z should straighten without losing the two sampled turns.
    load(LEAF)
    click("Brushes, Ink","Pencil")
    button("Smoothing").fill("0")
    click("Brushes, Pencil")
    zig = [(300,190),(420,192),(500,190),(451,239),(400,292),(300,390),(430,388),(500,390)]
    sketch(zig)
    check_close(numbers(paths(export())[1]),[v for p in zig for v in p])
    click("Undo","Brushes, Pencil","Shapes")
    button("Smoothing").fill("0.8")
    click("Brushes, Pencil")
    sketch(zig,True)
    assert export() == sketch_source
    sketch(zig)
    angular = export("sketch-angular")
    z_path = paths(angular)[1]
    assert z_path.count("L") == 3 and "C" not in z_path and "Z" not in z_path
    check_close(numbers(z_path),[300,190,500,190,300,390,500,390])
    click("Undo")
    assert export() == sketch_source
    click("Redo")
    reload()
    assert export() == angular
    load(export(title=EDITABLE))
    assert export() == angular
    click("Edit")
    page.mouse.click(500,246)
    capture("sketch-angular-nodes")
    drag(500,246,525,256)
    check_close(numbers(paths(export())[1]),[300,190,525,200,300,390,500,390])
    click("Undo")
    assert export() == angular
    print("Passed Pencil angular strokes, opt-in, cancellation, recovery and independent corners")

    # Close pencil paths only after crossing the target and returning.
    load(LEAF)
    original = export()
    click("Brushes, Ink","Pencil")
    expect(button("12 pt")).to_be_disabled()
    click("Loop","12 pt","24 pt","4 pt","Fill loop")
    button("Smoothing").fill("0")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    for label in ("Open","Loop","Fill loop","12 pt"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("pencil-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Brushes, Pencil")

    def pencil_box(stop,dy,begin=True):
        page.evaluate("""([stop,dy,begin]) => {
            const canvas = document.querySelector("canvas");
            const dispatch = (type,x,y) => canvas.dispatchEvent(new PointerEvent(type,{
                pointerType:"pen",pointerId:63,clientX:x,clientY:y,button:0,buttons:1,pressure:.6}));
            if (begin) {
                dispatch("pointerdown",300,236);
                dispatch("pointermove",600,236);
                dispatch("pointermove",600,456);
                dispatch("pointermove",300,456);
            }
            dispatch(stop,300,236+dy);
        }""",[stop,dy,begin])
    pencil_box("pointermove",12)
    expect_red((450,320,29,35))
    capture("pencil-closing")
    pencil_box("pointermove",13,False)
    expect_red((450,320,250,255))
    pencil_box("pointercancel",5,False)
    assert export() == original
    pencil_box("pointerup",13)
    miss = export()
    assert not paths(miss)[1].endswith("Z")
    click("Undo")
    pencil_box("pointerup",0)
    filled_loop = export("pencil-filled")
    shape = ET.fromstring(filled_loop).findall(".//{*}path")[1]
    assert shape.get("fill") == "rgb(32,35,50)" and shape.get("d").count("L") == 3 and shape.get("d").endswith("Z")
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == filled_loop
    load(export(title=EDITABLE))
    assert export() == filled_loop
    click("Edit")
    page.mouse.click(600,236)
    drag(600,236,630,216)
    assert paths(export())[1] != paths(filled_loop)[1]
    click("Undo")
    assert export() == filled_loop
    load(LEAF)
    click("Brushes, Ink","Pencil","Loop")
    button("Smoothing").fill("0")
    click("Brushes, Pencil")
    page.mouse.move(300,236)
    page.mouse.down()
    for x,y in ((600,236),(600,456),(300,456),(300,247)):
        page.mouse.move(x,y)
    page.mouse.up()
    stroke_loop = export("pencil-loop")
    shape = ET.fromstring(stroke_loop).findall(".//{*}path")[1]
    assert shape.get("stroke") == "rgb(32,35,50)" and shape.get("d").endswith("Z")
    expect_red((450,320,250,255))
    load(LEAF)
    click("Layers, layer 1","Draw behind","Layers, layer 1")
    click("Brushes, Ink","Pencil","Fill loop","Mirror","Brushes, Pencil")
    pencil_box("pointerup",6)
    group = export()
    assert len(paths(group)) == 3 and paths(group)[-1] == paths(original)[0]
    assert all(d.endswith("Z") for d in paths(group)[:2])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == group
    print("Passed Pencil closure target, fill, mirrored underpainting, cancellation, node edit and replay")

    # Artwork snapping uses the closest visible anchor or center, in screen points.
    load(PAIR)
    original = export()
    click("Brushes, Ink","Snapping","Pen")
    page.mouse.click(100,156)  # exact anchor
    page.mouse.click(246,269)  # ten points from the center of the first rectangle
    page.mouse.click(411,291)  # eleven points from the second center
    page.mouse.click(555,172)  # near the second rectangle's upper right corner
    click("Finish")
    aligned = export("artwork-snap")
    assert len(paths(aligned)) == 3
    check_close(numbers(paths(aligned)[2]),[100,100,240,205,411,235,550,120])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == aligned
    print("Passed exact and nearby artwork snapping, tolerance, undo, redo and reload")

    # Position construction lines without editing the drawing or consuming undo.
    load(LEAF)
    original = export()
    click("Brushes, Ink","Snapping","Guides","Vertical")
    drag(245,250,313,290)
    click("Horizontal")
    page.mouse.click(500,317)
    expect_red((313,250,115,190),(500,317,115,190))
    click("Move")
    drag(316,220,340,274)
    expect_red((313,250,250,255),(337,250,115,190))
    click("Remove")
    page.mouse.click(339,175)
    expect_red((337,250,250,255))
    click("Vertical")
    page.mouse.click(377,230)
    click("Move")
    page.mouse.move(377,233)
    page.mouse.down()
    page.mouse.move(542,245)
    expect_red((542,250,145,178),(377,250,250,255))
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((377,250,115,190),(542,250,250,255))
    expect(button("Undo")).to_be_disabled()
    click("Vertical")
    page.locator("canvas").evaluate("""canvas => {
        const point = (type, pointerType, pointerId, clientX) =>
            canvas.dispatchEvent(new PointerEvent(type,{pointerType,pointerId,
                clientX,clientY:250,pressure:.6,bubbles:true}));
        point("pointerdown","touch",60,416);
        point("pointerdown","pen",61,470);
        point("pointermove","pen",61,493);
        point("pointerup","touch",60,419);
        point("pointerup","pen",61,493);
    }""")
    expect_red((416,250,250,255),(493,250,115,190))
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=360,height=760))
    for label in ("+ V","+ H","Move","Del","Back"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("guide-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(button("Vertical")).to_be_visible()
    click("Pen")
    assert export() == original
    page.mouse.click(384,325)  # independently catch both axes
    page.mouse.click(530,309)
    page.mouse.click(388,461)  # outside the radius
    click("Finish")
    guided = export("guides")
    check_close(numbers(paths(guided)[-1]),[377,261,530,261,388,405])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == guided
    click("Undo")
    expect_red((377,250,250,255),(500,317,250,255))
    click("Layers, layer 1","Lock","Layers, layer 1","Brushes, Ink","Snapping","Guides","Vertical")
    page.mouse.click(374,245)
    expect_red((374,250,115,190))
    click("Brushes, Ink","Undo")
    assert export() == original
    print("Passed construction lines, move, remove, cancel, compact controls and per-axis snap")

    # A page-aligned grid is a display aid. Only resulting coordinates persist.
    load(LEAF)
    no_grid = export()
    click("Brushes, Ink","Snapping","Grid","Coarser grid","Finer grid")
    capture("drawing-grid")
    expect_red((320,263,228,242),(321,263,250,255))
    click("Pen")
    page.mouse.click(325,250)
    page.mouse.click(515,371)
    page.mouse.click(657,389)  # outside the capture radius
    click("Finish")
    aligned = export("grid-pen")
    assert len(paths(aligned)) == 2
    check_close(numbers(paths(aligned)[1]),[320,192,512,320,657,333])
    click("Edit")
    page.mouse.click(320,248)
    drag(320,248,389,286)
    placed = export()
    check_close(numbers(paths(placed)[1]),[384,224,512,320,657,333])
    click("Undo")
    assert export() == aligned
    click("Edit","Brushes, Pen","Shape","Rectangle")
    drag(615,180,866,403)
    rectangle = export()
    check_close(numbers(paths(rectangle)[-1]),[608,128,864,128,864,352,608,352])
    click("Undo","Brushes, Shape","Ink","Brushes, Ink")
    drag(321,441,642,441)
    free = export()
    check_close(numbers(paths(free)[-1])[:2],[321,385])
    click("Undo","2×","Brushes, Ink","Pen")
    page.mouse.click(260,247)
    page.mouse.click(516,378)
    click("Finish")
    zoomed = export()
    check_close(numbers(paths(zoomed)[-1]),[384,256,512,320])
    click("Undo","Fit","Brushes, Pen","Artwork","Snapping","Brushes, Pen")
    expect_red((320,263,250,255))
    click("Undo")
    assert export() == no_grid
    click("Redo")
    reload()
    assert export() == aligned
    expect_red((320,263,250,255))
    print("Passed grid display, pen, node drag, shape, freehand exclusion, zoom, undo and cold reopen")

    # Pair each rotated petal with a reflected twin.
    load(LEAF)
    flower_base = export()
    click("Brushes, Ink","Mirror","Radial","Pair 4×","Place")
    page.mouse.click(400,300)
    expect(button("Pair 8×")).to_be_enabled()
    expect(button("Undo")).to_be_disabled()
    capture("paired-guides")
    click("Brushes, Ink")
    page.mouse.move(440,180)
    page.mouse.down()
    page.mouse.move(475,180,steps=4)
    tips = [(x,y,0,65) for x,y in ((455,180),(520,355),(345,420),(280,245),
                                    (345,180),(520,245),(455,420),(280,355))]
    expect_red(*tips)
    capture("paired-live")
    page.mouse.up()
    expect_red(*tips)
    petals = export("paired-petals")
    assert len(paths(petals)) == 9
    click("Undo")
    assert export() == flower_base
    click("Redo")
    reload()
    assert export() == petals
    load(export(title=EDITABLE))
    assert export() == petals
    click("Edit")
    page.mouse.click(345,180)
    click("Delete selection")
    assert len(paths(export())) == 8
    expect_red((345,180,235,255),(455,180,0,65))
    click("Undo","Edit")
    assert export() == petals
    click("Layers, layer 1","Draw behind","Layers, layer 1","Brushes, Ink","Pencil","Mirror","Radial")
    click(*(["More spokes"]*4),"Pair 8×")
    expect(button("More spokes")).to_be_disabled()
    click("Brushes, Pencil")
    drag(530,265,545,226)
    under = export()
    assert len(paths(under)) == 25 and paths(under)[16:] == paths(petals)
    click("Undo")
    assert export() == petals
    click("Redo")
    reload()
    assert export() == under
    print("Passed paired 4-sector preview, placement, 16 Pencil images behind, one undo and replay")

    load(LEAF)
    click("Brushes, Ink","Mirror","Radial","Pair 4×","Brushes, Ink")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        window.pairPen = (type,x) => canvas.dispatchEvent(new PointerEvent(type,
            {pointerType:"pen",pointerId:86,clientX:x,clientY:330,button:0,buttons:1,pressure:1}));
        pairPen("pointerdown",580);
        for (let i=1;i<=1024;i++) pairPen("pointermove",580+i/8);
    }""")
    checks = [(x,y,0,65) for dx in (92,193) for i in (1,-1) for j in (1,-1)
              for x,y in ((512+i*dx,382+j*52),(512+i*52,382+j*dx))]
    expect_red(*checks)
    page.evaluate('pairPen("pointercancel",708)')
    expect_red(*[(x,y,245,255) for x,y,_,_ in checks])
    assert export() == flower_base
    click("Brushes, Ink","Blob")
    page.get_by_title(re.compile("^Tune")).click()
    nib_value("Nib angle",0.75)
    nib_value("Nib roundness",0.25)
    click("Done","Brushes, Blob")
    page.mouse.move(582,260)
    page.mouse.down()
    tips = [(587,265,0,65),(437,265,0,65),(447,265,235,255),(629,377,235,255)]
    expect_red(*tips)
    page.mouse.up()
    expect_red(*tips)
    assert len(paths(export())) == 9
    click("Undo")
    assert export() == flower_base
    page.set_viewport_size(dict(width=360,height=800))
    click("Brushes, Blob","Ink",*(["More spokes"]*4))
    for title in ("Pair 16×","Fewer spokes","More spokes","Place","Reset","Radial","Stop"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    capture("paired-compact")
    click("Pair 16×","Fewer spokes","Pair 7×","Place")
    page.mouse.click(110,355)
    expect(button("Reset")).to_be_enabled()
    click("Reset","Stop","Brushes, Ink")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed paired pen prefix, cancel, chisel tip and compact controls")

    # Tilt the mirror around a point on the zoomed page.
    load(LEAF)
    plain_leaf = export()
    click("2×","Brushes, Ink","Mirror","Place")
    page.mouse.click(420,350)
    button("Mirror angle").fill("0.75")
    click("Radial")
    expect(button("Reset")).to_be_disabled()
    click("Radial","Flip X","Flip Y")
    expect(button("Reset")).to_be_enabled()
    expect(button("Undo")).to_be_disabled()
    capture("tilted-guides")
    click("Brushes, Ink")
    page.mouse.move(530,320)
    page.mouse.down()
    page.mouse.move(690,320,steps=5)
    expect_red(*[(x,y,0,65) for x,y in ((610,320),(450,160),(390,540),(230,380))])
    capture("tilted-live")
    page.mouse.up()
    diagonal = export("tilted-mirror")
    assert len(paths(diagonal)) == 5
    click("Undo")
    assert export() == plain_leaf
    click("Redo")
    reload()
    assert export() == diagonal
    load(export(title=EDITABLE))
    assert export() == diagonal

    load(LEAF)
    click("Layers, layer 1","Draw behind","Layers, layer 1","Brushes, Ink","Pencil","Mirror","Flip X","Place")
    page.mouse.click(400,300)
    button("Mirror angle").fill("0.25")
    click("Brushes, Pencil")
    drag(120,280,300,280)
    under = export()
    assert len(paths(under)) == 3 and paths(under)[2:] == paths(plain_leaf)
    check_close(numbers(paths(under)[1]),[420,524,420,344])
    click("Undo")
    assert export() == plain_leaf
    click("Redo")
    reload()
    assert export() == under

    load(LEAF)
    click("Brushes, Ink","Mirror")
    button("Mirror angle").fill("0.75")
    click("Brushes, Ink")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        window.mirrorPen = (type,x) => canvas.dispatchEvent(new PointerEvent(type,
            {pointerType:"pen",pointerId:86,clientX:x,clientY:330,button:0,buttons:1,pressure:1}));
        mirrorPen("pointerdown",560);
        for (let i=1;i<=1024;i++) mirrorPen("pointermove",560+i/8);
    }""")
    checks = [(px,py,0,65) for x in (582,685) for px,py in ((x,330),(564,382-x+512))]
    expect_red(*checks)
    page.evaluate('mirrorPen("pointercancel",688)')
    expect_red(*[(x,y,245,255) for x,y,_,_ in checks])
    assert export() == plain_leaf
    click("Brushes, Ink","Fill","Brushes, Fill")
    page.mouse.move(620,300)
    page.mouse.down()
    for x,y in ((670,300),(670,340),(620,340),(620,300)):
        page.mouse.move(x,y,steps=4)
    page.mouse.up()
    squares = export()
    assert len(paths(squares)) == 3 and all(d.endswith("Z") for d in paths(squares)[1:])
    click("Brushes, Fill","Blob","Brushes, Blob")
    drag(535,242,629,242)
    ribbons = export()
    assert len(paths(ribbons)) == 5 and all("C" in d and d.endswith("Z") for d in paths(ribbons)[3:])
    click("Undo")
    assert export() == squares
    click("Redo")
    reload()
    assert export() == ribbons
    page.set_viewport_size(dict(width=370,height=800))
    click("Brushes, Ink","Mirror","Place")
    page.mouse.click(120,352)
    expect(button("Reset")).to_be_enabled()
    button("Mirror angle").fill("0.35")
    for title in ("Mirror angle","Place","Reset","Radial","Flip X"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    capture("tilted-compact")
    click("Reset")
    expect(button("Reset")).to_be_disabled()
    click("Flip X","Flip Y","Both","Brushes, Ink")
    page.set_viewport_size(dict(width=1024,height=768))
    # The contact patch must follow the same reflection as the contour.
    load(LEAF)
    click("Brushes, Ink","Blob","Mirror")
    button("Mirror angle").fill("0.75")
    page.get_by_title(re.compile("^Tune")).click()
    nib_value("Nib angle",0.75)
    nib_value("Nib roundness",0.25)
    click("Done","Brushes, Blob")
    page.mouse.move(240,410)
    page.mouse.down()
    tips = [(245,415,0,65),(489,659,0,65),(489,649,235,255)]
    expect_red(*tips)
    page.mouse.up()
    expect_red(*tips)
    click("Undo")
    assert export() == plain_leaf
    print("Passed tilted reflections, pivot at 2×, Pencil behind, pen cancel, Fill, Blob and compact reset")

    # Radial drawing uses a document-space pivot. Test live previews too.
    load(LEAF)
    original_petal = export()
    click("2×","Brushes, Ink","Mirror","Radial","More spokes","Fewer spokes","Place")
    page.mouse.click(420,350)
    expect(button("Reset")).to_be_enabled()
    expect(button("Undo")).to_be_disabled()
    capture("radial-controls")
    click("Brushes, Ink")
    page.mouse.move(530,320)
    page.mouse.down()
    page.mouse.move(690,320,steps=5)
    expect_red(*[(x,y,0,65) for x,y in [(610,320),(450,540),(230,380),(390,160)]])
    capture("radial-live")
    page.mouse.up()
    petals = export("petals")
    assert len(paths(petals)) == 5
    click("Undo")
    assert export() == original_petal
    click("Redo")
    reload()
    assert export() == petals
    load(export(title=EDITABLE))
    assert export() == petals
    click("Layers, layer 1","Draw behind","Layers, layer 1","Brushes, Ink","Pencil","Mirror","Radial")
    click(*(["More spokes"]*4))
    expect(button("More spokes")).to_be_disabled()
    click("Brushes, Pencil")
    drag(518,293,605,245)
    under = export()
    assert len(paths(under)) == 13 and paths(under)[8:] == paths(petals)
    click("Undo")
    assert export() == petals
    click("Redo")
    reload()
    assert export() == under
    print("Passed radial pressure preview, pivot at 2×, eight-way Pencil behind, undo and replay")

    load(LEAF)
    click("Brushes, Ink","Fill","Mirror","Radial","Brushes, Fill")
    page.mouse.move(550,300)
    page.mouse.down()
    for x,y in ((630,300),(630,340),(550,340),(550,300)):
        page.mouse.move(x,y,steps=4)
    page.mouse.up()
    squares = export()
    assert len(paths(squares)) == 5 and all(d.endswith("Z") for d in paths(squares)[1:])
    click("Brushes, Fill","Blob","Brushes, Blob")
    drag(535,242,629,242)
    ribbons = export()
    assert len(paths(ribbons)) == 9
    for d in paths(ribbons)[5:]:
        assert "C" in d and d.endswith("Z")
    click("Undo")
    assert export() == squares
    click("Redo")
    reload()
    assert export() == ribbons

    load(LEAF)
    click("Brushes, Ink","Mirror","Radial","Brushes, Ink")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        window.spokePen = (type,x) => canvas.dispatchEvent(new PointerEvent(type,
            {pointerType:"pen",pointerId:86,clientX:x,clientY:330,button:0,buttons:1,pressure:1}));
        spokePen("pointerdown",560);
        for (let i=1;i<=1024;i++) spokePen("pointermove",560+i/8);
    }""")
    # Probe the settled prefix and the correctable tail of each image.
    checks = [(px,py,0,65) for x in (582,685) for px,py in
              ((x,330),(564,382+x-512),(1024-x,434),(460,382-x+512))]
    expect_red(*checks)
    page.evaluate('spokePen("pointercancel",688)')
    expect_red(*[(x,y,245,255) for x,y,_,_ in checks])
    assert export() == original_petal
    page.set_viewport_size(dict(width=370,height=800))
    click("Brushes, Ink")
    for title in ("Fewer spokes","More spokes","Place","Reset","Radial","Stop"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    click("Place")
    page.mouse.click(100,352)
    click("Reset","Stop","Brushes, Ink")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed four-way fill and Blob, live pen prefix, cancel and narrow center controls")

    # Pick the rim of a badge. Its highlight must leave the center alone.
    badge = (SVG + b'<path fill="#1c8875" d="M180 100H680V420H180Z"/>'
             b'<path fill="#eb7740" d="M320 260C320 140 520 140 520 260C520 380 320 380 320 260Z"/></svg>')
    load(badge)
    before = export()
    click("Edit","Box","Select all","Mix","Shape Builder")
    def badge_colors():
        return page.evaluate("""async () => {
            for (let i=0;i<3;i++) await new Promise(requestAnimationFrame);
            const ctx = document.querySelector('canvas').getContext('2d');
            return [240,420].map(x => Array.from(ctx.getImageData(x,316,1,1).data.slice(0,3)));
        }""")
    initial = badge_colors()
    page.mouse.click(320,316)
    expect(button("Clear")).to_be_disabled()
    page.mouse.click(240,316)
    expect(button("Keep only")).to_be_enabled()
    stroke = badge_colors()
    assert stroke[0] != initial[0] and stroke[1] == initial[1] == [235,119,64], (initial,stroke)
    drag(210,316,490,316)
    assert badge_colors()[1] != initial[1]
    click("Remove")
    page.mouse.click(420,316)
    assert badge_colors() == stroke
    capture("builder-rim")
    click("Keep only")
    rim = export("builder-rim")
    assert len(paths(rim)) == 1 and paths(rim)[0].count("M") == 2 and paths(rim)[0].count("C") == 2
    assert badge_colors() == [[235,119,64],[255,255,255]]
    reload()
    assert export() == rim
    click("Undo")
    assert export() == before
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == rim
    load(badge)
    click("Edit","Box","Select all","Mix","Shape Builder")
    drag(230,316,550,316)
    click("Copy")
    joined = paths(export())
    assert len(joined) == 3 and joined[:2] == paths(before)
    assert joined[2].count("M") == 1 and "C" not in joined[2]
    windows = (SVG + b'<path fill="#1c8875" d="M180 100H680V420H180Z M220 150V310H350V150Z M410 150V310H610V150Z"/>'
               b'<path fill="#eb7740" d="M720 240H760V300H720Z"/></svg>')
    load(windows)
    before = export()
    click("Edit","Box","Select all","Mix","Shape Builder")
    page.mouse.click(270,286)
    expect(button("Clear")).to_be_disabled()
    drag(270,286,530,286)
    expect(button("Keep only")).to_be_enabled()
    click("Cancel","Cancel")
    assert export() == before
    print("Passed Shape Builder nested cubic, highlight, recovery, seam removal and open windows")

    # Build only part of a cross. A seam tap selects nothing.
    cross = (SVG + b'<path fill="#1C8875" d="M 200 200 L 650 200 L 650 300 L 200 300 Z"/>'
             b'<path fill="#EB7740" d="M 360 110 L 460 110 L 460 390 L 360 390 Z"/></svg>')
    load(cross)
    original_cross = export()
    click("Edit","Box","Select all","Mix","Shape Builder")
    page.mouse.click(360,306)
    expect(button("Clear")).to_be_disabled()
    page.mouse.click(240,306)
    expect(button("Keep only")).to_be_enabled()
    page.mouse.click(520,306)
    expect(button("Keep only")).to_be_enabled()
    click("Copy")
    islands = export("arm-pair")
    assert len(paths(islands)) == 3 and paths(islands)[2].count("M") == 2
    reload()
    assert export() == islands
    click("Undo","Edit","Box","Select all","Mix","Shape Builder")
    page.mouse.click(240,306)
    page.mouse.click(410,211)
    expect(button("Keep only")).to_be_disabled()
    click("Clear")
    page.mouse.move(230,306)
    page.mouse.down()
    page.mouse.move(600,306)
    page.mouse.up()
    click("Remove")
    page.mouse.click(555,306)
    expect(button("Keep only")).to_be_enabled()
    capture("builder")
    click("Cancel","Cancel")
    assert export() == original_cross
    expect(button("Undo")).to_be_disabled()
    click("Mix","Shape Builder")
    drag(230,306,400,306)
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,x] of [["pointerdown",510],["pointermove",600],["pointercancel",600]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:51,
                clientX:x,clientY:306,pressure:.5,buttons:1,button:0}));
        }
    }""")
    click("Keep only")
    built = export("built")
    assert len(paths(built)) == 1 and b"rgb(235,119,64)" in built
    assert set(numbers(paths(built)[0])[::2]) == {200,460}
    click("Undo")
    assert export() == original_cross
    click("Redo")
    reload()
    assert export() == built
    click("Undo","Edit","Box","Select all","Mix","Shape Builder")
    page.mouse.click(535,306)
    click("Copy")
    arm = export("arm")
    assert paths(arm)[:2] == paths(original_cross) and len(paths(arm)) == 3
    reload()
    assert export() == arm
    arm_file = export(title=EDITABLE)
    click("Undo")
    assert export() == original_cross
    load(arm_file)
    assert export() == arm
    print("Passed Shape Builder seam, disconnected regions, sweep, remove, keep, copy and reopen")

    for zoom in (1,2):
        load(CAP)
        if zoom == 2:
            click("2×")
        click("Edit","Box","Select all","Mix","Shape Builder")
        page.mouse.click(512+(350-512)*zoom,382+(260-326)*zoom)
        click("Keep only")
        lens = export("builder-curve")
        assert len(paths(lens)) == 1 and paths(lens)[0].count("C") == 1, paths(lens)
        if zoom == 1:
            initial = lens
        else:
            assert lens == initial
        reload()
        assert export() == lens
        load(export(title=EDITABLE))
        assert export() == lens
    load(CAP)
    cap = export()
    click("Edit","Box","Select all","Mix","Shape Builder")
    drag(230,320,360,320)
    click("Remove")
    page.mouse.click(350,320)
    capture("builder-curve-copy")
    click("Copy")
    copy = export()
    assert paths(copy)[:2] == paths(cap) and paths(copy)[2].count("C") == 1
    click("Undo")
    assert export() == cap
    click("Redo")
    reload()
    assert export() == copy
    print("Passed curved Builder at two zooms with cold and editable reopen")

    # Velocity tunes each brush. Measure actual SVG discs from known pen timestamps.
    load(LEAF)
    def tune():
        page.get_by_title(re.compile("^Tune")).click()
    def timed_line(y, pressure=1):
        page.evaluate("""([y,p]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,ms] of [["pointerdown",220,2000],["pointermove",340,3000],
                ["pointermove",460,4000],["pointermove",580,4020],["pointerup",700,4040]]) {
                const e = new PointerEvent(type,{pointerType:"pen",pointerId:62,
                    clientX:x,clientY:y,button:0,buttons:1,pressure:p});
                Object.defineProperty(e,"timeStamp",{value:ms});
                canvas.dispatchEvent(e);
            }
        }""",[y,pressure])
    def weights(document):
        sizes = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(document)[-1])][::2]
        assert len(sizes) == 5, sizes
        return sizes
    click("Brushes, Ink")
    tune()
    slider("Speed response",0.99)
    capture("speed")
    click("Done","Sketch","Ink","Brushes, Ink")
    timed_line(200)
    thinner = export("speed")
    sizes = weights(thinner)
    assert sizes[0] > 2.4 and sizes[-1] < 0.7, sizes
    click("Brushes, Ink")
    tune()
    slider("Speed response",0.01)
    click("Done","Brushes, Ink")
    timed_line(260)
    sizes = weights(export())
    assert sizes[0] < 0.85 and sizes[-1] > 2.6, sizes
    click("Brushes, Ink")
    tune()
    click("Reset")
    slider("Minimum pressure width",0.5)
    click("Done","Brushes, Ink")
    timed_line(360,0.25)
    weighted = export()
    line = ET.fromstring(weighted).findall(".//{*}path")[-1]
    assert abs(float(line.get("stroke-width"))-3.75) < 0.08, line.attrib
    click("Undo","Redo")
    reload()
    assert export() == weighted
    page.set_viewport_size(dict(width=360,height=760))
    click("Brushes, Ink")
    tune()
    for title in ("Minimum pressure width","Speed response","Done","Reset"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    slider("Speed response",0.8)
    capture("compact-speed")
    click("Reset","Done","Pencil")
    expect(page.get_by_title(re.compile("^Tune"))).to_be_hidden()
    click("Brushes, Pencil")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed timed velocity in both directions, per-brush settings, pressure floor and recovery")

    # The midpoint controls only the available travel above the pressure floor.
    load(LEAF)
    def at_half(y, width):
        click("Done","Brushes, Ink")
        timed_line(y,0.5)
        doc = export()
        line = ET.fromstring(doc).findall(".//{*}path")[-1]
        assert abs(float(line.get("stroke-width"))-width) < 0.001, line.attrib
        return doc
    half = "Half pressure response"
    click("Brushes, Ink")
    tune()
    button("Reset").evaluate("node => { window.staleReset = node; }")
    click("Curve","Soft")
    expect(button(half)).to_have_value("0.8125")
    # Simulate queued events from the previous panel.
    page.evaluate("window.staleReset.click()")
    button("Firm").evaluate("node => { window.staleFirm = node; }")
    click("Tune","Ends")
    page.evaluate("window.staleFirm.click()")
    click("Tune","Curve")
    expect(button(half)).to_have_value("0.8125")
    capture("soft-curve")
    click("Store","1")
    soft = at_half(225,4.65)
    click("Brushes, Ink","Sketch")
    tune()
    click("Curve")
    expect(button(half)).to_have_value("0.5")
    click("Done","Ink")
    tune()
    click("Curve")
    expect(button(half)).to_have_value("0.8125")
    click("Firm")
    firm = at_half(300,1.95)
    click("Undo")
    assert export() == soft
    click("Redo")
    reload()
    assert export() == firm
    click("Brushes, Ink")
    tune()
    click("1 Ink","Curve")
    expect(button(half)).to_have_value("0.8125")
    click("Clear","1 Ink")
    nib_value(half,0.75)
    custom = at_half(375,4.38)
    assert custom != firm
    click("Brushes, Ink")
    tune()
    click("Curve","Linear")
    expect(button(half)).to_have_value("0.5")
    linear = at_half(450,3.3)
    reload()
    assert export() == linear
    click("Brushes, Ink","Blob")
    tune()
    click("Curve","Firm")
    for w,h in ((360,760),(760,360),(568,320),(486,320)):
        page.set_viewport_size(dict(width=w,height=h))
        expect(page.locator("canvas")).to_have_attribute("width",str(w))
        smoothing = "Smooth pressure" if button("Smooth pressure").is_visible() else "Smooth"
        for label in (half,"Soft","Linear","Firm",smoothing,"Tune","Done","Nib angle","Nib roundness"):
            expect(button(label)).to_be_in_viewport()
            bounds = button(label).bounding_box()
            assert min(bounds["width"],bounds["height"]) >= 44, (label,bounds)
        capture(f"curve-{w}")
        click("Tune")
        for label in ("Curve","Minimum pressure width","Speed response"):
            expect(button(label)).to_be_in_viewport()
            assert button(label).bounding_box()["width"] >= 44
        capture(f"curve-tune-{w}")
        click("Curve")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Tune","Reset","Curve")
    expect(button(half)).to_have_value("0.5")
    click("Done","Brushes, Blob")
    print("Passed per-brush midpoint, slider, favorite, exported widths, undo, recovery and compact controls")

    def guided_pen(points,azimuth=None):
        page.locator("canvas").evaluate("""(canvas,[points,a]) => {
            for (const [i,[x,y,p]] of points.entries()) {
                const type = i===0 ? "pointerdown" : i===points.length-1 ? "pointerup" : "pointermove";
                const event = new PointerEvent(type,{pointerType:"pen",pointerId:72,
                    clientX:x,clientY:y,button:0,buttons:1,pressure:p,bubbles:true});
                if (a!==null)
                    Object.defineProperties(event,{altitudeAngle:{value:.45},azimuthAngle:{value:a}});
                canvas.dispatchEvent(event);
            }
        }""",[points,azimuth])

    # Smooth the pressure independently of the path or pressure curve.
    load(LEAF)
    clean = export()
    def pressure_row(y):
        guided_pen([(220+i*120,y,p) for i,p in enumerate((.25,1,.25,1,.25))])
    pressure_row(245)
    raw = export()
    check_close(weights(raw),[.975,3,.975,3,.975])
    click("Undo")
    assert export() == clean
    click("Brushes, Ink")
    tune()
    click("Curve")
    filtering = "Smooth pressure"
    expect(button(filtering)).to_have_attribute("aria-pressed","false")
    click(filtering,"Store","1")
    expect(button(filtering)).to_have_attribute("aria-pressed","true")
    capture("smooth-pressure")
    click("Done","Sketch")
    tune()
    click("Curve")
    expect(button(filtering)).to_have_attribute("aria-pressed","false")
    click("Done","Ink")
    tune()
    click("Curve")
    expect(button(filtering)).to_have_attribute("aria-pressed","true")
    click("Done","Brushes, Ink")
    pressure_row(245)
    smoothed = export("smoothed-pressure")
    # SVG rounds the interior radius (1.9875) to three decimal places.
    check_close(weights(smoothed),[.975,1.988,1.988,1.988,.975])
    click("Undo")
    assert export() == clean
    click("Redo")
    reload()
    assert export() == smoothed
    load(export(title=EDITABLE))
    assert export() == smoothed
    click("Brushes, Ink")
    tune()
    click("1 Ink","Curve")
    expect(button(filtering)).to_have_attribute("aria-pressed","true")
    click("Clear","1 Ink","Tune","Reset","Curve")
    expect(button(filtering)).to_have_attribute("aria-pressed","false")
    click(filtering,"Done","Snapping","Ruler","Brushes, Ink")
    guided_pen([(220,340,.25),(340,400,1),(460,410,.25),(580,400,1),(700,340,.25)])
    constrained = export()
    check_close(weights(constrained),weights(smoothed))
    centers = re.findall(r"M(-?[0-9.]+) (-?[0-9.]+)a",paths(constrained)[-1])
    check_close([float(y) for x,y in centers],[284]*5)
    check_close([float(x)+r for (x,y),r in zip(centers,weights(constrained))],[220,340,460,580,700])
    print("Passed pressure smoothing, per-brush reset, favorite, constrained pen, cold and editable reopen")

    # Parallel drawing keeps the original pressure sequence, including reversals.
    load(LEAF)
    source = export()
    click("Brushes, Ink","Snapping","Ruler")
    expect(button("Ruler angle")).to_have_value("0.5")
    for w,h in ((360,760),(760,360),(568,320),(486,320)):
        page.set_viewport_size(dict(width=w,height=h))
        for label in ("−15°","+15°","0°","Ruler angle","Back"):
            expect(button(label)).to_be_in_viewport()
            assert button(label).bounding_box()["width"] >= 44, (w,label)
        capture(f"ruler-{w}")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Brushes, Ink")
    expect(button("Undo")).to_be_disabled()
    page.mouse.move(270,410)
    page.mouse.down()
    page.mouse.move(630,315)
    expect_red((500,410,0,75),(500,350,240,255))
    capture("ruler-live")
    page.keyboard.press("Escape")
    page.mouse.up()
    assert export() == source
    guided_pen([(230,245,.2),(490,340,.9),(460,225,.5),(360,365,.5)])
    horizontal = export("ruler-pressure")
    def discs(d):
        return [(float(x)+float(r),float(y),float(r)) for x,y,r in
                re.findall(r"M(-?[0-9.]+) (-?[0-9.]+)a([0-9.]+) ",d)]
    marks = discs(paths(horizontal)[-1])
    assert len(marks) == 4 and all(y == 189 for _,y,_ in marks), marks
    assert marks[0][0] < marks[-1][0] < marks[1][0] and marks[0][2] < marks[1][2], marks
    drag(240,330,600,395)
    parallel = export()
    def line_points(d):
        values = numbers(d)
        return list(zip(values[::2],values[1::2]))
    assert all(y == 274 for _,y in line_points(paths(parallel)[-1]))
    click("Brushes, Ink","+15°","+15°","+15°")
    expect(button("45°")).to_be_visible()
    capture("ruler-diagonal")
    click("Mirror","Brushes, Ink")
    drag(210,280,410,340)
    diagonal = export("ruler-mirror")
    assert len(paths(diagonal)) == len(paths(parallel))+2
    for d,sign in zip(paths(diagonal)[-2:],(1,-1)):
        pts = line_points(d)
        x,y = pts[0]
        assert len(pts) >= 2 and abs(pts[-1][0]-x) > 100, pts
        assert all(abs((v-y)-sign*(u-x)) < .005 for u,v in pts),pts
    click("Undo")
    assert export() == parallel
    click("Redo")
    editable = export(title=EDITABLE)
    reload()
    assert export() == diagonal
    load(editable)
    assert export() == diagonal
    click("Brushes, Ink","Snapping","Ruler")
    nib_value("Ruler angle",1)
    expect(button("+15°")).to_be_disabled()
    click("Brushes, Ink")
    drag(300,345,500,530)
    assert all(x == 300 for x,_ in line_points(paths(export())[-1]))
    click("Brushes, Ink","90°","Back","Ruler","Pencil")
    expect(button("Ruler angle")).to_be_hidden()
    expect(button("Ruler")).to_be_hidden()
    click("Ink","Ruler","Back","Brushes, Ink")
    drag(220,430,480,540)
    pts = line_points(paths(export())[-1])
    assert pts[-1][1]-pts[0][1] > 100,pts
    print("Passed parallel ruler, variable pressure, reversal, cancel, mirror, undo, reopen and compact controls")

    # Place one vanishing point without marking the page or capturing a palm.
    load(LEAF)
    source = export()
    click("Brushes, Ink","Snapping","Ruler","+15°","Back","Point")
    capture("point-guides")
    click("Move point")
    page.mouse.move(210,206)
    page.mouse.down()
    page.mouse.move(530,245)
    capture("point-moving")
    page.keyboard.press("Escape")
    page.mouse.up()
    expect(button("Undo")).to_be_disabled()
    assert export() == source
    def converges(pts, cx, cy):
        assert len(pts) >= 2,pts
        x,y = pts[0]
        normal = math.hypot(cx-x,cy-y)
        assert normal > 2 and math.dist(pts[-1],pts[0]) > 10,pts
        assert all(abs((v-y)*(cx-x)-(u-x)*(cy-y))/normal < .005 for u,v in pts),pts
    drag(225,220,390,412)
    first = export()
    converges(line_points(paths(first)[-1]),512,326)
    click("Brushes, Ink","Move point","Cancel")
    assert export() == first
    click("Brushes, Ink","Move point")
    page.locator("canvas").evaluate("""canvas => {
        const event = (type,pointerType,pointerId,clientX,clientY) =>
            canvas.dispatchEvent(new PointerEvent(type,{pointerType,pointerId,
                clientX,clientY,pressure:.6,bubbles:true}));
        event("pointerdown","touch",60,416,215);
        event("pointerdown","pen",61,172,180);
        event("pointermove","pen",61,580,325);
        event("pointerup","touch",60,419,216);
        event("pointerup","pen",61,620,326);
    }""")
    assert export() == first
    guided_pen([(300,470,.2),(440,320,.8),(660,370,.4),(450,460,.4)])
    placed = export("point-pressure")
    rays = discs(paths(placed)[-1])
    converges([(x,y) for x,y,_ in rays],620,270)
    assert len(rays) == 4 and rays[0][2] < rays[1][2],rays
    drag(621,326,630,442)
    free = line_points(paths(export())[-1])
    assert free[-1][1]-free[0][1] > 110,free
    click("Undo","Brushes, Ink","Mirror","Brushes, Ink")
    drag(240,380,400,440)
    paired = export("point-pair")
    assert len(paths(paired)) == len(paths(placed))+2
    for d,cx in zip(paths(paired)[-2:],(620,404)):
        converges(line_points(d),cx,270)
    click("Undo")
    assert export() == placed
    click("Redo")
    editable = export(title=EDITABLE)
    click("Brushes, Ink","Center","Ruler")
    expect(button("15°")).to_be_visible()
    click("Brushes, Ink")
    reload()
    assert export() == paired
    load(editable)
    assert export() == paired
    click("2×","Layers, layer 1","+90°","Layers, layer 1","Brushes, Ink","Snapping","Point","Move point")
    page.mouse.click(540,370)
    drag(370,215,560,360)
    rotated = line_points(paths(export())[-1])
    # At 2x and +90°, the screen offset (+28,-12) maps to (-6,-14).
    converges(rotated,506,312)
    page.set_viewport_size(dict(width=360,height=720))
    click("Brushes, Ink")
    for label in ("Move","Center","Ruler","Back"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("point-compact")
    click("Move","Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed vanishing point, cancellation, palm transfer, mirror, pressure, zoom, rotation and replay")

    def expect_moving_point(x,y):
        # Only the active crosshair turns purple while placing a point.
        page.wait_for_function("""([x,y]) => {
            const p = document.querySelector('canvas').getContext('2d').getImageData(x-12,y-12,24,24).data;
            let count = 0;
            for (let i=0; i<p.length; i+=4) if (p[i]-p[i+1]>60 && p[i+2]-p[i+1]>60) count++;
            return count >= 24;
        }""",arg=[x,y])

    # Both walls share a horizon. The independent Point center survives.
    load(LEAF)
    source = export()
    click("Brushes, Ink","Snapping","Point","Move point")
    page.mouse.click(405,330)
    click("Brushes, Ink","2-pt")
    expect(button("Left")).to_have_attribute("aria-pressed","true")
    expect_guide(244,370,24,24,24)
    capture("perspective-left")
    click("Right","Move")
    page.mouse.move(665,210)
    page.mouse.down()
    page.mouse.move(852,248)
    expect_moving_point(852,248)
    capture("perspective-draft")
    page.keyboard.press("Escape")
    page.mouse.up()
    expect(button("Undo")).to_be_disabled()
    assert export() == source
    drag(514,275,690,450)
    converges(line_points(paths(export())[-1]),768,326)
    click("Undo","Brushes, Ink","Move")
    drag(730,322,855,255)
    expect(button("Undo")).to_be_disabled()
    guided_pen([(460,432,.2),(571,410,.9),(644,357,.7),(760,265,.4)])
    right = export("perspective-pressure")
    rays = discs(paths(right)[-1])
    assert len(rays) == 4 and rays[0][2] < rays[1][2],rays
    converges([(x,y) for x,y,_ in rays],855,199)
    click("Brushes, Ink","Left")
    expect_guide(244,243,24,24,24)
    drag(460,432,240,285)
    expect(button("Left")).to_have_attribute("aria-pressed","true")
    click("Up")
    expect(button("3-pt")).to_be_enabled()
    drag(460,432,399,284)
    capture("perspective-up")
    click("Brushes, Ink")
    building = export("perspective-building")
    converges(line_points(paths(building)[-2]),256,199)
    assert all(x == 460 for x,_ in line_points(paths(building)[-1]))
    click("Undo")
    assert len(paths(export())) == len(paths(right))+1
    click("Redo")
    assert export() == building
    click("Brushes, Ink","Reset","Back","Brushes, Ink")
    drag(240,350,470,430)
    converges(line_points(paths(export())[-1]),405,274)
    click("Undo","Brushes, Ink","2-pt","Mirror","Brushes, Ink")
    drag(380,228,571,350)
    reflected = export()
    for d,cx in zip(paths(reflected)[-2:],(256,768)):
        converges(line_points(d),cx,326)
    editable = export(title=EDITABLE)
    reload()
    assert export() == reflected
    load(editable)
    assert export() == reflected
    # At +90°, x=100 sits in the margin below the rotated page.
    click("Layers, layer 1","+90°","Layers, layer 1","Brushes, Ink","Snapping","Point","2-pt","Move")
    page.mouse.click(100,245)
    expect(button("Undo")).to_be_disabled()
    drag(585,450,370,307)
    converges(line_points(paths(export())[-1]),375,738)
    load(editable)
    click("2×","Layers, layer 1","+90°","Layers, layer 1","Brushes, Ink","Snapping","Point","2-pt","Right","Move")
    page.mouse.click(540,470)
    drag(330,270,530,355)
    converges(line_points(paths(export())[-1]),556,312)
    page.set_viewport_size(dict(width=360,height=720))
    click("Brushes, Ink")
    for label in ("Left","Right","Up","Move","Reset","Back"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("perspective-compact")
    click("Left","Move","Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed two-point pressure, horizon, cancel, verticals, mirror, compact controls, rotation and recovery")

    # Look up, then down. The two wall points stay on the same horizon.
    load(LEAF)
    source = export()
    click("Brushes, Ink","Snapping","Point","2-pt","Up","3-pt")
    expect(button("Third")).to_have_attribute("aria-pressed","true")
    expect_guide(500,207,24,24,24)
    capture("perspective-tower")
    click("Move")
    page.mouse.move(635,330)
    page.mouse.down()
    page.mouse.move(750,490)
    expect_moving_point(750,490)
    page.keyboard.press("Escape")
    page.mouse.up()
    expect(button("Undo")).to_be_disabled()
    assert export() == source
    guided_pen([(320,470,.2),(342,388,.8),(431,325,.5),(545,230,.4)])
    tower = export("perspective-tower")
    rays = discs(paths(tower)[-1])
    assert len(rays) == 4 and rays[1][2] > rays[0][2],rays
    converges([(x,y) for x,y,_ in rays],512,163)
    click("Brushes, Ink","Move")
    drag(630,310,750,490)
    drag(330,255,630,371)
    street = export("perspective-street")
    converges(line_points(paths(street)[-1]),750,434)
    click("Undo")
    assert export() == tower
    click("Redo")
    assert export() == street
    click("Brushes, Ink","Left")
    drag(442,210,280,363)
    click("Right")
    drag(442,210,710,360)
    click("2-pt")
    expect(button("Up")).to_have_attribute("aria-pressed","true")
    drag(442,280,535,412)
    click("3-pt","Brushes, Ink")
    drag(442,280,585,334)
    building = export()
    edges = paths(building)[-4:]
    converges(line_points(edges[0]),256,326)
    converges(line_points(edges[1]),768,326)
    assert all(x == 442 for x,_ in line_points(edges[2]))
    converges(line_points(edges[3]),750,434)
    editable = export(title=EDITABLE)
    reload()
    assert export() == building
    load(editable)
    assert export() == building
    click("Layers, layer 1","+90°","Layers, layer 1","Brushes, Ink","Snapping","Point","2-pt","Up","3-pt","Move")
    page.mouse.click(910,402)
    drag(330,270,530,355)
    converges(line_points(paths(export())[-1]),532,-72)
    page.set_viewport_size(dict(width=360,height=720))
    click("Brushes, Ink")
    for label in ("Left","Right","Third","Move","Reset","2-pt"):
        expect(button(label)).to_be_in_viewport(ratio=1)
        assert button(label).bounding_box()["width"] >= 44
    capture("perspective-street-compact")
    click("Reset")
    expect(button("Left")).to_have_attribute("aria-pressed","true")
    click("Third","Move","Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed three-point drawing, towers, streets, pressure, switch, compact, rotation and replay")

    # Rotate the view under a horizontal page ruler. A tilted stylus points
    # either along or across the projected line, despite sideways hand motion.
    load(LEAF)
    click("Layers, layer 1","+90°","Layers, layer 1","Brushes, Ink","Tilt",
          "Snapping","Ruler","Brushes, Tilt")
    def ruled_tilt(x,azimuth):
        page.locator("canvas").evaluate("""(canvas,[x,a]) => {
            for (const [type,dx,y] of [["pointerdown",0,220],["pointermove",70,315],
                    ["pointermove",100,430],["pointerup",125,510]]) {
                const event = new PointerEvent(type,{pointerType:"pen",pointerId:83,
                    clientX:x+dx,clientY:y,button:0,buttons:1,pressure:.65,bubbles:true});
                Object.defineProperties(event,{altitudeAngle:{value:.45},azimuthAngle:{value:a}});
                canvas.dispatchEvent(event);
            }
        }""",[x,azimuth])
        doc = export()
        d = paths(doc)[-1]
        radii = discs(d)
        if radii:
            assert max(y for _,y,_ in radii)-min(y for _,y,_ in radii) < .005,radii
            return radii[1][2]*2
        pts = line_points(d)
        assert all(abs(y-pts[0][1]) < .005 for _,y in pts),pts
        return float(ET.fromstring(doc).findall(".//{*}path")[-1].get("stroke-width"))
    thin = ruled_tilt(380,math.pi/2)
    thick = ruled_tilt(530,0)
    assert thick > 4*thin > 0,(thin,thick)
    print("Passed rotated page ruler with Tilt width along and across the projected line")

    # Each contact sets its own radius. Guide rings never enter the document.
    load(LEAF)
    source = export()
    click("Brushes, Ink","Snapping","Point","Rings")
    capture("rings-idle")
    page.set_viewport_size(dict(width=360,height=720))
    for label in ("Move","Center","Point","Ruler","Oval","Back"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44,label
    capture("rings-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    click("Move point","Cancel")
    page.mouse.move(652,382)
    page.mouse.down()
    page.mouse.move(515,540,steps=16)
    capture("rings-live")
    page.keyboard.press("Escape")
    page.mouse.up()
    assert export() == source
    expect(button("Undo")).to_be_disabled()
    def on_ring(pts, cx, cy, radius):
        assert len(pts) >= 2,pts
        assert all(abs(math.hypot(x-cx,y-cy)-radius) < .005 for x,y in pts),pts
    # The first sparse turn enters a cached prefix. Its midpoint must stay
    # on the circle while drawing, after lift, and after rebuilding the page.
    def long_ring(cancel):
        page.locator("canvas").evaluate("""async canvas => {
            const pen = (type,x,y) => canvas.dispatchEvent(new PointerEvent(type,{
                pointerType:"pen",pointerId:78,clientX:x,clientY:y,button:0,
                buttons:type==="pointerup"?0:1,pressure:.8,bubbles:true}));
            pen("pointerdown",652,382);
            for(let i=0;i<512;i++) {
                const a = Math.PI/2+i/512;
                pen("pointermove",512+140*Math.cos(a),382+140*Math.sin(a));
                if (i%64===0) await new Promise(requestAnimationFrame);
            }
            window.liftRing = () => pen("pointerup",394,458);
        }""")
        expect_red((611,481,0,140),(582,452,245,255))
        capture("ring-prefix")
        if cancel:
            page.keyboard.press("Escape")
        page.evaluate("liftRing()")
    long_ring(True)
    expect_red((611,481,245,255))
    assert export() == source
    long_ring(False)
    expect(button("Undo")).to_be_enabled()
    expect_red((611,481,0,140),(582,452,245,255))
    committed_arc = export()
    click("Undo")
    assert export() == source
    click("Redo")
    assert export() == committed_arc
    reload()
    assert export() == committed_arc
    expect_red((611,481,0,140),(582,452,245,255))
    click("Undo")
    click("Brushes, Ink","Snapping","Point","Rings")
    guided_pen([(652,382,.2),(602,472,.8),(512,510,.4),(450,460,.4),(512,510,.5)])
    ring = export("ring-pressure")
    arc = discs(paths(ring)[-1])
    on_ring([(x,y) for x,y,_ in arc],512,326,140)
    peak = max(arc,key=lambda p:p[2])
    assert len(arc) > 5 and arc[0][2] < peak[2] and min(x for x,_,_ in arc) < arc[-1][0],arc
    assert math.dist(peak[:2],(512+140/math.sqrt(2),326+140/math.sqrt(2))) < .005,peak
    errors_at_midpoints = [140-math.hypot((a[0]+b[0])/2-512,(a[1]+b[1])/2-326)
                           for a,b in zip(arc,arc[1:])]
    assert max(errors_at_midpoints) < .255,errors_at_midpoints
    capture("rings-sparse")
    def trace_circle(cx,cy,radius):
        page.mouse.move(cx+radius,cy)
        page.mouse.down()
        for i in range(1,73):
            a = math.tau*i/72
            r = radius+12*math.sin(4*a)
            page.mouse.move(cx+r*math.cos(a),cy+r*math.sin(a))
        page.mouse.up()
    trace_circle(512,382,83)
    nested = line_points(paths(export())[-1])
    on_ring(nested,512,326,83)
    assert len(nested) >= 70 and math.dist(nested[0],nested[-1]) < .005,nested
    capture("rings-dense")
    click("Undo")
    assert export() == ring
    click("Brushes, Ink","Move point")
    page.mouse.click(390,326)
    click("Brushes, Ink","Mirror","Brushes, Ink")
    drag(510,326,390,510)
    pair = export("rings-mirror")
    assert len(paths(pair)) == len(paths(ring))+2
    for d,cx in zip(paths(pair)[-2:],(390,634)):
        on_ring(line_points(d),cx,270,120)
    click("Undo")
    assert export() == ring
    click("Redo")
    editable = export(title=EDITABLE)
    reload()
    assert export() == pair
    load(editable)
    assert export() == pair
    click("2×","Layers, layer 1","+90°","Layers, layer 1","Brushes, Ink","Snapping","Point","Rings","Move point")
    page.mouse.click(540,370)
    drag(700,370,540,560)
    on_ring(line_points(paths(export())[-1]),506,312,80)
    click("Brushes, Ink","Snapping","Brushes, Ink")
    drag(700,370,540,610)
    assert math.dist(line_points(paths(export())[-1])[-1],(506,312)) > 115
    print("Passed Rings, pressure reversal, nested circles, cancel, mirror, zoom, rotation, recovery and freehand")

    # Steady is suspended only for this gesture. Pressure ends and tilt
    # still operate on the positions after projection.
    load(LEAF)
    click("Brushes, Ink","Snapping","Point","Rings")
    page.get_by_title(re.compile("^Tune")).click()
    click("Steady","Ends")
    nib_value("Start taper",1)
    nib_value("End taper",1)
    click("Done","Brushes, Ink")
    trace_circle(512,382,100)
    tapered_ring = discs(paths(export())[-1])
    on_ring([(x,y) for x,y,_ in tapered_ring],512,326,100)
    assert 3*max(tapered_ring[0][2],tapered_ring[-1][2]) < max(r for _,_,r in tapered_ring)
    click("Brushes, Ink")
    page.get_by_title(re.compile("^Tune")).click()
    expect(button("Steady")).to_have_attribute("aria-pressed","true")
    click("Reset","Done","Tilt","Brushes, Tilt")
    def ring_tip(azimuth):
        guided_pen([(612,282,.7),(660,382,.7),(612,482,.7),(512,542,.7)],azimuth)
        tips = discs(paths(export())[-1])
        on_ring([(x,y) for x,y,_ in tips],512,326,math.sqrt(20000))
        return max(tips,key=lambda point:point[0])[2]
    assert ring_tip(0) > 4*ring_tip(math.pi/2)
    print("Passed Rings with tapered ends, Steady restoration and Tilt along the tangent")

    # Draw concentric ovals with the page ruler tilted 30 degrees.
    load(LEAF)
    source = export()
    click("Brushes, Ink","Snapping","Ruler","+15°","+15°","Back","Point","Rings","Oval")
    for w,h in ((320,690),(360,720),(568,320),(1024,768)):
        page.set_viewport_size(dict(width=w,height=h))
        for label in ("Wide","Ring ratio","100%","30°","Done"):
            expect(button(label)).to_be_in_viewport()
            assert button(label).bounding_box()["width"] >= 44,(w,label)
        capture(f"oval-{w}")
    click("100%")
    expect(button("50%")).to_be_visible()
    capture("oval-wide")
    click("Brushes, Ink")
    def ellipse_points(cx,cy,r,ratio,degrees):
        t = math.radians(degrees)
        c,s = math.cos(t),math.sin(t)
        points = []
        for i in range(49):
            a = i*math.tau/48
            wobble = r+26*math.sin(3*a)
            u,v = wobble*math.cos(a),wobble*ratio*math.sin(a)
            points.append((cx+c*u-s*v,cy+s*u+c*v,.2+i/80))
        return points
    def on_ellipse(d,cx,cy,r,ratio,degrees):
        t = math.radians(degrees)
        c,s = math.cos(t),math.sin(t)
        pts = discs(d)
        assert len(pts) >= 49 and pts[0][2] < pts[-1][2],pts
        for x,y,_ in pts:
            u,v = (x-cx)*c+(y-cy)*s,(y-cy)*c-(x-cx)*s
            assert abs(math.hypot(u,v/ratio)-r) < .015,(x,y,u,v,r)
    guided_pen(ellipse_points(512,382,160,.5,30))
    wide = export("oval-wide")
    on_ellipse(paths(wide)[-1],512,326,160,.5,30)
    click("Brushes, Ink","Wide")
    nib_value("Ring ratio",0)
    expect(button("25%")).to_be_visible()
    capture("oval-tall")
    click("Done","Move point")
    page.mouse.click(450,360)
    click("Brushes, Ink","Mirror","Brushes, Ink")
    guided_pen(ellipse_points(450,360,127,.25,120))
    tall = export("oval-tall")
    assert len(paths(tall)) == len(paths(wide))+2
    for d,cx,angle in zip(paths(tall)[-2:],(450,574),(120,-120)):
        on_ellipse(d,cx,304,127,.25,angle)
    click("Undo")
    assert export() == wide
    click("Redo")
    editable = export(title=EDITABLE)
    click("Brushes, Ink","Oval","30°","25%")
    expect(button("100%")).to_be_visible()
    click("Done","Ruler")
    expect(page.get_by_role("button", name="0°", exact=True)).to_have_attribute("aria-pressed","true")
    reload()
    assert export() == tall
    load(editable)
    assert export() == tall
    click("Layers, layer 1","+90°","Layers, layer 1","Brushes, Ink","Snapping","Point","Rings","Oval")
    expect(button("Wide")).to_be_visible()
    click("100%","Brushes, Ink")
    guided_pen(ellipse_points(512,382,140,.5,90))
    on_ellipse(paths(export())[-1],512,326,140,.5,0)
    click("Undo")
    assert export() == tall
    print("Passed rotated oval guides, ratio, tall and wide, center, mirrored pressure, replay and reset")

    # Taper by measured distance even with just two pointer positions.
    load(LEAF)
    clean = export()
    click("Brushes, Ink","Blob")
    page.get_by_title(re.compile("^Tune")).click()
    click("Ends")
    nib_value("Start taper",0.5)
    nib_value("End taper",1)
    capture("taper-ends")
    for w,h in ((360,760),(760,360),(568,320),(486,320)):
        page.set_viewport_size(dict(width=w,height=h))
        expect(page.locator("canvas")).to_have_attribute("width",str(w))
        for label in ("Start taper","End taper","Nib angle","Nib roundness","Tune","Off","Done"):
            expect(button(label)).to_be_in_viewport()
            assert button(label).bounding_box()["width"] >= 44
        capture(f"taper-ends-{w}")
        click("Tune")
        for label in ("Minimum pressure width","Speed response"):
            expect(button(label)).to_be_in_viewport()
            assert button(label).bounding_box()["width"] >= 44
        click("Ends")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    click("Store","1","Off")
    expect(button("End taper")).to_have_value("0")
    click("1 Blob","Ends")
    expect(button("End taper")).to_have_value("1")
    click("Done","Brushes, Blob")
    def flick(cancel=False):
        page.evaluate("""cancel => {
            const c = document.querySelector("canvas");
            for (const [type,x] of [["pointerdown",200],[cancel?"pointercancel":"pointerup",600]]) {
                c.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:98,clientX:x,
                    clientY:360,button:0,buttons:1,pressure:1}));
            }
        }""",cancel)
    flick(True)
    assert export() == clean
    flick()
    expect_red((203,366,235,255),(301,369,0,65),(401,369,0,65),(595,365,235,255))
    tapered = export("taper-blob")
    assert len(paths(tapered)) == 2 and paths(tapered)[1].endswith("Z")
    click("Undo")
    assert export() == clean
    click("Redo")
    reload()
    assert export() == tapered
    load(export(title=EDITABLE))
    assert export() == tapered
    click("Brushes, Ink")
    page.get_by_title(re.compile("^Tune")).click()
    click("1 Blob","Ends")
    expect(button("Start taper")).to_have_value("0.5")
    expect(button("End taper")).to_have_value("1")
    click("Clear","1 Blob","Tune","Reset","Ends")
    expect(button("Start taper")).to_have_value("0")
    click("Done","Ink","Mirror")
    page.get_by_title(re.compile("^Tune")).click()
    click("Ends")
    nib_value("End taper",1)
    click("Done","Brushes, Ink")
    drag(150,260,350,260)
    expect_red((156,261,0,65),(344,262,235,255),(868,261,0,65),(680,262,235,255))
    mirrored_ends = export()
    assert len(paths(mirrored_ends)) == 4
    click("Undo")
    assert export() == tapered
    click("Redo")
    reload()
    assert export() == mirrored_ends
    print("Passed taper lengths, sparse Blob, cancel, both layouts, favorites, mirror and replay")

    # Tip width is independent of length, even in a favorite saved before
    # either ramp was enabled. The preview reads from start to end.
    load(LEAF)
    clean = export()
    click("Brushes, Ink","Blob")
    tune()
    click("Ends","Tips")
    start_tip,end_tip = "Start tip width","End tip width"
    expect(page.get_by_text("Set a taper length first",exact=True)).to_be_visible()
    nib_value(start_tip,.75)
    nib_value(end_tip,.25)
    click("Store","1","Off")
    expect(button(start_tip)).to_have_value("0")
    expect(button(end_tip)).to_have_value("0")
    click("1 Blob","Ends")
    expect(button("Start taper")).to_have_value("0")
    nib_value("Start taper",.5)
    nib_value("End taper",1)
    click("Tips")
    expect(button(start_tip)).to_have_value("0.75")
    expect(button(end_tip)).to_have_value("0.25")
    capture("taper-widths")
    for w,h in ((360,760),(760,360),(568,320),(486,320)):
        page.set_viewport_size(dict(width=w,height=h))
        expect(page.locator("canvas")).to_have_attribute("width",str(w))
        lengths = "Lengths" if button("Lengths").is_visible() else "Ends"
        for label in (start_tip,end_tip,"Nib angle","Nib roundness",lengths,"Tune","Off","Done"):
            expect(button(label)).to_be_in_viewport()
            box = button(label).bounding_box()
            assert min(box["width"],box["height"]) >= 44, (w,label,box)
        capture(f"taper-widths-{w}")
        click(lengths,"Tips")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    click("Store","1 Blob","Tune","Reset","Ends","Tips")
    expect(button(start_tip)).to_have_value("0")
    click("1 Blob","Done","Brushes, Blob")
    flick(True)
    assert export() == clean
    flick()
    variable = export("custom-tips")
    assert len(paths(variable)) == 2 and paths(variable)[1].endswith("Z")
    click("Undo")
    assert export() == clean
    click("Redo")
    reload()
    assert export() == variable
    load(export(title=EDITABLE))
    assert export() == variable
    click("Brushes, Ink")
    tune()
    click("1 Blob","Ends","Tips")
    expect(button(start_tip)).to_have_value("0.75")
    expect(button(end_tip)).to_have_value("0.25")
    click("Clear","1 Blob","Done","Ink")
    tune()
    click("Ends","Tips")
    expect(button(start_tip)).to_have_value("0")
    nib_value(start_tip,.75)
    nib_value(end_tip,.25)
    click("Lengths")
    nib_value("Start taper",1)
    nib_value("End taper",1)
    click("Done","Snapping","Ruler","Brushes, Ink")
    guided_pen([(220,460,1),(340,500,1),(460,410,1),(580,490,1),(700,460,1)])
    ruled = export("custom-tips-ruled")
    check_close(weights(ruled),[2.1,2.55,3,1.95,.9])
    centers = re.findall(r"M(-?[0-9.]+) (-?[0-9.]+)a",paths(ruled)[-1])
    check_close([float(y) for x,y in centers],[404]*5)
    click("Undo")
    assert export() == variable
    click("Redo")
    editable = export(title=EDITABLE)
    load(editable)
    assert export() == ruled
    print("Passed independent tip widths, per-brush defaults, Blob, guide, cancel, compact, favorites and replay")

    # Steady holds the pen tip and attenuates fine alternating displacement.
    load(LEAF)
    clean = export()
    def wobble(cancel=False):
        page.evaluate("""cancel => {
            const canvas = document.querySelector("canvas");
            for (let i=0; i<33; i++) {
                const kind = !i ? "pointerdown" : i<32 ? "pointermove" : cancel ? "pointercancel" : "pointerup";
                canvas.dispatchEvent(new PointerEvent(kind,{pointerType:"pen",pointerId:81,
                    clientX:320+i,clientY:296+(i%2?1:-1),button:0,buttons:1,pressure:1}));
            }
        }""",cancel)
    wobble()
    raw = export()
    assert numbers(paths(raw)[-1])[1::2] == [239+i%2*2 for i in range(33)]
    click("Undo","Brushes, Ink")
    page.get_by_title(re.compile("^Tune")).click()
    expect(button("Steady")).to_have_attribute("aria-pressed","false")
    click("Steady","Store","1","Reset")
    expect(button("Steady")).to_have_attribute("aria-pressed","false")
    click("1 Ink")
    expect(button("Steady")).to_have_attribute("aria-pressed","true")
    capture("steady")
    click("Done","Brushes, Ink")
    wobble(True)
    assert export() == clean
    wobble()
    steady = export()
    ys = numbers(paths(steady)[-1])[1::2]
    assert len(ys)==33 and ys[0]==ys[-1]==239 and max(abs(y-240) for y in ys[4:-4]) < .35, ys
    click("Undo")
    assert export()==clean
    click("Redo")
    reload()
    assert export()==steady
    click("Brushes, Ink")
    page.get_by_title(re.compile("^Tune")).click()
    click("1 Ink")
    expect(button("Steady")).to_have_attribute("aria-pressed","true")
    click("Clear","1 Ink","Reset","Done","Brushes, Ink")
    print("Passed Steady, contact, jitter, cancellation, saved settings and reload")

    # Angle retains a centerline with direction-dependent pressure widths.
    load(LEAF)
    click("Brushes, Ink","Angle")
    page.get_by_title(re.compile("^Tune")).click()
    def expect_angle(degrees,percent):
        expect(page.get_by_text(f"Angle {degrees}°",exact=True)).to_be_visible()
        for label,value in (("Nib angle",(degrees+90)/180),("Nib roundness",percent/100)):
            expect(button(label)).to_be_visible()
            actual = float(button(label).input_value())
            assert math.isclose(actual,value,abs_tol=1e-6),(label,actual,value)
    expect_angle(-30,20)
    nib_value("Nib angle",0.5)
    nib_value("Nib roundness",0.25)
    click("Store","1","Reset")
    expect_angle(-30,20)
    click("1 Angle")
    expect_angle(0,25)
    for width,height in ((320,620),(600,320)):
        page.set_viewport_size(dict(width=width,height=height))
        expect(page.locator("canvas")).to_have_attribute("width",str(width))
        for label in ("Nib angle","Nib roundness","Minimum pressure width","Speed response","Reset","Done"):
            expect(button(label)).to_be_in_viewport()
            bounds = button(label).bounding_box()
            assert min(bounds["width"],bounds["height"]) >= 44,(label,bounds)
        expect_angle(0,25)
        capture(f"angle-tune-{width}")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    click("Done","Brushes, Angle")
    page.mouse.move(300,300)
    page.mouse.down()
    page.mouse.move(600,300,steps=5)
    expect_red((450,301,0,65),(450,306,235,255))
    page.mouse.up()
    drag(700,200,700,450)
    expect_red((450,301,0,65),(450,306,235,255),(707,300,0,65),(715,300,235,255))
    def angle_widths(data):
        return [float(p.get("stroke-width")) for p in ET.fromstring(data).findall(".//{*}path")
                if p.get("stroke-width")]
    angled = export("angle-widths")
    check_close(angle_widths(angled),[5.5,22])
    click("Undo")
    check_close(angle_widths(export()),[5.5])
    click("Redo")
    reload()
    assert export()==angled
    click("Brushes, Ink")
    page.get_by_title(re.compile("^Tune")).click()
    expect(button("Nib angle")).to_have_count(0)
    click("1 Angle")
    expect_angle(0,25)
    click("Clear","1 Angle")
    nib_value("Nib angle",1)
    click("Done","Brushes, Angle")
    drag(300,400,600,400)
    drag(800,200,800,450)
    turned = export()
    check_close(angle_widths(turned),[5.5,22,22,5.5])
    load(export(title=EDITABLE))
    assert export()==turned
    print("Passed adjustable Angle pen, live widths, compact controls, favorites, undo and editable replay")

    # Favorite brushes belong to the artist, independently of each drawing.
    load(LEAF)
    clean = export()
    def tune_brush():
        page.get_by_title(re.compile("^Tune")).click()
    def set_brush(label,value):
        button(label).evaluate("""(slider,value) => {
            slider.valueAsNumber=value;
            slider.dispatchEvent(new Event('input',{bubbles:true}));
        }""",value)
        expect(button(label)).to_have_value(str(value))
    click("Brushes, Ink","Blob","Jade")
    set_brush("Smoothing",0.25)
    tune_brush()
    settings={"Brush diameter":0.75,"Nib angle":0.5,"Nib roundness":0.25,
              "Minimum pressure width":0.5,"Speed response":0.75}
    for label,value in settings.items():
        set_brush(label,value)
    expect(button("1")).to_be_disabled()
    click("Store","Back")
    expect(button("1")).to_be_disabled()
    click("Store","1","Reset","Red","Store","2","1 Blob")
    for label,value in settings.items():
        expect(button(label)).to_have_value(str(value))
    expect(button("Undo")).to_be_disabled()
    capture("favorites")
    click("Done")
    expect(button("Smoothing")).to_have_value("0.25")
    click("Brushes, Blob")
    assert export() == clean
    page.mouse.click(300,320)
    first = export()
    assert b"rgb(19,134,101)" in first
    load(LEAF)
    click("Brushes, Ink")
    tune_brush()
    click("2 Blob")
    expect(button("Nib roundness")).to_have_value("1")
    click("1 Blob")
    for label,value in settings.items():
        expect(button(label)).to_have_value(str(value))
    page.set_viewport_size(dict(width=320,height=720))
    for label in ("1","2","3","4","Store","Clear"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("favorites-compact")
    page.set_viewport_size(dict(width=640,height=320))
    expect(button("1 Blob")).to_be_in_viewport()
    for label in ("1 Blob","2 Blob","3","4","Store","Clear"):
        assert button(label).bounding_box()["y"] >= 86
    click("2 Blob","1 Blob")
    for label,value in settings.items():
        expect(button(label)).to_have_value(str(value))
    capture("favorites-wide")
    click("Done","Brushes, Blob")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    page.mouse.click(300,320)
    assert export()==first
    click("Brushes, Blob","Sketch")
    tune_brush()
    click("Store","1 Blob","Clear","2 Blob")
    expect(button("2")).to_be_disabled()
    click("Done","Brushes, Sketch")
    reload()
    click("Brushes, Ink")
    tune_brush()
    click("1 Sketch")
    expect(button("Brushes, Sketch")).to_be_enabled()
    expect(button("2")).to_be_disabled()
    click("Clear","1 Sketch")
    expect(button("Clear")).to_be_disabled()
    # A broken value must not replace the active brush. Block one storage
    # write and verify the failure is visible without creating a phantom slot.
    page.evaluate("""() => {
        localStorage.setItem("moxi.preference.vector-editor.1","AAAA");
        window.oldSet=Storage.prototype.setItem;
        Storage.prototype.setItem=function(k,v) {
            if (k.startsWith("moxi.preference.")) throw new Error("quota");
            oldSet.call(this,k,v);
        };
    }""")
    click("Done")
    tune_brush()
    expect(button("2 ?")).to_be_disabled()
    click("Store","3")
    expect(page.get_by_text("Cannot save favorites",exact=True)).to_be_visible()
    expect(button("3")).to_be_disabled()
    page.evaluate("Storage.prototype.setItem=window.oldSet; delete window.oldSet")
    click("Clear","2 ?","Done","Brushes, Sketch")
    assert export()==first
    print("Passed favorite brushes, save, recall, document switch, replace, clear and denial")

    # A broad nib changes the cap shape as well as the sweep width.
    load(LEAF)
    click("Brushes, Ink","Blob")
    page.get_by_title(re.compile("^Tune")).click()
    nib_value("Nib angle",0.5)
    nib_value("Nib roundness",0.25)
    capture("broad")
    click("Done","Brushes, Blob")
    page.mouse.move(300,300)
    page.mouse.down()
    page.mouse.move(600,300,steps=4)
    expect_red((292,300,0,65),(450,301,0,65),(450,305,235,255))
    capture("broad-live")
    page.mouse.up()
    expect_red((292,300,0,65),(450,301,0,65),(450,305,235,255))
    page.mouse.click(350,200)
    expect_red((358,200,0,65),(350,205,235,255))
    broad = export("broad")
    assert len(paths(broad)) == 3 and all(d.endswith("Z") for d in paths(broad)[1:])
    click("Undo")
    assert len(paths(export())) == 2
    click("Redo")
    reload()
    assert export() == broad
    load(export(title=EDITABLE))
    assert export() == broad
    click("Brushes, Ink","Blob")
    page.get_by_title(re.compile("^Tune")).click()
    page.set_viewport_size(dict(width=360,height=760))
    for label in ("Nib angle","Nib roundness","Minimum pressure width","Speed response","Done","Reset"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    nib_value("Nib angle",0.75)
    nib_value("Nib roundness",0.25)
    capture("broad-narrow")
    click("Done","Brushes, Blob")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    expect_red((350,200,0,65),(450,301,0,65))
    page.mouse.click(655,220)
    expect_red((660,225,0,65),(660,215,235,255))
    rotated_dot = export("nib-angle")
    click("Brushes, Blob","Mirror","Brushes, Blob")
    page.mouse.move(240,410)
    page.mouse.down()
    expect_red((245,415,0,65),(779,415,0,65),(789,415,235,255))
    page.mouse.up()
    mirrored_nib = export()
    assert len(paths(mirrored_nib)) == len(paths(rotated_dot))+2
    expect_red((245,415,0,65),(779,415,0,65),(789,415,235,255))
    click("Undo","Brushes, Blob","Flip X","Flip Y","Both")
    page.get_by_title(re.compile("^Tune")).click()
    click("Reset","Done","Brushes, Blob")
    page.mouse.click(750,220)
    expect_red((755,215,0,65))
    click("Undo")
    assert export() == rotated_dot
    print("Passed elliptical Blob tip preview, editable geometry, rotated contact, reset and replay")

    # Merge an adjacent fill in the same layer, preserving the entire silhouette.
    load(LEAF)
    click("Brushes, Ink","Blob","Merge")
    page.set_viewport_size(dict(width=360,height=700))
    expect(page.locator("canvas")).to_have_attribute("width","360")
    expect(button("Merge")).to_be_in_viewport()
    assert button("Merge").bounding_box()["width"] >= 44
    capture("blob-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    click("Brushes, Blob")
    drag(200,356,600,356)
    base_fill = export()
    assert len(paths(base_fill)) == 2
    page.mouse.move(400,236)
    page.mouse.down()
    page.mouse.move(400,476,steps=5)
    expect_red((400,430,0,65))
    page.keyboard.press("Escape")
    page.mouse.up()
    assert export() == base_fill
    drag(400,236,400,476)
    expect_red((220,356,0,65),(400,470,0,65),(380,310,230,255))
    union = export("blob-union")
    assert len(paths(union)) == 2 and paths(union)[-1].count("M") == 1, paths(union)
    capture("blob-union")
    page.mouse.click(300,370)
    expect_red((300,377,0,65))
    dab = export()
    assert len(paths(dab)) == 2 and dab != union
    click("Undo")
    assert export() == union
    click("Undo")
    assert export() == base_fill
    click("Redo","Redo")
    reload()
    assert export() == dab
    click("Undo")
    click("Brushes, Ink","Blob","Merge","Brushes, Blob")
    page.mouse.click(750,356)
    expect(button("Redo")).to_be_disabled()
    drag(240,240,240,446)
    separate = export()
    assert len(paths(separate)) == 4
    assert paths(separate)[1] == paths(union)[1]
    load(export(title=EDITABLE))
    assert export() == separate
    click("Brushes, Ink","Blob","Merge","Mirror","Brushes, Blob")
    drag(270,300,270,410)
    assert len(paths(export())) == 6
    print("Passed Blob cross and tap unions, cancel, branch, disjoint neighbor and Mirror")

    load(SVG+b'<rect fill="#202332" x="200" y="200" width="300" height="200"/></svg>')
    click("Brushes, Ink","Blob","Merge","Brushes, Blob")
    page.mouse.click(780,350)
    click("Undo")
    page.mouse.click(350,350)
    expect(button("Redo")).to_be_enabled()
    expect(button("Undo")).to_be_disabled()
    page.mouse.click(505,350)
    expect_red((512,350,0,65))
    assert len(paths(export())) == 1
    expect(button("Redo")).to_be_disabled()
    print("Passed contained Blob no-op and subsequent edge merge")

    # Seal a doorway, then join across the new counter.
    load(SVG+b'<path fill="#202332" d="M200 150H300V350H500V150H600V450H200Z"/></svg>')
    doorway = export()
    click("Brushes, Ink","Blob","Merge","Brushes, Blob")
    drag(250,280,550,280)
    roof = export("blob-door")
    assert [d.count("M") for d in paths(roof)] == [2], paths(roof)
    expect_red((400,280,30,34),(400,350,245,255),(400,430,30,34))
    drag(250,350,550,350)
    panes = export("blob-panes")
    assert [d.count("M") for d in paths(panes)] == [3], paths(panes)
    expect_red((400,350,30,34),(400,320,245,255),(400,385,245,255))
    capture("blob-panes")
    click("Undo")
    assert export() == roof
    page.mouse.click(240,300)
    expect(button("Redo")).to_be_enabled()
    click("Redo")
    reload()
    assert export() == panes
    click("Undo","Undo")
    assert export() == doorway
    click("Redo","Redo")
    load(export(title=EDITABLE))
    assert export() == panes
    click("Brushes, Ink","Blob","Merge","Brushes, Blob")
    page.mouse.click(400,320)
    assert [d.count("M") for d in paths(export())] == [3,1]
    click("Undo")
    assert export() == panes
    load(SVG+b'<path fill-rule="evenodd" fill="#202332" d="M200 150H600V450H200Z M395 295H405V305H395Z"/></svg>')
    click("Brushes, Ink","Blob","Merge","Brushes, Blob")
    page.mouse.click(400,356)
    assert [d.count("M") for d in paths(export("blob-sealed"))] == [1]
    expect_red((400,356,30,34))
    print("Passed Blob union with holes, separate paint in a void, covered hole and redo")

    # The Blob brush paints the nib area, including a tap and mirrored copies.
    load(LEAF)
    click("Brushes, Ink","Blob","Brushes, Blob")
    initial = export()
    def blob_pen(stop):
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            for (const [type,x,p] of [["pointerdown",300,.2],["pointermove",400,.45],
                                       ["pointermove",500,.8],[stop,600,1]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:54,
                    clientX:x,clientY:350,button:0,buttons:1,pressure:p}));
            }
        }""",stop)
    blob_pen("pointercancel")
    assert export() == initial
    blob_pen("pointerup")
    expect_red((310,357,236,255),(583,357,0,65))
    varied = export()
    assert "C" in paths(varied)[-1] and paths(varied)[-1].rstrip().endswith("Z")
    click("Undo")
    assert export() == initial
    page.mouse.click(350,200)
    click("Brushes, Blob","Mirror","Brushes, Blob")
    drag(100,360,385,360)
    expect_red((350,200,0,65),(220,369,0,65),(804,369,0,65))
    filled = export("blob")
    assert len(paths(filled)) == 4
    for path in ET.fromstring(filled).findall(".//{*}path")[1:]:
        assert path.get("fill") == "rgb(32,35,50)" and "C" in path.get("d")
    click("Undo")
    assert len(paths(export())) == 2
    click("Redo")
    reload()
    assert export() == filled
    load(export(title=EDITABLE))
    assert export() == filled
    click("Edit")
    page.mouse.click(350,200)
    expect(button("Path")).to_be_visible()
    capture("blob")
    click("Edit","Brushes, Ink","Blob","Brushes, Blob")
    page.mouse.move(300,300)
    page.mouse.down()
    for x,y in ((700,300),(700,505),(300,505),(300,300)):
        page.mouse.move(x,y,steps=3)
    page.mouse.up()
    loop = export("blob-loop")
    stroke = ET.fromstring(loop).findall(".//{*}path")[-1]
    assert paths(loop)[:-1] == paths(filled)
    assert stroke.get("fill") == "rgb(32,35,50)" and stroke.get("d").count("M") == 2
    expect_red((500,300,30,34),(500,400,255,255),(700,400,30,34))
    reload()
    assert export() == loop
    click("Undo")
    assert export() == filled
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == loop
    click("Brushes, Ink","Blob","Merge","Brushes, Blob")
    drag(500,250,500,560)
    bridged = export("blob-bridge")
    assert len(paths(bridged)) == len(paths(loop)) and paths(bridged)[-1].count("M") == 3
    expect_red((500,400,30,34),(425,400,255,255),(575,400,255,255))
    capture("blob-bridge")
    click("Undo")
    assert export() == loop
    # Tangent end caps cannot safely define a boundary. Keep the centerline.
    page.evaluate("""() => {
        const canvas = document.querySelector('canvas');
        const points = [[490,400],[590,400],[590,500],[390,500],[390,300],[476.8,382.4]];
        points.forEach(([x,y],i) => {
            const type = i===0 ? 'pointerdown' : i===5 ? 'pointerup' : 'pointermove';
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:'pen',pointerId:82,
                clientX:x,clientY:y,pressure:1,button:0,buttons:1}));
        });
    }""")
    expect(page.get_by_text("Kept freehand ink",exact=True)).to_be_visible()
    pinched = export()
    assert paths(pinched)[:-1] == paths(loop)
    assert ET.fromstring(pinched).findall(".//{*}path")[-1].get("fill") == "none"
    click("Undo")
    assert export() == loop
    # A stroke beyond the outline budget still keeps the original ink.
    page.evaluate("""() => {
        const canvas = document.querySelector('canvas');
        for (let i=0;i<=310;i++) {
            const type = i===0 ? 'pointerdown' : i===310 ? 'pointerup' : 'pointermove';
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:'pen',pointerId:81,
                clientX:120+2*i,clientY:162+(i%2)*3,pressure:1,button:0,buttons:1}));
        }
    }""")
    expect(page.get_by_text("Kept freehand ink",exact=True)).to_be_visible()
    backup = export()
    assert paths(backup)[:-1] == paths(loop)
    assert ET.fromstring(backup).findall(".//{*}path")[-1].get("fill") == "none"
    reload()
    assert export() == backup
    load(LEAF)
    click("Layers, layer 1","Draw behind","Layers, layer 1","Brushes, Ink","Blob","Mirror","Brushes, Blob")
    page.mouse.move(200,260)
    page.mouse.down()
    for x,y in ((400,260),(400,410),(200,410),(200,260)):
        page.mouse.move(x,y,steps=3)
    page.mouse.up()
    reflected = export()
    assert [d.count("M") for d in paths(reflected)] == [2,2,1]
    expect_red((300,260,30,34),(724,260,30,34),(300,330,255,255),(724,330,255,255))
    reload()
    assert export() == reflected
    click("Undo")
    assert export() == initial
    print("Passed Blob pressure, cancel, mirror, loop, bridge and oversize fallback")

    # At phone width every tool must have its own hit target.
    page.set_viewport_size(dict(width=370,height=800))
    click("Brushes, Ink")
    for title in ("Ink","Sketch","Taper","Angle","Fill","Pen","Shape","Tilt","Pencil","Blob"):
        expect(button(title)).to_be_in_viewport()
        button(title).click(trial=True)
        assert button(title).bounding_box()["width"] >= 44
    capture("compact-brush")
    click("Blob","Ink","Brushes, Ink")
    drag(85,400,295,400)
    click("Edit")
    page.mouse.click(85,400)
    click("Width","Grow","Copy width")
    click("Width","Reverse")
    for title in ("Copy width","Recall","Reverse","Apply","Cancel"):
        expect(button(title)).to_be_in_viewport()
        button(title).click(trial=True)
    capture("compact-width")
    click("Cancel","Width")
    for title in ("Trim","Warp","Simplify"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    click("Simplify")
    expect(button("Apply")).to_be_enabled()
    click("Brush")
    page.mouse.click(127,400)
    expect(button("Apply")).to_be_enabled()
    for title in ("Clear","All","Apply","Cancel","Original"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    capture("simplify-ink-compact")
    click("Cancel","Width","Local")
    page.mouse.click(169,400)
    drag(169,440,169,460)
    expect(button("Apply")).to_be_enabled()
    capture("grips-compact")
    click("Cancel","Width","Trim")
    for title in ("Point A","Point B","Start","End","Erase","Keep","Apply","Cancel"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    page.mouse.click(132,400)
    page.mouse.click(201,400)
    expect(button("Apply")).to_be_enabled()
    capture("compact-trim")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed compact brush and borrowed width targets")

    # Underpainting must stay behind the orange block throughout the gesture.
    load(PAIR)
    original = export()
    click("Layers, layer 1","Draw behind","Layers, layer 1")
    def behind_pen(stop):
        page.evaluate("""stop => {
            const canvas = document.querySelector("canvas");
            for (const [type,x] of [["pointerdown",250],["pointermove",420],[stop,810]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:57,
                    clientX:x,clientY:296,button:0,buttons:1,pressure:1}));
            }
        }""",stop)
    behind_pen("pointercancel")
    assert export() == original
    page.mouse.move(210,296)
    page.mouse.down()
    page.mouse.move(810,296,steps=6)
    expect_red((430,296,232,237),(702,296,29,35))
    capture("behind-live")
    page.mouse.up()
    behind = export("behind")
    assert paths(behind)[1:] == paths(original)
    expect_red((430,296,232,237),(702,296,29,35))
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == behind
    click("Undo","Layers, layer 1","Draw behind","Adjust opacity")
    slider("Layer opacity",0.5)
    click("Apply","Layers, layer 1","Brushes, Ink","Pencil","Mirror","Brushes, Pencil")
    page.mouse.move(105,296)
    page.mouse.down()
    page.mouse.move(490,296,steps=7)
    expect_red((430,296,240,249),(850,296,130,150))
    capture("behind-opacity")
    page.mouse.up()
    layered = export()
    assert len(paths(layered)) == 4 and paths(layered)[2:] == paths(original)
    expect_red((430,296,240,249),(850,296,130,150))
    click("Undo")
    assert paths(export()) == paths(original)
    click("Redo")
    reload()
    assert export() == layered
    load(export(title=EDITABLE))
    assert export() == layered
    drag(210,296,810,296)
    expect_red((430,296,130,150))
    assert paths(export())[:-1] == paths(layered)
    print("Passed Draw behind, live overlap, cancel, opacity, mirror, normal mode and replay")

    # Cut several lines twice. Cancellation must also discard the staged trail.
    load(LEAF)
    for y in (280,360):
        drag(120,y,880,y)
    whole = export()
    click("Eraser","Cut ink")
    page.mouse.move(320,170)
    page.mouse.down()
    page.mouse.move(320,420)
    expect_red((320,280,75,130))
    capture("cut-preview")
    page.keyboard.press("Escape")
    page.mouse.up()
    expect_red((320,280,0,60))
    assert export() == whole
    page.mouse.move(320,170)
    page.mouse.down()
    page.mouse.move(320,420)
    page.mouse.move(600,420)
    page.mouse.move(600,205)
    page.mouse.up()
    expect_red(*[(x,y,250,255) for y in (280,360) for x in (320,600)],
               *[(x,y,0,60) for y in (280,360) for x in (306,333,580,622)])
    split_ink = export("cut-ink")
    assert len(paths(split_ink)) == 7 and paths(split_ink)[0] == paths(whole)[0]
    click("Undo")
    assert export() == whole
    click("Redo")
    reload()
    assert export() == split_ink
    click("Undo")
    assert export() == whole
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == split_ink
    click("Eraser","Cut ink")
    drag(167,120,167,250)  # leave the filled path alone
    assert export() == split_ink
    page.set_viewport_size(dict(width=360,height=760))
    expect(page.locator("canvas")).to_have_attribute("width","360")
    for label in ("Whole","Cut ink","Eraser diameter"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    capture("cut-compact")
    click("Whole")
    page.set_viewport_size(dict(width=1024,height=768))
    expect(page.locator("canvas")).to_have_attribute("width","1024")
    page.mouse.click(410,280)
    expect_red((410,280,250,255),(410,360,0,60))
    assert len(paths(export())) == 6
    click("Undo")
    assert export() == split_ink
    print("Passed pressure eraser, multiple cuts, cancel, undo, replay, compact controls and whole mode")

    # Trim a stroke in reverse tap order with another mark painted above.
    load(LEAF)
    drag(120,280,880,280)
    drag(725,180,725,455)
    whole = export()
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Trim")
    page.mouse.click(600,280)
    page.mouse.click(450,350)
    expect(button("Apply")).to_be_disabled()
    page.mouse.click(320,280)
    expect_red((500,280,236,255),(230,280,0,60),(690,280,0,60))
    capture("trim")
    click("Keep span")
    expect_red((500,280,0,60),(230,280,236,255),(690,280,236,255))
    click("Point A","End","Point B","Start")
    expect(button("Apply")).to_be_disabled()
    click("Cancel")
    assert export() == whole
    click("Width","Trim")
    page.mouse.click(320,280)
    page.mouse.click(600,280)
    click("Apply")
    cut = export("trimmed")
    assert len(paths(cut)) == len(paths(whole))+1 and paths(cut)[-1] == paths(whole)[-1]
    click("Undo")
    assert export() == whole
    click("Redo")
    reload()
    assert export() == cut
    load(export(title=EDITABLE))
    assert export() == cut
    click("Edit")
    page.mouse.click(600,280)
    click("Width","Trim","Start","Keep span")
    page.mouse.click(701,280)
    click("Apply")
    cropped = export()
    assert len(paths(cropped)) == len(paths(cut)) and cropped != cut
    reload()
    assert export() == cropped
    print("Passed Trim, Keep span, reverse taps, depth, cancel, history and recovery")

    # Collapse redundant samples and keep a useful control for Both tips.
    load(LEAF)
    page.mouse.move(120,280)
    page.mouse.down()
    page.mouse.move(880,280,steps=64)
    page.mouse.up()
    raw = export()
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Simplify")
    expect(page.get_by_text("65 → 3 samples",exact=True)).to_be_visible()
    click("Brush")
    expect(button("Apply")).to_be_disabled()
    page.mouse.move(215,280)
    page.mouse.down()
    page.mouse.move(310,280)
    expect_guide(200,272,120,16,40)
    capture("brush-ink")
    page.mouse.up()
    expect(button("Apply")).to_be_enabled()
    click("Clear")
    expect(button("Apply")).to_be_disabled()
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,x] of [["pointerdown",405],["pointermove",595],["pointercancel",595]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:43,
                clientX:x,clientY:280,button:0,buttons:1,pressure:.5}));
        }
    }""")
    expect(button("Apply")).to_be_disabled()
    drag(215,280,310,280)
    page.mouse.click(785,280)
    expect(page.get_by_text("65 → 47 samples",exact=True)).to_be_visible()
    click("Original","Preview","Apply")
    partial = export("local-ink")
    # WebKit rounds some pointer positions to whole pixels.
    source_x = numbers(paths(raw)[1])[::2]
    assert numbers(paths(partial)[1])[::2] == source_x[:6]+source_x[19:54]+source_x[59:]
    reload()
    assert export() == partial
    click("Undo")
    assert export() == raw
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Simplify","Brush","All")
    expect(page.get_by_text("65 → 3 samples",exact=True)).to_be_visible()
    click("Fine · ¼ pt","Original")
    expect(button("Apply")).to_be_disabled()
    click("Preview","Bold · 3 pt","Cancel")
    assert export() == raw
    click("Width","Simplify","Apply")
    sparse = export("reduce-ink")
    assert len(paths(sparse)) == 2 and len(sparse) < len(raw)
    check_close(numbers(paths(sparse)[1]),[120,224,500,224,880,224])
    assert len(numbers(paths(raw)[1])) == 130
    assert paths(sparse)[0] == paths(raw)[0]
    click("Undo")
    assert export() == raw
    click("Redo")
    reload()
    assert export() == sparse
    load(export(title=EDITABLE))
    assert export() == sparse
    click("Edit")
    page.mouse.click(120,280)
    click("Width")
    expect(button("Simplify")).to_be_disabled()
    click("Both tips","Apply")
    assert export() != sparse
    click("Undo")
    assert export() == sparse
    print("Passed pressure Simplify, exact endpoints, Both tips, history and reopen")

    # Measure the strongest actual pen contact, ignoring release pressure.
    def sculpt(y, peak):
        page.evaluate("""([start, peak]) => {
            const canvas = document.querySelector("canvas");
            for (const [type,dy,pressure] of [["pointerdown",0,.1],["pointermove",60,peak],
                    ["pointermove",100,.15],["pointerup",100,0]]) {
                canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:44,
                    clientX:424,clientY:start+dy,button:0,buttons:type==="pointerup"?0:1,pressure}));
            }
        }""",[y,peak])

    load(SVG+b'<rect fill="#125e98" x="150" y="200" width="600" height="250"/></svg>')
    click("Edit")
    page.mouse.click(150,256)
    click("Path","Redraw","Warp")
    sculpt(256,.65)
    expect_red((440,330,245,255))
    click("Pressure")
    expect_red((440,330,0,64),(440,305,245,255))
    sculpt(256,.25)
    expect_red((440,305,0,64),(440,270,245,255))
    drag(424,256,424,356)
    expect_red((440,330,245,255))
    click("Cancel","Done")
    print("Passed Warp pen peak, lighter repeat and mouse fallback")

    # Bend freehand ink, then use Width without expanding the outline.
    load(LEAF)
    page.mouse.move(120,280)
    page.mouse.down()
    page.mouse.move(880,280)
    page.mouse.up()
    whole = export()
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Warp","Pressure")
    sculpt(280,.5)
    expect_red((430,329,0,65),(430,380,245,255))
    click("Pressure")
    expect_red((430,329,245,255),(430,379,0,65))
    drag(424,280,424,355)
    expect_red((430,280,245,255),(430,354,0,65),(720,280,0,65))
    capture("warp-ink")
    click("Original")
    expect_red((430,280,0,65),(430,354,245,255))
    click("Preview","Twirl")
    # The vertical Push drag has no horizontal component for Twirl.
    expect(button("Twirl")).to_have_attribute("aria-pressed","true")
    expect(button("Apply")).to_be_disabled()
    drag(424,280,484,280)
    expect(button("Apply")).to_be_enabled()
    click("Cancel")
    assert export() == whole
    click("Width","Warp")
    drag(424,280,424,355)
    click("Apply")
    shaped = export("warp-ink")
    assert paths(shaped)[0] == paths(whole)[0] and len(paths(shaped)) == 2
    reload()
    assert export() == shaped
    click("Undo")
    assert export() == whole
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == shaped
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Both tips")
    expect(button("Warp")).to_be_disabled()
    click("Apply")
    assert export() != shaped
    click("Undo")
    assert export() == shaped
    page.mouse.click(120,280)
    click("Width","Trim")
    page.mouse.click(424,355)
    page.mouse.click(570,280)
    expect(button("Apply")).to_be_enabled()
    click("Cancel")
    assert export() == shaped
    print("Passed pressure Warp, sparse sweep, comparison, Width, Trim, undo and recovery")

    # Fit a path to four corners. Its closing diagonal distinguishes the maps.
    load(SVG+b'<path fill="#125e98" d="M100 100H400V400Z"/></svg>')
    sign = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Redraw","Distort")
    expect(button("Apply")).to_be_disabled()
    expect(button("Perspective")).to_have_attribute("aria-pressed","true")
    expect_guide(90,446,20,20,35)
    drag(101,455,451,455)
    expect(page.get_by_text("Uncross the corners",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_disabled()
    click("Reset")
    expect(button("Reset")).to_be_disabled()
    drag(101,455,151,455)
    drag(400,456,350,456)
    expect(button("Apply")).to_be_enabled()
    expect_red((246,306,0,64))
    capture("distort-perspective")
    click("Original")
    expect(button("Apply")).to_be_disabled()
    expect_red((240,306,245,255))
    click("Preview","Envelope")
    expect_red((240,306,245,255))
    capture("distort-envelope")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    expect(button("Envelope")).to_have_attribute("aria-pressed","true")
    for label in ["Perspective","Envelope","Reset","Cancel","Back","Original","Apply"]:
        control = button(label)
        expect(control).to_be_in_viewport()
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    # Pull a grip into the margin, find it again and put it back.
    drag(125,237,125,145)
    expect_guide(115,135,20,20,35)
    drag(125,145,125,237)
    expect_guide(115,135,20,20,0)
    capture("distort-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Perspective")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,x] of [["pointerdown",350],["pointermove",230],["pointercancel",230]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:42,
                clientX:x,clientY:456,button:0,buttons:1,pressure:.5}));
        }
    }""")
    click("Apply","Done")
    projected = export("distort-perspective")
    check_close(numbers(paths(projected)[0]),[100,100,400,100,350,400])
    reload()
    assert export() == projected
    click("Undo")
    assert export() == sign
    click("Redo")
    assert export() == projected
    click("Undo","Edit")
    page.mouse.click(100,156)
    click("Path","Redraw","Distort","Envelope")
    drag(100,456,150,456)
    drag(400,456,350,456)
    click("Apply","Done")
    draped = export("distort-envelope")
    assert paths(draped)[0].count("C") == 1
    reload()
    assert export() == draped
    click("Undo")
    assert export() == sign

    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M100 100H400V400H100Z M180 180H320V320H180Z"/></svg>')
    original_ring = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Distort")
    drag(400,456,350,456)
    click("Back")
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    assert export() == original_ring
    click("Path","Distort")
    drag(400,456,350,456)
    expect_red((230,306,245,255),(145,306,0,64))
    click("Apply","Done")
    window = export("distort-ring")
    assert window != original_ring and paths(window)[0].count("M") == 2
    reload()
    assert export() == window
    click("Undo")
    assert export() == original_ring
    print("Passed four-corner Perspective, Envelope, crossing, pen cancellation, narrow layout and hole recovery")

    # Decorate a straight path underneath an opaque foreground rectangle.
    load(SVG+b'<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M120 200H840"/><rect x="400" y="175" width="40" height="50" fill="#eb7740"/></svg>')
    plain_edge = export()
    click("Edit")
    page.mouse.click(120,256)
    click("Path","Redraw","Edges")
    expect_red((180,244,0,64),(180,256,245,255),(420,244,220,244))
    expect(button(FILES)).to_be_disabled()
    expect(button("Even")).to_have_count(0)
    capture("edge-zigzag")
    click("Original")
    expect(button("Apply")).to_be_disabled()
    expect_red((180,244,245,255),(180,256,0,64))
    click("Preview","Flip")
    expect_red((180,268,0,64))
    click("Smooth","Roughen","Shuffle")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    expect(button("Flip")).to_have_attribute("aria-pressed","true")
    for label in ["Roughen","Smooth","Flip","Shuffle","Edge size","Cycles per segment","Apply","Back"]:
        control = button(label)
        expect(control).to_be_in_viewport()
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    slider("Edge size",0.20)
    slider("Cycles per segment",0.15)
    expect(button("Apply")).to_be_enabled()
    capture("edge-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    expect(button("Shuffle")).to_be_enabled()
    click("Back")
    expect(button("Apply")).to_be_disabled()
    click("Edges","Cancel","Done")
    assert export() == plain_edge
    click("Path","Redraw","Edges","Apply","Done")
    zigzag = export("edge-zigzag")
    check_close(numbers(paths(zigzag)[0]),[120,200,180,188,300,212,420,188,540,212,660,188,780,212,840,200])
    reload()
    assert export() == zigzag
    click("Undo")
    assert export() == plain_edge
    click("Edit")
    page.mouse.click(120,256)
    click("Path","Redraw","Edges","Smooth","Apply","Done")
    wave = export("edge-wave")
    assert paths(wave)[0].count("C") == 7
    click("Undo")
    assert export() == plain_edge
    click("Redo")
    assert export() == wave

    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M100 100H650V450H100Z M240 150H510V400H240Z"/></svg>')
    ring = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Warp","Edges","Roughen","Smooth","Shuffle")
    expect_red((360,316,245,255),(180,316,0,64))
    capture("edge-rough")
    click("Apply","Done")
    rough = export("edge-rough")
    loops = paths(rough)[0].split("M")[1:]
    assert len(loops) == 2 and all(p.count("C") == 28 for p in loops)
    reload()
    assert export() == rough
    click("Undo")
    assert export() == ring

    load(OUTLINE)
    stroke_source = export()
    click("Edit")
    page.mouse.click(140,356)
    click("Path","Redraw","Edges","Smooth","Apply","Done")
    scallop = export()
    assert paths(scallop)[0].count("C") == 21
    reload()
    assert export() == scallop
    click("Undo")
    assert export() == stroke_source

    # One cycle would require 4,099 nodes. A refused preview cannot be saved.
    dense_line = " ".join(f"L{120+i/2} {200+i%2}" for i in range(1,1367))
    load(SVG+b'<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M120 200 '+dense_line.encode()+b'"/></svg>')
    dense_source = export()
    click("Edit")
    page.mouse.click(120,256)
    click("Path","Redraw","Edges")
    expect(page.get_by_text("Simplify the path first",exact=True)).to_be_visible()
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    assert export() == dense_source
    print("Passed Zig Zag, wave, compact controls, Roughen, comparison, paint order, undo and recovery")

    # On a cubic with x = 120 + 720t³, parameter spacing bunches the
    # first peak near the start. Equal travel places it 60 units in.
    load(SVG+b'<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M120 200C120 200 120 200 840 200"/></svg>')
    slow_edge = export()
    click("Edit")
    page.mouse.click(120,256)
    click("Path","Redraw","Edges")
    expect(button("Even")).to_have_attribute("aria-pressed","false")
    click("Even","Roughen","Shuffle")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    for label in ["Even","Smooth","Flip","Shuffle","Edge size","Cycles per segment"]:
        control = button(label)
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    expect(button("Even")).to_have_attribute("aria-pressed","true")
    capture("edge-even-compact")
    click("Bloat")
    expect(button("Even")).to_have_count(0)
    click("Zig Zag")
    expect(button("Even")).to_have_attribute("aria-pressed","true")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Original","Preview")
    capture("edge-even")
    click("Apply","Done")
    spaced = export("edge-even")
    knots = numbers(paths(spaced)[0])
    check_close(knots[6::6],[180,300,420,540,660,780,840])
    check_close(knots[7::6],[188,212,188,212,188,212,200])
    reload()
    assert export() == spaced
    click("Undo")
    assert export() == slow_edge
    click("Redo")
    assert export() == spaced
    print("Passed even cubic edge spacing, compact mode changes, undo and recovery")

    # Positive amounts pull corners toward the center and bow the sides out.
    load(SVG+b'<rect fill="#125e98" x="150" y="200" width="600" height="250"/></svg>')
    box = export()
    click("Edit")
    page.mouse.click(150,256)
    click("Path","Redraw","Edges","Bloat")
    expect(button("Reset")).to_be_disabled()
    nib_value("Edge amount",1)
    expect(button("+1%")).to_be_disabled()
    click("Reset")
    expect(page.get_by_text("30%",exact=True)).to_be_visible()
    nib_value("Edge amount",0)
    expect(button("−1%")).to_be_disabled()
    nib_value("Edge amount",48/99)
    click("+1%")
    expect(page.get_by_text("50%",exact=True)).to_be_visible()
    expect_red((450,241,0,64),(170,266,245,255))
    click("Original")
    expect_red((450,241,245,255),(170,266,0,64))
    expect(button("Apply")).to_be_disabled()
    click("Preview","Pucker","−1%","Roughen","Bloat")
    expect(page.get_by_text("49%",exact=True)).to_be_visible()
    click("+1%")
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    expect(button("Bloat")).to_have_attribute("aria-pressed","true")
    for label in ["Zig Zag","Roughen","Pucker","Bloat","Edge amount","−1%","Reset","+1%","Apply","Back"]:
        control = button(label)
        expect(control).to_be_in_viewport()
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    capture("edge-bloat-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Apply","Done")
    bloom = export("edge-bloat")
    assert paths(bloom)[0].count("C") == 4
    check_close(numbers(paths(bloom)[0])[:8],[300,262.5,300,137.5,600,137.5,600,262.5])
    reload()
    assert export() == bloom
    click("Undo")
    assert export() == box
    click("Redo")
    assert export() == bloom

    # Outer and inner loops share one center even when the hole is off center.
    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M100 100H650V450H100Z M240 150H470V400H240Z"/></svg>')
    original_ring = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Warp","Edges","Pucker")
    nib_value("Edge amount",19/99)
    expect_red((360,316,245,255),(180,316,0,64))
    capture("edge-pucker")
    click("Apply","Done")
    puckered = export("edge-pucker")
    contours = paths(puckered)[0].split("M")[1:]
    assert len(contours) == 2 and all(p.count("C") == 4 for p in contours)
    check_close(numbers(contours[0])[:4],[45,65,301+2/3,135])
    check_close(numbers(contours[1])[:2],[213,125])
    reload()
    assert export() == puckered
    click("Undo")
    assert export() == original_ring
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == puckered
    print("Passed Pucker and Bloat, compound paths, compact amount, preview, undo and recovery")

    # Rotate most strongly near the geometric center. The source at
    # half the radius turns through 90° * (1 - 1/4)^3.
    load(SVG+b'<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M120 200H840"/></svg>')
    straight = export()
    click("Edit")
    page.mouse.click(120,256)
    click("Path","Redraw","Edges","Twist")
    expect(button("Reset")).to_be_disabled()
    theta = math.pi/2*(3/4)**3
    tx,ty = round(480+180*math.cos(theta)), round(180*math.sin(theta))
    expect_red((tx,256+ty,0,64),(tx,256-ty,245,255))
    capture("twist-preview")
    click("Original")
    expect(button("Apply")).to_be_disabled()
    expect_red((tx,256,0,64),(tx,256+ty,245,255))
    click("Preview","Flip")
    expect_red((tx,256-ty,0,64),(tx,256+ty,245,255))
    nib_value("Twist angle",1)
    nib_value("Twist reach",1)
    expect(page.get_by_text("Turn -180°",exact=True)).to_be_visible()
    expect(page.get_by_text("Reach 200%",exact=True)).to_be_visible()
    page.set_viewport_size(dict(width=320,height=620))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    for label in ["Twist","Twist angle","Twist reach","Flip","Reset","Apply","Back"]:
        control = button(label)
        control.click(trial=True)
        assert min(control.bounding_box()[k] for k in ("width","height")) >= 44
    capture("twist-compact")
    click("Pucker","Twist")
    expect(button("Flip")).to_have_attribute("aria-pressed","true")
    click("Reset")
    expect(button("Flip")).to_have_attribute("aria-pressed","false")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    expect_red((tx,256+ty,0,64))
    click("Apply","Done")
    twisted = export("twist")
    assert len(paths(twisted)) == 1 and paths(twisted)[0].count("C") >= 4
    reload()
    assert export() == twisted
    click("Undo")
    assert export() == straight
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == twisted
    print("Passed Twist on a line, angle, reach, reversal, compact controls, undo and editable reload")

    # Warp a long edge without moving the corner nodes.
    load(SVG+b'<rect fill="#125e98" x="150" y="200" width="600" height="250"/></svg>')
    straight = export()
    click("Edit")
    page.mouse.click(150,256)
    click("Path","Redraw","Warp")
    drag(450,390,450,440)
    expect(button("Apply")).to_be_disabled()
    drag(450,256,450,356)
    expect(button("Apply")).to_be_enabled()
    expect_red((466,300,245,255),(575,300,0,64))
    capture("warp")
    click("Original")
    expect_red((466,300,0,64))
    expect(button("Apply")).to_be_disabled()
    click("Preview")
    slider("Warp strength",0.25)
    expect_red((466,300,0,64))
    slider("Warp radius",0.9)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Draw","Warp")
    drag(158,306,158,365)
    expect(button("Apply")).to_be_enabled()
    expect(button("Pressure")).to_be_in_viewport()
    button("Pressure").click(trial=True)
    capture("warp-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Redraw","Warp")
    drag(450,256,450,356)
    click("Cancel","Done")
    assert export() == straight
    click("Path","Redraw","Warp")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,y] of [["pointerdown",256],["pointermove",356],["pointercancel",356]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:42,
                clientX:450,clientY:y,button:0,buttons:1,pressure:.5}));
        }
    }""")
    expect(button("Apply")).to_be_disabled()
    drag(450,256,450,356)
    click("Apply","Done")
    bent = export("warp")
    assert "C" in paths(bent)[0]
    reload()
    assert export() == bent
    click("Undo")
    assert export() == straight
    click("Redo")
    assert export() == bent
    load(export(title=EDITABLE))
    assert export() == bent
    print("Passed Warp, original comparison, strength, cancel, undo, recovery and editable save")

    # Sculpt the same edge by scaling or rotating points about the pen.
    load(SVG+b'<rect fill="#125e98" x="150" y="200" width="600" height="250"/></svg>')
    unswept = export()
    click("Edit")
    page.mouse.click(150,256)
    click("Path","Redraw","Warp","Pinch")
    drag(450,230,546,230)
    expect_red((458,252,0,64))
    click("Swell")
    expect_red((458,264,245,255))
    capture("swell")
    click("Twirl")
    expect(button("Apply")).to_be_enabled()
    capture("twirl")
    click("Original")
    expect_red((458,252,245,255),(458,264,0,64))
    click("Preview","Apply","Done")
    twist = export("twirl")
    reload()
    assert export() == twist
    click("Undo")
    assert export() == unswept
    click("Edit")
    page.mouse.click(150,256)
    click("Path","Redraw","Warp","Twirl")
    drag(450,230,450,330)
    expect(button("Apply")).to_be_disabled()
    drag(450,230,354,230)
    click("Apply","Done")
    assert export() != twist
    click("Undo")
    assert export() == unswept
    print("Passed Pinch, Swell, two-way Twirl, recovery and undo")

    # Warp adjacent contours together while preserving a detached island.
    load(SVG + b'<path fill="#125e98" fill-rule="evenodd" '
         b'd="M100 100H650V450H100Z M240 150H510V400H240Z M740 130H810V200H740Z"/></svg>')
    letters = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Warp")
    expect(button("Redraw")).to_have_count(0)
    drag(375,181,375,241)
    expect_red((365,172,245,255),(365,224,0,64),(775,216,0,64))
    click("Original")
    expect_red((365,172,0,64),(365,224,245,255))
    click("Cancel","Done")
    assert export() == letters
    page.mouse.click(100,156)
    click("Path","Warp")
    drag(375,181,375,241)
    click("Apply","Done")
    sculpt = export("warp-compound")
    loops = paths(sculpt)[0].split("M")[1:]
    assert len(loops)==3 and all("C" in part for part in loops[:2])
    assert loops[2] == paths(letters)[0].split("M")[-1]
    reload()
    assert export() == sculpt
    click("Undo")
    assert export() == letters
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == sculpt
    print("Passed Warp across two contours, island preservation, undo and recovery")

    # Give each local SVG instance its own paint, transform and edit history.
    load(SVG+b'<defs><rect id="tile" transform="translate(20 10)" width="120" height="90"/></defs>'
         b'<use href="#tile" fill="#125e98" x="100" y="120"/>'
         b'<g xmlns:link="http://www.w3.org/1999/xlink" fill="#eb7740" transform="translate(400 100)">'
         b'<use link:href="#tile" x="40" y="15" transform="scale(2)"/></g></svg>')
    expect_red((140,200,0,64),(550,250,210,245))
    tiles = export()
    a, b = paths(tiles)
    check_close(numbers(a)[:2],[120,130])
    check_close(numbers(b)[:2],[520,150])
    load(export(title=EDITABLE))
    assert export() == tiles
    click("Edit")
    page.mouse.click(520,206)
    drag(520,206,550,225)
    edited = export()
    assert paths(edited)[0] == a and paths(edited)[1] != b
    reload()
    assert export() == edited
    click("Undo")
    assert export() == tiles
    print("Passed SVG reuse, instance inheritance, independent editing, reopen and undo")

    # Reposition a multi-path motif with local and inherited colors.
    load(SVG+b'<defs><g id="badge" transform="translate(20 10)"><rect width="120" height="90"/>'
         b'<g transform="translate(20 20)"><path d="M0 0H80V50H0Z" fill="white"/></g></g></defs>'
         b'<use href="#badge" fill="#125e98" x="100" y="120"/>'
         b'<use href="#badge" fill="#eb7740" x="500" y="120"/></svg>')
    expect_red((130,210,0,64),(155,230,250,255),(530,210,210,245),(555,230,250,255))
    badges = export()
    assert len(paths(badges)) == 4
    load(export(title=EDITABLE))
    assert export() == badges
    click("Edit")
    page.mouse.click(540,206)
    drag(540,206,560,225)
    assert paths(export())[:3] == paths(badges)[:3] and paths(export())[3] != paths(badges)[3]
    reload()
    click("Undo")
    assert export() == badges
    print("Passed SVG group instances, nested paint and independent child editing")

    # Import signed SVG dash offsets as an editable compound.
    source = (SVG+b'<g fill="none" transform="translate(10 10)" stroke="#125e98" stroke-width="8" '
              b'stroke-linejoin="round" stroke-linecap="round" stroke-dasharray="24,16">'
              b'<path style="stroke-dashoffset:-8" d="M190 190H700"/></g></svg>')
    load(source)
    expect_red((200,256,236,255),(220,256,0,64),(240,256,236,255),(260,256,0,64))
    expanded = export("import-dashes")
    assert paths(expanded)[0].count("M") == 13 and len(paths(expanded)) == 1
    load(export(title=EDITABLE))
    assert export() == expanded
    click("Edit")
    page.mouse.click(220,256)
    click("Path","Break apart")
    assert len(paths(export())) == 13
    reload()
    assert len(paths(export())) == 13
    click("Undo")
    assert export() == expanded
    print("Passed signed SVG dash offset, round caps, editable reopen, break apart and recovery")

    # Fit a dashed outline to a loop and expand a stroke in place.
    def dash_art(d):
        return (SVG+b'<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="round" '
                b'stroke-linejoin="round" d="'+d+b'"/></svg>')

    load(dash_art(b"M200 200H710"))
    original = export()
    click("Edit")
    page.mouse.click(200,256)
    click("Path","Dash")
    expect_red((212,256,0,64),(232,256,236,255))
    click("Original")
    expect_red((232,256,0,64))
    expect(button("Expand")).to_be_disabled()
    click("Preview")
    slider("Dash phase",0.5)
    expect_red((212,256,236,255),(232,256,0,64))
    click("Dots","Fit")
    expect(button("Dash length")).to_be_disabled()
    expect(button("Dash phase")).to_be_hidden()
    expect_red((200,256,0,64),(710,256,0,64))
    click("Cancel")
    assert export() == original
    click("Dash","Expand")
    dashed = export("dashes")
    assert paths(dashed)[0].count("M") == 13 and len(paths(dashed)) == 1
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == dashed
    load(export(title=EDITABLE))
    assert export() == dashed
    click("Edit")
    page.mouse.click(212,256)
    click("Path","Break apart")
    assert len(paths(export())) == 13
    click("Undo")
    assert export() == dashed

    load(dash_art(b"M200 200H600V360H200Z"))
    click("Edit")
    page.mouse.click(200,256)
    click("Path","Dash","Fit")
    expect_red((200,256,0,64),(220,256,236,255),(600,416,0,64))
    capture("dashes-fit")
    click("Expand")
    frame = export("dash-frame")
    assert paths(frame)[0].count("M") == 28
    click("Undo")
    page.mouse.click(200,256)
    click("Path","Dash")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    # Resizing cancels the uncommitted contour preview and keeps the node.
    click("Dash")
    slider("Dash phase",0.25)
    click("Dots","Fit")
    expect(button("Dash phase")).to_be_hidden()
    expect(button("Fit")).to_have_attribute("aria-pressed","true")
    expect(page.get_by_text("Fit to corners",exact=True)).to_be_visible()
    capture("dashes-compact")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Dash","Dots","Fit","Expand")
    assert paths(export("dots-frame"))[0].count("M") == 70
    print("Passed dash preview, phase, outline expansion, fitted corners, dots, break apart and recovery")

    # Dash lengths are measured on the centerline, before adding caps.
    for cap in ("Butt","Square"):
        load(dash_art(b"M200 200H710"))
        before = export()
        click("Edit")
        page.mouse.click(200,256)
        click("Path","Dash",cap,"Miter")
        if cap == "Butt":
            expect_red([197,253,245,255],[222,253,16,20])
        else:
            expect_red([197,253,16,20],[222,253,16,20])
        click("Expand")
        ends = export("dash-"+cap.lower())
        assert paths(ends)[0].count("M") == 13 and "C" not in paths(ends)[0]
        click("Undo")
        assert export() == before
        click("Redo")
        reload()
        assert export() == ends
    load(dash_art(b"M200 200H600V360H200Z"))
    click("Edit")
    page.mouse.click(200,256)
    click("Path","Dash","Fit","Butt","Miter","Expand")
    squared = export("dash-corners")
    assert paths(squared)[0].count("M") == 28
    click("Undo")
    page.mouse.click(200,256)
    click("Path","Dash","Butt","Dots")
    expect(button("Butt")).to_be_disabled()
    click("Square","Fit","Expand")
    assert paths(export("dots-square"))[0].count("M") == 70
    rows = (SVG+b'<defs><path id="row" d="M100 100H355"/></defs><g transform="scale(2)" '
            b'fill="none" stroke="#125e98" stroke-width="4" stroke-dasharray="12 8">'
            b'<use href="#row"/><use href="#row" y="40" stroke-linecap="square"/></g></svg>')
    load(rows)
    pair = export("dash-import")
    assert len(paths(pair)) == 2 and all(d.count("M") == 13 for d in paths(pair))
    load(export(title=EDITABLE))
    assert export() == pair
    print("Passed butt and square dashes, mitered corners, square dots and inherited SVG styles")

    def match_native_dashes(reference, saved):
        # Independent native SVG rasterization catches corner and zero-dash
        # behavior that varies across renderers. Both fixtures use integer
        # coordinates. WebKit adds a one-level alpha fringe to square
        # dots, so compare premultiplied components over the entire page.
        sized = saved.replace(b"<svg ",b'<svg width="1024" height="652" ',1)
        assert page.evaluate("""async sources => {
            const paint = async data => {
                const image = new Image();
                image.src = 'data:image/svg+xml;base64,' + data;
                await image.decode();
                const canvas = document.createElement('canvas');
                canvas.width = 1024;
                canvas.height = 652;
                const ctx = canvas.getContext('2d');
                ctx.drawImage(image,0,0);
                return ctx.getImageData(0,0,1024,652).data;
            };
            const [a,b] = await Promise.all(sources.map(paint));
            for (let i=0; i<a.length; i+=4) {
                if (Math.abs(a[i+3]-b[i+3]) > 1) return false;
                for (let c=i; c<i+3; ++c) {
                    if (Math.abs(a[c]*a[i+3] - b[c]*b[i+3]) > 255) return false;
                }
            }
            return true;
        }""", [base64.b64encode(data).decode() for data in (reference,sized)])

    # Mix three independent pairs, change the middle one, and keep the
    # same preview when switching back to the cap and join controls.
    load(dash_art(b"M200 200H710"))
    original = export()
    click("Edit")
    page.mouse.click(200,256)
    click("Path","Dash","Pairs")
    expect(button("Remove pair")).to_be_disabled()
    click("Add pair","Add pair")
    expect(button("Add pair")).to_be_disabled()
    click("Pair 2","Dots")
    expect(button("Dash length")).to_be_disabled()
    click("Pair 3")
    expect(button("Dash length")).to_be_enabled()
    slider("Dash gap",0.5)
    click("Remove pair","Pair 2","Add pair","Ends")
    expect(button("Butt")).to_be_disabled()
    click("Square","Pairs")
    expect_red((240,256,16,20),(251,256,240,255),(258,256,16,20))
    capture("dash-pairs")
    click("Original")
    expect_red((251,256,16,20))
    click("Preview","Expand")
    marks = export("dash-pairs")
    match_native_dashes(SVG+b'<path fill="none" stroke="#125e98" stroke-width="8" stroke-linecap="square" '
                        b'stroke-dasharray="24 16 0 16 2 16" d="M200 200H710"/></svg>',marks)
    assert len(paths(marks)) == 1 and paths(marks)[0].count("M") == 21
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == marks
    load(export(title=EDITABLE))
    assert export() == marks
    load(dash_art(b"M200 200H710"))
    click("Edit")
    page.mouse.click(200,256)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Dash","Pairs","Add pair","Dots","Fit")
    expect(button("Pair 2")).to_have_attribute("aria-pressed","true")
    expect(page.get_by_text("Fit to ends",exact=True)).to_be_visible()
    capture("dash-pairs-compact")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    assert export() == original
    art = (SVG+b'<g fill="none" stroke="#125e98" stroke-width="8" stroke-dasharray="24px, 16 8" '
           b'stroke-dashoffset="-8"><path d="M200 200H710"/>'
           b'<rect x="200" y="280" width="400" height="160" fill="#fbce72" '
           b'stroke-dasharray="24 16 8 16" stroke-dashoffset="0"/></g></svg>')
    load(art)
    mixed = export("dash-array")
    match_native_dashes(art,mixed)
    assert len(paths(mixed)) == 3 and paths(mixed)[1].count("M") == 1
    load(export(title=EDITABLE))
    assert export() == mixed
    load(SVG+b'<ellipse cx="320" cy="240" rx="100" ry="70" fill="none" stroke="#125e98" '
         b'stroke-width="8" stroke-linecap="square" stroke-dasharray="0 30"/></svg>')
    assert 17 <= paths(export("dots-ellipse"))[0].count("M") <= 19
    print("Passed multi-pair editor, mixed dots, compact cancel, odd SVG list, dashed fill, ellipse and recovery")

    # Convert an open Pen stroke to editable variable width ink.
    load(SVG + b'<path fill="none" stroke="#125e98" stroke-width="24" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M200 200H712"/></svg>')
    original = export()
    click("Edit")
    page.mouse.click(200,256)
    click("Path","Width")
    expect(button("Detail")).to_be_enabled()
    expect(button("Trim")).to_be_hidden()
    click("Pressure")
    expect(button("Trim")).to_be_disabled()
    click("Both tips")
    expect_red((200,264,236,255),(456,264,0,64),(712,264,236,255))
    capture("to-ink-preview")
    click("Grow","Copy width")
    assert export() == original
    click("Width","Reverse")
    expect_red((200,264,0,64),(712,264,236,255))
    click("Local")
    page.mouse.click(300,256)
    drag(300,296,300,324)
    # Keep the pixel check off the new handle's guide.
    expect_red((307,279,0,64),(456,279,236,255))
    slider("Stroke width scale",0.65)
    expect_red((307,279,0,64),(456,279,236,255))
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    assert export() == original
    click("Width","To ink")
    expect(button("Width")).to_be_visible()
    pressure = export("to-ink")
    radii = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(pressure)[0])][::2]
    assert len(radii) == 129
    check_close([radii[0],radii[64],radii[-1]], [1.2,12,1.2])
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == pressure
    editable = export(title=EDITABLE)
    click("Undo")
    assert export() == original
    load(editable)
    click("Edit")
    page.mouse.click(456,256)
    click("Width","Uniform","Apply")
    assert 'stroke-width="24' in export().decode()
    print("Passed Pen width preview, local retarget, borrowed taper, conversion, undo and reload")

    # Save a pending taper, then reuse it on another drawing after a cold load.
    def profile_line(size, y):
        return SVG + (f'<path fill="none" stroke="#125e98" stroke-width="{size}" stroke-linecap="round" '
                      f'stroke-linejoin="round" d="M200 {y}H712"/></svg>').encode()

    load(profile_line(24,200))
    initial = export()
    click("Edit")
    page.mouse.click(200,256)
    click("Path","Width","Grow","Profiles","Store","1 · Empty")
    expect(page.get_by_text("Saved profile 1",exact=True)).to_be_visible()
    click("Back","Fade","Profiles","Store","2 · Empty")
    capture("width-profiles")
    # A different tab can replace a slot between the tap on Store and placement.
    key = "moxi.preference.vector-editor.22"
    page.evaluate("""k => {
        window.originalProfile=localStorage.getItem(k);
        localStorage.setItem(k,localStorage.getItem("moxi.preference.vector-editor.23"));
    }""",key)
    click("Clear","1 · Saved")
    expect(page.get_by_text("Profile changed · Try again",exact=True)).to_be_visible()
    assert page.evaluate("k=>localStorage.getItem(k)!==window.originalProfile",key)
    click("Back","Grow","Profiles","Store","1 · Saved")
    assert page.evaluate("k=>localStorage.getItem(k)===window.originalProfile",key)
    click("Back","Cancel")
    expect(button("Undo")).to_be_disabled()
    assert export() == initial
    # Local grips and retargeting stay inert while browsing, for both pen and mouse.
    load(LEAF)
    page.mouse.move(120,280)
    page.mouse.down()
    page.mouse.move(900,280,steps=26)
    page.mouse.up()
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Local")
    page.mouse.click(510,280)
    click("Profiles")
    drag(510,320,510,352)
    page.evaluate("""() => {
        const c = document.querySelector("canvas");
        for (const [type,y] of [["pointerdown",320],["pointermove",352],["pointerup",352]])
            c.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:54,
                clientX:510,clientY:y,button:0,buttons:1,pressure:.5}));
    }""")
    click("Back")
    expect(button("Apply")).to_be_disabled()
    page.evaluate("""key => {
        window.originalRead=Storage.prototype.getItem;
        Storage.prototype.getItem=function(k) {
            if (k === key) throw new Error("blocked");
            return window.originalRead.call(this,k);
        };
    }""",key)
    click("Profiles")
    expect(button("1 · Offline")).to_be_disabled()
    click("Store")
    expect(button("1 · Offline")).to_be_disabled()
    click("Clear")
    expect(button("1 · Offline")).to_be_disabled()
    page.evaluate("Storage.prototype.getItem=window.originalRead; delete window.originalRead")
    click("Back","Profiles")
    expect(button("1 · Saved")).to_be_enabled()
    click("Back","Cancel")

    # Deliberately draw more pressure peaks than can fit in a single slot.
    load(LEAF)
    page.evaluate("""() => {
        const c = document.querySelector("canvas");
        for (let i=0; i<=100; i++) {
            const type=i===0?"pointerdown":i===100?"pointerup":"pointermove";
            c.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:89,
                clientX:120+7*i,clientY:260,button:0,buttons:1,pressure:i%2?.2:1}));
        }
    }""")
    detailed = export()
    click("Edit")
    page.mouse.click(120,260)
    previous = page.evaluate("k=>localStorage.getItem(k)",key)
    click("Width","Profiles","Store","1 · Saved")
    expect(page.get_by_text("Too detailed · Use Copy width",exact=True)).to_be_visible()
    assert page.evaluate("k=>localStorage.getItem(k)",key) == previous
    click("Back","Copy width","Width","Recall")
    expect(button("Reverse")).to_be_enabled()
    click("Cancel")
    assert export() == detailed
    load(profile_line(16,250))
    other = export()
    click("Edit")
    page.mouse.click(200,306)
    click("Path","Width")
    expect(button("Recall")).to_be_disabled()
    click("Both tips","Copy width","Width","Profiles")
    page.evaluate("""() => {
        window.widthReads=0;
        window.origRead=Storage.prototype.getItem;
        Storage.prototype.getItem=function(k) {
            if (k.startsWith("moxi.preference.")) ++window.widthReads;
            return window.origRead.call(this,k);
        };
    }""")
    click("1 · Saved","Reverse")
    expect_red((210,310,0,64),(700,310,236,255))
    click("Profile 1")
    expect_red((210,310,236,255),(700,310,0,64))
    slider("Stroke width scale",0.5)
    expect_red((700,318,0,64),(210,318,236,255))
    assert page.evaluate("window.widthReads") == 1
    page.evaluate("Storage.prototype.getItem=window.origRead; delete window.origRead")
    click("Pressure","Recall")
    expect_red((210,312,236,255),(700,312,236,255),(450,312,0,64))
    click("Profiles","Store")
    page.keyboard.press("Escape")
    expect(button("Width")).to_be_visible()
    assert export() == other
    click("Width","Profiles","1 · Saved","Reverse","To ink")
    result = export()
    widths = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(result)[0])][::2]
    assert len(widths)==129 and widths==sorted(widths,reverse=True)
    assert abs(widths[0]-8)<1e-6 and abs(widths[-1]-.8)<.001
    page.evaluate("""() => {
        localStorage.setItem("moxi.preference.vector-editor.24","AAAA");
        window.origWrite=Storage.prototype.setItem;
        Storage.prototype.setItem=function(k,v) {
            if (k.startsWith("moxi.preference.")) throw new Error("quota");
            return window.origWrite.call(this,k,v);
        };
    }""")
    click("Width","Fade","Profiles","Store")
    expect(button("3 · Damaged")).to_be_disabled()
    old = page.evaluate("k=>localStorage.getItem(k)",key)
    click("1 · Saved")
    expect(page.get_by_text("Cannot save profiles",exact=True)).to_be_visible()
    assert page.evaluate("k=>localStorage.getItem(k)",key) == old
    page.evaluate("Storage.prototype.setItem=window.origWrite; delete window.origWrite")
    click("Clear","3 · Damaged","Back","Cancel")
    page.set_viewport_size(dict(width=320,height=680))
    click("Width")
    for title in ("Copy width","Recall","Reverse","Profiles","Cancel","Apply"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    click("Profiles")
    for title in ("1 · Saved","2 · Saved","3 · Empty","4 · Empty","Clear","Store","Back"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    capture("width-profiles-compact")
    click("Clear","1 · Saved","Clear","2 · Saved","Back","Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    assert export() == result
    click("Undo")
    assert export() == other
    click("Redo")
    reload()
    assert export() == result
    load(export(title=EDITABLE))
    assert export() == result
    print("Passed saved width profiles, storage failures, cold reuse, independent copy, compact controls and history")

    # Two pressure events need a body between the thin ends. A local edit
    # can instead return to the original width at the first reach limit.
    def short_stroke():
        load(LEAF)
        page.mouse.move(120,320)
        page.mouse.down()
        page.mouse.move(720,320)
        page.mouse.up()
        original = export()
        click("Edit")
        page.mouse.click(120,320)
        click("Width")
        return original

    def check_shoulders(name,original,radii):
        click("Apply")
        shaped = export(name)
        check_close([float(r) for r in re.findall(r"a([0-9.]+) ",paths(shaped)[-1])][::2],radii)
        click("Undo")
        assert export() == original
        click("Redo")
        reload()
        assert export() == shaped
        load(export(title=EDITABLE))
        assert export() == shaped

    sparse = short_stroke()
    click("Both tips")
    expect(button("Detail")).to_be_disabled()
    expect(button("Detail")).to_have_attribute("aria-pressed","true")
    expect_red((140,322,235,255),(420,321,0,64))
    capture("short-tips")
    page.set_viewport_size(dict(width=320,height=680))
    expect(page.locator("canvas")).to_have_attribute("width","320")
    click("Width","Both")
    for label in ("Detail","Both","Tip thickness","Apply"):
        expect(button(label)).to_be_in_viewport()
        assert button(label).bounding_box()["width"] >= 44
    nib_value("Tip thickness",1)
    expect(button("Apply")).to_be_disabled()
    expect(page.get_by_text("Detail · +0 points",exact=True)).to_be_visible()
    capture("short-tips-compact")
    click("Ink")
    expect(button("Trim")).to_be_enabled()
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    assert export() == sparse
    click("Width","Both tips","Profiles","Store","1 · Empty","Back")
    check_shoulders("short-tips",sparse,[.3,3,3,.3])
    sparse = short_stroke()
    click("Profiles","1 · Saved","Detail")
    expect_red((140,322,235,255),(420,321,0,64))
    click("Profiles","Clear","1 · Saved","Back","Local")
    expect(button("Detail")).to_have_attribute("aria-pressed","false")
    nib_value("Stroke width scale",.6)
    expect_red((355,324,0,64))
    click("Detail")
    expect_red((355,324,235,255),(145,324,0,64))
    page.mouse.click(720,320)
    expect_red((145,324,235,255),(695,324,0,64))
    page.mouse.click(120,320)
    expect_red((355,324,235,255),(145,324,0,64))
    capture("local-end")
    check_shoulders("local-end",sparse,[7.5,3,3])
    print("Passed short Both tips, saved shoulders, endpoint reach, retarget, compact and replay")

    # Pull directly on a segment between two pen events.
    load(LEAF)
    page.mouse.move(120,320)
    page.mouse.down()
    page.mouse.move(720,320)
    page.mouse.up()
    sparse = export()
    click("Edit")
    page.mouse.click(120,320)
    click("Width","Local")
    drag(420,348,420,392)
    expect(button("Apply")).to_be_disabled()
    drag(420,320,455,323)
    expect(button("Apply")).to_be_disabled()
    drag(420,320,420,356)
    expect_red((450,326,0,64),(238,326,236,255),(605,326,236,255))
    capture("between-grips")
    page.evaluate("""() => {
        const c = document.querySelector("canvas");
        for (const [type,y] of [["pointerdown",320],["pointermove",280],["pointercancel",280]]) {
            c.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:99,
                clientX:240,clientY:y,button:0,buttons:1,pressure:.8}));
        }
    }""")
    expect_red((450,326,0,64),(238,326,236,255))
    click("Profiles","Store","1 · Empty","Back","Apply")
    peaked = export("local-between")
    check_close([float(r) for r in re.findall(r"a([0-9.]+) ",paths(peaked)[-1])][::2],[3,3,9,3,3])
    click("Undo")
    assert export() == sparse
    click("Redo")
    reload()
    assert export() == peaked
    load(export(title=EDITABLE))
    assert export() == peaked
    click("Edit")
    page.mouse.click(120,320)
    click("Width","Profiles","1 · Saved","Profiles","Clear","1 · Saved","Back","Cancel")
    assert export() == peaked
    load(SVG + b'<path fill="none" stroke="#125e98" stroke-width="10" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M120 220H880"/></svg>')
    before = export()
    click("Edit")
    page.mouse.click(120,276)
    click("Path","Width","Local")
    drag(500,276,500,256)
    click("To ink")
    after = export()
    widths = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(after)[-1])][::2]
    assert len(widths)==129 and max(widths)==10 and widths[0]==widths[-1]==5
    click("Undo")
    assert export() == before
    print("Passed direct width pull, reach on two points, pen cancellation, saved profile and Pen conversion")

    load(LEAF)
    page.mouse.move(112,290)
    page.mouse.down()
    page.mouse.move(912,290)
    page.mouse.up()
    original = export()
    click("Edit")
    page.mouse.click(112,290)
    page.set_viewport_size(dict(width=320,height=680))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    click("Width","Local")
    drag(160,309,160,289)
    capture("compact-between-grips")
    click("Apply")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    check_close([float(r) for r in re.findall(r"a([0-9.]+) ",paths(export())[-1])][::2],[3,3,6,3,3])
    click("Undo")
    assert export() == original

    # A sparse destination samples only the two tips until Detail adds the shoulder.
    load(LEAF)
    page.mouse.move(120,250)
    page.mouse.down()
    page.mouse.move(270,250)
    page.mouse.move(720,250)
    page.mouse.up()
    page.mouse.move(120,390)
    page.mouse.down()
    page.mouse.move(720,390)
    page.mouse.up()
    sparse = export()
    click("Edit")
    page.mouse.click(120,250)
    click("Width","Both tips","Profiles","Store","1 · Empty","Back","Copy width")
    page.mouse.click(120,390)
    click("Width","Recall")
    slider("Stroke width scale",.91)
    expect_red((270,397,236,255),(570,397,236,255))
    click("Detail")
    expect(button("Detail")).to_have_attribute("aria-pressed","true")
    expect_red((270,397,0,64),(570,397,236,255))
    click("Reverse")
    expect_red((270,397,236,255),(570,397,0,64))
    capture("detail-reverse")
    click("Detail")
    expect_red((270,397,236,255),(570,397,236,255))
    click("Detail","Pressure")
    expect(button("Detail")).to_be_hidden()
    expect_red((270,397,0,64),(570,397,0,64))
    click("Recall","Detail")
    page.keyboard.press("Escape")
    assert export() == sparse
    click("Width","Recall","Detail","Apply")
    shaped = export("detail-width")
    assert paths(shaped)[:-1] == paths(sparse)[:-1]
    check_close([float(r) for r in re.findall(r"a([0-9.]+) ",paths(shaped)[-1])][::2],[.3,3,.3])
    click("Undo")
    assert export() == sparse
    click("Redo")
    reload()
    assert export() == shaped
    load(export(title=EDITABLE))
    assert export() == shaped
    load(SVG + b'<path fill="none" stroke="#125e98" stroke-width="24" stroke-linecap="round" '
         b'stroke-linejoin="round" d="M200 200H712"/></svg>')
    before = export()
    click("Edit")
    page.mouse.click(200,256)
    click("Path")
    page.set_viewport_size(dict(width=320,height=680))
    page.wait_for_function("document.querySelector('canvas').width === 320")
    click("Width","Profiles","1 · Saved","Detail")
    expect(button("Detail")).to_be_in_viewport()
    assert button("Detail").bounding_box()["width"] >= 44
    capture("detail-compact")
    click("Profiles","Clear","1 · Saved","Back","Reverse","To ink")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    pen_detail = export()
    radii = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(pen_detail)[0])][::2]
    assert len(radii)==130 and max(radii)==12 and radii.index(12) in (96,97), radii
    click("Undo")
    assert export() == before
    click("Redo")
    reload()
    assert export() == pen_detail
    print("Passed sparse width detail, peak, reversal, cancel, editable replay and compact Pen conversion")

    # Borrow a taper without applying it to the source.
    load(LEAF)
    drag(120,200,895,200)
    page.mouse.move(120,390)
    page.mouse.down()
    page.mouse.move(760,390,steps=19)
    page.mouse.up()
    unchanged = export()
    click("Edit")
    page.mouse.click(120,200)
    click("Width")
    expect(button("Recall")).to_be_disabled()
    click("Grow","Copy width")
    expect(button("Width")).to_be_visible()
    assert export() == unchanged
    page.mouse.click(120,390)
    click("Width","Recall")
    slider("Stroke width scale",0.85)
    expect_red((740,397,0,64),(125,397,236,255))
    click("Reverse")
    expect_red((740,397,236,255),(125,397,0,64))
    capture("borrowed-width")
    click("Cancel")
    assert export() == unchanged
    click("Width","Reverse","Apply")
    borrowed = export("borrowed")
    assert paths(borrowed)[:-1] == paths(unchanged)[:-1]
    widths = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(borrowed)[-1])][::2]
    assert len(widths) >= 16 and widths == sorted(widths,reverse=True)
    check_close([widths[-1]],[widths[0]/10])
    click("Undo")
    assert export() == unchanged
    click("Redo")
    reload()
    assert export() == borrowed
    click("Edit")
    page.mouse.click(120,390)
    click("Width")
    expect(button("Recall")).to_be_disabled()
    click("Cancel")
    load(export(title=EDITABLE))
    assert export() == borrowed
    print("Passed borrowed pressure, reverse, cancel, exact history and recovery without clipboard")

    load(LEAF)
    page.mouse.move(120,280)
    page.mouse.down()
    page.mouse.move(900,280,steps=26)
    page.mouse.up()
    plain_stroke = export()
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Local")
    # Pull either grip and ignore motion parallel to the stroke.
    page.mouse.click(510,280)
    drag(510,320,566,320)
    expect(button("Apply")).to_be_disabled()
    page.mouse.move(510,320)
    page.mouse.down()
    page.mouse.move(535,352,steps=4)
    expect(button("Apply")).to_be_disabled()
    expect_red((526,287,0,64),(220,287,236,255))
    capture("width-grips")
    page.mouse.up()
    expect(button("Apply")).to_be_enabled()
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,y] of [["pointerdown",208],["pointermove",240],["pointercancel",240]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:48,
                clientX:510,clientY:y,button:0,buttons:1,pressure:.5}));
        }
    }""")
    expect(button("Apply")).to_be_enabled()
    expect_red((526,287,0,64))
    drag(510,208,510,224)
    expect_red((526,287,236,255),(526,284,0,64))
    click("Apply")
    pulled = export("grip-width")
    radii = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(pulled)[-1])][::2]
    assert len(radii) == 27
    expected = []
    for i in range(27):
        u = max(0,1-abs(i-13)/6.5)
        expected.append(round(3*(1+u*u*(3-2*u)),3))
    check_close(radii,expected)
    reload()
    assert export() == pulled
    click("Undo")
    assert export() == plain_stroke
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Local")
    slider("Stroke width scale",0.8)
    slider("Width reach",0.25)
    page.mouse.click(510,280)
    capture("local-width")
    click("Apply")
    localized = export("localized")
    regions = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(localized)[-1])][::2]
    assert len(regions) >= 20 and max(regions) > 3*min(regions)
    assert regions.index(max(regions)) == len(regions)//2
    check_close([regions[0],regions[1],regions[-1]],[min(regions)]*3)
    click("Undo")
    assert export() == plain_stroke
    click("Redo")
    reload()
    assert export() == localized
    load(export(title=EDITABLE))
    assert export() == localized
    click("Layers, layer 1","+90°","Layers, layer 1","Edit")
    page.mouse.click(614,380)
    click("Width","Local")
    page.mouse.click(614,380)
    drag(654,380,686,380)
    expect(button("Apply")).to_be_enabled()
    capture("grips-turned")
    click("Cancel")
    assert export() == localized
    click("Fit")
    print("Passed local width focus, distance falloff, intact ends, undo, redo and recovery")

    load(LEAF)
    drag(120,280,895,280)
    baseline = export()
    click("Edit")
    page.mouse.click(120,280)
    click("Width","Both tips")
    slider("Stroke width scale",0.85)
    expect_red((450,287,0,64),(125,287,236,255))
    capture("width-preview")
    click("Cancel")
    expect(button("Width")).to_be_visible()
    assert export()==baseline
    click("Width","Both tips")
    slider("Stroke width scale",0.85)
    click("Apply")
    expect(button("Width")).to_be_visible()
    tapered = export("tapered")
    radii = [float(r) for r in re.findall(r"a([0-9.]+) ",paths(tapered)[-1])][::2]
    assert len(radii)>=5 and max(radii)>9
    check_close([radii[0],radii[-1]],[max(radii)/10]*2)
    click("Undo")
    assert export()==baseline
    click("Redo")
    reload()
    assert export()==tapered
    load(export("width-editable",EDITABLE))
    assert paths(export())==paths(tapered)
    click("Edit")
    page.mouse.click(450,280)
    click("Width","Uniform","Apply")
    expect(button("Width")).to_be_visible()
    line = ET.fromstring(export()).findall(".//{*}path")[-1]
    check_close([float(line.get("stroke-width"))],[2*max(radii)])
    print("Passed stroke width preview, pressure ratio, cancellation, history, editable and uniform conversion")

    load(ART)
    click("Layers, layer 1","Adjust opacity","Less opacity")
    slider("Layer opacity",0.5)
    expect_red((350,310,130,150))
    capture("opacity-preview")
    click("Cancel")
    expect(button("Opacity 100%")).to_be_visible()
    expect(button("Undo")).to_be_disabled()
    expect_red((350,310,0,34))
    click("Adjust opacity")
    slider("Layer opacity",0.5)
    click("Less opacity","Less opacity","Apply")
    expect(button("Opacity 49%")).to_be_visible()
    capture("opacity")
    layer = export("opacity")
    check_close([float(ET.fromstring(layer).find(".//{*}g").get("opacity"))],[0.49])
    click("Undo")
    expect(button("Undo")).to_be_disabled()
    click("Redo")
    reload()
    assert export()==layer
    print("Passed precise opacity preview, cancel, percentage steps, single undo and reload")

    # Compare all opaque named paints to the browser's CSS parser.
    names = """
        aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue
        blueviolet brown burlywood cadetblue chartreuse chocolate coral cornflowerblue
        cornsilk crimson cyan darkblue darkcyan darkgoldenrod darkgray darkgreen darkgrey
        darkkhaki darkmagenta darkolivegreen darkorange darkorchid darkred darksalmon
        darkseagreen darkslateblue darkslategray darkslategrey darkturquoise darkviolet
        deeppink deepskyblue dimgray dimgrey dodgerblue firebrick floralwhite forestgreen
        fuchsia gainsboro ghostwhite gold goldenrod gray green greenyellow grey honeydew
        hotpink indianred indigo ivory khaki lavender lavenderblush lawngreen lemonchiffon
        lightblue lightcoral lightcyan lightgoldenrodyellow lightgray lightgreen lightgrey
        lightpink lightsalmon lightseagreen lightskyblue lightslategray lightslategrey
        lightsteelblue lightyellow lime limegreen linen magenta maroon mediumaquamarine
        mediumblue mediumorchid mediumpurple mediumseagreen mediumslateblue
        mediumspringgreen mediumturquoise mediumvioletred midnightblue mintcream mistyrose
        moccasin navajowhite navy oldlace olive olivedrab orange orangered orchid
        palegoldenrod palegreen paleturquoise palevioletred papayawhip peachpuff peru pink
        plum powderblue purple rebeccapurple red rosybrown royalblue saddlebrown salmon
        sandybrown seagreen seashell sienna silver skyblue slateblue slategray slategrey
        snow springgreen steelblue tan teal thistle tomato turquoise violet wheat white
        whitesmoke yellow yellowgreen
    """.split()
    assert len(set(names)) == len(names) == 148
    swatches = b"".join(
        f'<rect x="{i%16*64}" y="{i//16*64}" width="64" height="64" fill="{name.upper()}"/>'.encode()
        for i,name in enumerate(names))
    load(SVG+swatches+b"</svg>")
    expected = page.evaluate("""names => {
        const ctx = document.createElement('canvas').getContext('2d');
        return names.map(name => {
            ctx.fillStyle = 'rgba(0,0,0,0)';
            ctx.fillStyle = name;
            ctx.clearRect(0,0,1,1);
            ctx.fillRect(0,0,1,1);
            const [r,g,b,a] = ctx.getImageData(0,0,1,1).data;
            if (a !== 255) throw new Error(name);
            return 'rgb(' + [r,g,b].join(',') + ')';
        });
    }""",names)
    palette = export("css-names")
    assert [p.get("fill") for p in ET.fromstring(palette).findall(".//{*}path")] == expected
    capture("css-names")
    load(export(title=EDITABLE))
    assert export() == palette
    print("Passed 148 named SVG paints, browser color comparison and editable reload")

    # The color of each painted shape resolves the inherited keyword.
    # Check the source image in this browser as well as Ink's output.
    icon = (SVG+b'<defs><rect id="tile" width="64" height="64" fill="currentColor"/></defs>'
            b'<g color="red" fill="currentColor"><rect width="64" height="64"/>'
            b'<rect x="64" width="64" height="64" color="blue"/>'
            b'<rect x="128" width="64" height="64" color="blue" fill="currentColor"/>'
            b'<rect x="192" width="64" height="64" style="fill:currentColor;color:green"/>'
            b'<rect x="256" width="64" height="64" style="color:currentColor"/>'
            b'<rect x="320" width="64" height="64" fill="inherit" color="blue"/>'
            b'<use x="384" href="#tile" color="blue"/></g>'
            b'<rect x="448" width="64" height="64" fill="currentColor"/></svg>')
    load(icon)
    resolved = export("svg-current-color")
    for data in [icon,resolved]:
        colors = page.evaluate("""async svg => {
            const im = new Image();
            im.src = 'data:image/svg+xml;base64,' + svg;
            await im.decode();
            const canvas = document.createElement('canvas');
            canvas.width = 512;
            const ctx = canvas.getContext('2d');
            ctx.drawImage(im,0,0,1024,652);
            return Array.from({length:8},(_,i)=>[...ctx.getImageData(i*64+32,32,1,1).data]);
        }""",base64.b64encode(data).decode())
        red,blue = [255,0,0,255],[0,0,255,255]
        assert colors == [red,blue,blue,[0,128,0,255],red,blue,blue,[0,0,0,255]], colors
    load(export(title=EDITABLE))
    assert export() == resolved
    print("Passed inherited SVG currentColor, browser rendering, use instances and editable reopen")

    # Ordinary SVG uses the same reader on every host. Inherited styles and
    # a rounded primitive turn into a single editable, double-painted path.
    load(SVG+b'<g transform="translate(120 40)" stroke="#fa4214" stroke-width="8" '
         b'stroke-linejoin="round" stroke-linecap="round" style="fill:#1c8875">'
         b'<g transform="scale(2)"><rect x="20" y="20" width="120" height="80" rx="10"/>'
         b'<circle cx="230" cy="120" r="35"/></g></g></svg>')
    geometry = export("imported")
    pair = ET.fromstring(geometry).findall(".//{*}path")
    assert len(pair) == 2 and all("C" in path.get("d") for path in pair)
    assert all(float(path.get("stroke-width")) == 16 for path in pair)
    expect_red((200,200,25,31),(160,200,247,253),(580,296,25,31))
    capture("imported")
    click(FILES)
    with page.expect_file_chooser() as chooser:
        click("Open artwork")
    chooser.value.set_files(dict(name="Incomplete.svg",mimeType="image/svg+xml",
        buffer=ART.replace(b"</svg>",b"<path d='M1 2C3'/></svg>")))
    expect(page.locator("#notice")).to_contain_text("No drawing was changed")
    assert export() == geometry
    load(geometry)
    assert export() == geometry
    print("Passed ordinary SVG inheritance, nested transforms, primitives and atomic rejection")

    # Stop opacity is independent of overall fill opacity, even with
    # transparent black at one end and on a reversed radial fill.
    for mode in ("Linear gradient","Radial gradient"):
        load(SVG+b'<rect width="500" height="300" x="200" y="100" fill="#000000"/></svg>')
        plain = export()
        click("Edit")
        page.mouse.click(200,156)
        click("Path","Paint",mode)
        button("Path color").fill("#0000ff")
        drag(300,306,500,306)
        click("Start")
        button("Stop opacity").fill("0")
        button("Object opacity").fill("0.5")
        click("Add stop")
        expect(button("Stop 1")).to_be_visible()
        check_close([float(button("Stop opacity").input_value())],[128/255])
        button("Path color").fill("#00ff00")
        button("Stop opacity").fill("0.25")
        click("Reverse","Reverse")
        expect(button("Stop opacity")).to_have_value(re.compile(r"0\.25098.*"))
        expect(button("Path color")).to_have_value("#00ff00")
        check_close([float(button("Stop opacity").input_value())],[64/255])
        expect_red((600,352,125,129))
        click("Apply","Done")
        linear = mode == "Linear gradient"
        name = "fade-linear" if linear else "fade-radial"
        faded = export(name)
        stops = ET.fromstring(faded).findall(".//{*}stop")
        check_close([float(node.get("stop-opacity","1")) for node in stops],[0,64/255,1])
        assert stops[0].get("stop-color")=="rgb(0,0,0)"
        if linear:
            expect_red((280,306,255,255),(400,306,221,225),(550,306,125,129))
        else:
            expect_red((300,306,253,255),(400,306,221,225),(550,306,125,129))
        reload()
        assert export()==faded
        click("Undo")
        assert export()==plain
        click("Redo")
        load(export(title=EDITABLE))
        assert export()==faded
        load(faded)
        assert export()==faded
        click("Edit")
        page.mouse.click(200,156)
        click("Path","Paint","Stops","Remove","Reverse","End")
        expect(button("Stop opacity")).to_have_value("0")
        click("Solid","Cancel","Done")
        assert export()==faded
        page.set_viewport_size(dict(width=320,height=720))
        page.wait_for_function("document.querySelector('canvas').width === 320")
        click("Path","Paint","Stops")
        expect(button("Stop opacity")).to_be_in_viewport()
        capture(name+"-compact")
        click("Cancel","Done")
        page.set_viewport_size(dict(width=1024,height=768))
        page.wait_for_function("document.querySelector('canvas').width === 1024")
    print("Passed stop opacity, transparent black, reversal, editable and ordinary imports")

    # Interior colors stay editable through reversal, drag and both SVG forms.
    for mode in ("Linear gradient","Radial gradient"):
        radial = mode == "Radial gradient"
        load(ART)
        initial = export()
        click("Edit")
        page.mouse.click(350,176)
        click("Path","Paint",mode)
        button("Path color").fill("#ffffff")
        click("Start")
        button("Path color").fill("#000000")
        drag(240,296,440,296)
        expect(button("Remove")).to_be_disabled()
        click("Add stop")
        expect(button("Path color")).to_have_value("#808080")
        button("Path color").fill("#ff0000")
        drag(340,296,290,296)
        expect(button("Stop position")).to_have_value("0.25")
        click("Add stop")
        button("Path color").fill("#0000ff")
        button("Stop position").fill("0.75")
        click("Reverse","Stop 1")
        expect(button("Path color")).to_have_value("#ff0000")
        click("Reverse","Add stop","Add stop")
        expect(button("Add stop")).to_be_disabled()
        click("Remove","Stop 3","Stop 1","Remove")
        expect(button("Add stop")).to_be_enabled()
        click("Cancel","Done")
        assert export() == initial
        click("Path","Paint",mode)
        button("Path color").fill("#ffffff")
        click("Start")
        button("Path color").fill("#000000")
        drag(240,296,440,296)
        page.mouse.click(290,300)
        expect(button("Stop position")).to_have_value("0.25")
        expect(button("Path color")).to_have_value("#404040")
        button("Path color").fill("#ff0000")
        if radial:
            page.mouse.click(244,396)
            drag(240,396,240,446)
            capture("disk-two-axes")
        else:
            page.mouse.click(390,296)
        expect(button("Stop position")).to_have_value("0.75")
        expect(button("Path color")).to_have_value("#ff5555" if radial else "#ffaaaa")
        button("Path color").fill("#0000ff")
        click("Reverse","Reverse","Apply","Done")
        expect_red((290,296,248,255),(340,296,121,132),(390,296,0,5))
        name = "disk-stops" if radial else "line-stops"
        painted = export(name)
        stops = ET.fromstring(painted).findall(".//{*}stop")
        assert [float(s.get("offset")) for s in stops] == [0,.25,.75,1]
        assert [s.get("stop-color") for s in stops] == ["rgb(0,0,0)","rgb(255,0,0)","rgb(0,0,255)","rgb(255,255,255)"]
        click("Undo")
        assert export() == initial
        click("Redo")
        reload()
        assert export() == painted
        load(painted)
        assert export() == painted
        load(export(name+"-editable",EDITABLE))
        assert export() == painted
        click("Edit")
        page.mouse.click(350,176)
        click("Path","Paint","Stops")
        expect(button("Path color")).to_have_value("#ff0000")
        capture(name)
        page.set_viewport_size(dict(width=320,height=720))
        click("Paint","Stops")
        for title in ("Add stop","Stop 1","Stop position","Remove"):
            expect(button(title)).to_be_in_viewport()
        capture(name+"-compact")
        click("Cancel","Done")
        page.set_viewport_size(dict(width=1024,height=768))
        assert export() == painted
    print("Passed multi-stop painting, reversal, slider, handles, removal, limit, undo and both SVGs")

    # Concentric disk, squashed with the third handle and moved as a unit.
    load(ART)
    initial = export()
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint","Radial gradient")
    button("Path color").fill("#ffffff")
    click("Start")
    button("Path color").fill("#000000")
    drag(310,296,390,296)
    drag(390,296,410,296)
    drag(310,396,310,346)
    drag(310,296,320,296)
    capture("disk-preview")
    click("Reverse","Reverse","Apply","Done")
    expect_red((320,296,0,5),(370,296,124,133),(320,321,124,135),(430,296,252,255))
    disk = export("disk")
    node = ET.fromstring(disk).find(".//{*}radialGradient")
    assert node.get("gradientUnits") == "userSpaceOnUse"
    check_close(list(map(float,node.get("gradientTransform")[7:-1].split())),[100,0,0,50,320,240])
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == disk
    load(disk)
    assert export() == disk
    load(export("disk-editable",EDITABLE))
    assert export() == disk
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint","End","Eyedropper","With alpha")
    page.mouse.click(320,321)
    expect(button("Path color")).to_have_value("#808080")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=360,height=760))
    click("Path","Paint","Solid")
    for title in ("Radial gradient","Linear gradient"):
        expect(button(title)).to_be_in_viewport()
    capture("disk-compact")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    assert export() == disk
    print("Passed radial axes, center drag, samples, opacity, undo and both SVG reopens")

    # Two-stop linear fill with an independent border and common fill alpha.
    load(ART)
    initial = export()
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint","Linear gradient")
    button("Path color").fill("#ffffff")
    click("Start")
    button("Path color").fill("#000000")
    drag(300,296,380,296)
    drag(380,296,400,296)
    expect(button("Path color")).to_have_value("#ffffff")
    expect_red((270,342,0,2),(350,342,125,131),(433,342,253,255))
    capture("gradient-preview")
    click("Reverse")
    expect_red((270,342,253,255),(433,342,0,2))
    click("Reverse")
    page.evaluate("""() => {
        let c = document.querySelector("canvas");
        for (const [type,x] of [["pointerdown",400],["pointermove",470],["pointercancel",470]])
            c.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:73,clientX:x,
                clientY:296,pressure:0.6,buttons:1,bubbles:true}));
    }""")
    expect_red((350,342,125,131))
    click("Solid")
    expect(button("Linear gradient")).to_be_visible()
    click("Cancel","Done")
    assert export() == initial
    click("Path","Paint","Linear gradient")
    button("Path color").fill("#ffffff")
    click("Start")
    button("Path color").fill("#000000")
    drag(300,296,400,296)
    button("Object opacity").fill(str(127/254))
    click("Both")
    button("Path color").fill("#fa4214")
    button("Stroke weight").fill(str(31/255))
    click("Apply","Done")
    expect_red((270,342,126,129),(350,342,189,194),(433,342,253,255))
    gradient = export("gradient")
    root = ET.fromstring(gradient)
    paint = root.find(".//{*}linearGradient")
    assert paint.get("gradientUnits") == "userSpaceOnUse"
    check_close([float(paint.get(a)) for a in ("x1","y1","x2","y2")],[300,240,400,240])
    assert root.find(".//{*}path").get("fill") == f'url(#{paint.get("id")})'
    assert [s.get("stop-color") for s in paint] == ["rgb(0,0,0)","rgb(255,255,255)"]
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == gradient
    load(gradient)
    assert export() == gradient
    load(export("gradient-editable",EDITABLE))
    assert export() == gradient
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint","End","Eyedropper","With alpha")
    page.mouse.click(350,342)
    expect(button("Path color")).to_have_value("#808080")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=360,height=760))
    click("Path","Paint")
    for title in ("Solid","Start","End","Reverse"):
        expect(button(title)).to_be_in_viewport()
    capture("gradient-narrow")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    assert export() == gradient
    print("Passed two-stop paint, drag, reversal, cancel, independent border, sampling and SVG reopens")

    # One contour with two colors and independent opacity. The border crosses
    # the fill, so group opacity gives the wrong color on the inner half.
    load(ART)
    initial = export()
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint")
    slider("Object opacity",0.5)
    click("Both")
    button("Path color").fill("#fa4214")
    slider("Stroke weight",0.5)
    click("Thinner stroke")
    button("Object opacity").fill(str(64/254))
    click("Fill")
    expect(button("Path color")).to_have_value("#1c8875")
    click("Swap")
    expect(button("Path color")).to_have_value("#fa4214")
    click("Swap","Stroke")
    capture("border-preview")
    page.set_viewport_size(dict(width=360,height=760))
    click("Paint","Both")
    expect(button("Swap")).to_be_in_viewport()
    capture("border-narrow")
    click("Cancel","Done")
    page.set_viewport_size(dict(width=1024,height=768))
    assert export() == initial
    click("Path","Paint")
    slider("Object opacity",0.5)
    click("Both")
    button("Path color").fill("#fa4214")
    slider("Stroke weight",0.5)
    click("Thinner stroke")
    button("Object opacity").fill(str(64/254))
    click("Apply","Done")
    bordered = export("border")
    p = ET.fromstring(bordered).findall(".//{*}path")
    assert len(p) == 3 and paths(bordered) == paths(initial)
    assert p[0].get("fill") == "rgb(28,136,117)" and p[0].get("stroke") == "rgb(250,66,20)"
    assert "opacity" not in p[0].attrib
    check_close([float(p[0].get(a)) for a in ("fill-opacity","stroke-opacity","stroke-width")],
                [128/255,65/255,32])
    # At y=266 the left edge is x=265. Probe both halves of the stroke.
    expect_red((350,310,138,144),(276,266,165,173),(254,266,251,255))
    click("Undo")
    assert export() == initial
    click("Redo")
    reload()
    assert export() == bordered
    load(bordered)
    assert export() == bordered
    load(export("border-editable",EDITABLE))
    assert export() == bordered
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint","Stroke","Eyedropper","With alpha")
    page.mouse.click(350,310)
    expect(button("Path color")).to_have_value("#1c8875")
    click("Eyedropper","With alpha")
    page.mouse.click(276,266)
    expect(button("Path color")).to_have_value("#fa4214")
    expect(button("Apply")).to_be_disabled()
    click("Both")
    expect(button("Swap")).to_be_disabled()
    click("Apply","Done")
    rim = ET.fromstring(export()).find(".//{*}path")
    assert rim.get("fill") == "none" and rim.get("stroke") == "rgb(250,66,20)"
    click("Undo")
    assert export() == bordered
    print("Passed dual paint, two opacity targets, border sampling, swap, undo and editable reopen")

    load(ART)
    before = export()
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint","Stroke")
    slider("Stroke weight",0.75)
    expect_red((350,310,246,255),(265,266,0,39))
    capture("paint-preview")
    click("Cancel","Done")
    assert export()==before
    expect(button("Undo")).to_be_disabled()
    click("Path","Paint","Stroke")
    button("Path color").fill("#5b29bf")
    slider("Stroke weight",0.5)
    click("Thinner stroke")
    slider("Object opacity",0.5)
    capture("paint")
    click("Apply","Done")
    painted = export("paint")
    node = ET.fromstring(painted).find(".//{*}path")
    assert node.get("stroke")=="rgb(91,41,191)" and node.get("fill")=="none", node.attrib
    check_close([float(node.get("stroke-width")),float(node.get("opacity"))],[32,128/255])
    assert paths(painted)==paths(before)
    click("Undo")
    assert export()==before
    click("Redo")
    reload()
    assert export()==painted
    load(export("paint-editable",EDITABLE))
    assert export()==painted
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Paint","Fill","Apply","Done")
    fill = ET.fromstring(export()).find(".//{*}path")
    assert fill.get("fill")=="rgb(91,41,191)"
    check_close([float(fill.get("opacity"))],[128/255])
    load(OUTLINE)
    click("Edit")
    page.mouse.click(360,356)
    click("Path","Paint")
    expect(button("Fill")).to_be_disabled()
    click("Cancel","Done")
    print("Passed fill/stroke, opacity, color, width, live preview, undo and editable replay")

    load(ART)
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Symmetric")
    expect(button("Even-odd")).to_be_enabled()
    drag(432,176,435,215)
    capture("tangent")
    click("Done")
    smooth = paths(export("tangent"))[0]
    assert smooth.count("C") == 2, smooth
    coords = numbers(smooth)
    check_close([coords[4]+coords[8],coords[5]+coords[9]],[700,240])
    assert coords[9] > 150
    click("Path","Line","Curve","Delete node","Done")
    removed = paths(export())[0]
    assert removed.count("L")+removed.count("C") == 2
    click("Undo")
    assert paths(export())[0] == smooth
    click("Redo")
    reload()
    assert paths(export())[0] == removed
    load(ART)
    click("Edit")
    page.mouse.click(231,302)
    expect(button("Insert here")).to_be_enabled()
    capture("insert")
    click("Insert here")
    inserted = paths(export("inserted"))[0]
    check_close(numbers(inserted)[2:4],[231,246])
    reload()
    assert paths(export())[0] == inserted
    print("Passed linked handle drag, segment conversion, node deletion, precise split and replay")

    load(ART)
    baseline = export()
    click("Edit")
    drag(350,310,380,340)
    expect(button("Undo")).to_be_disabled()
    drag(265,266,235,230)
    capture("bent")
    bent = export("bent")
    check_close(numbers(paths(bent)[0])[:8],[180,300,196.6666666667,192,253.3333333333,132,350,120])
    click("Undo")
    assert export()==baseline
    click("Redo")
    reload()
    assert export()==bent
    print("Passed edge pull, untouched fill interior, exact undo and replay")

    load(DENSE)
    baseline = export()
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Simplify")
    expect(button("Apply")).to_be_disabled()
    click("Bold · 3 pt")
    expect(button("Original")).to_be_enabled()
    capture("simplify")
    expect_red((125,156,0,49))
    click("Original")
    expect(button("Apply")).to_be_disabled()
    expect_red((125,156,246,255))
    click("Preview","Fine · ¼ pt")
    expect(button("Apply")).to_be_disabled()
    click("Cancel","Done")
    assert export() == baseline
    expect(button("Undo")).to_be_disabled()
    click("Path","Simplify","Bold · 3 pt","Apply","Done")
    reduced = export("simplified")
    check_close(numbers(paths(reduced)[0]),[100,100,300,100,300,280,100,280])
    click("Undo")
    assert export() == baseline
    click("Redo")
    reload()
    assert export() == reduced
    load(export("simplified-editable",EDITABLE))
    assert export() == reduced
    print("Passed simplify preview, original comparison, tolerances, cancel, undo, reload and editable save")

    # Brush selected knots, including a second disjoint tap.
    load(DENSE)
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Simplify","Bold · 3 pt","Brush")
    expect(button("Apply")).to_be_disabled()
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Reduce","Bold · 3 pt","Brush")
    drag(45,269,60,269)
    expect(button("Apply")).to_be_enabled()
    capture("simplify-compact")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    click("Simplify","Bold · 3 pt","Brush")
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        for (const [type,x] of [["pointerdown",225],["pointermove",275],["pointercancel",275]]) {
            canvas.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:43,
                clientX:x,clientY:158,button:0,buttons:1,pressure:.5}));
        }
    }""")
    expect(button("Apply")).to_be_disabled()
    page.mouse.move(125,158)
    page.mouse.down()
    page.mouse.move(175,158)
    expect(button("Apply")).to_be_disabled()
    expect_guide(115,149,70,18,25)
    capture("simplify-brush")
    page.mouse.up()
    expect(button("Apply")).to_be_enabled()
    expect_red((125,156,0,49),(225,156,246,255),(275,156,246,255))
    click("Original")
    expect_red((125,156,246,255))
    click("Preview","Fine · ¼ pt")
    expect(button("Apply")).to_be_disabled()
    click("Bold · 3 pt")
    expect_red((125,156,0,49),(225,156,246,255))
    click("Clear")
    expect(button("Apply")).to_be_disabled()
    click("All nodes")
    expect_red((225,156,0,49))
    click("Brush")
    slider("Simplify radius",0.03)
    drag(125,158,175,158)
    page.mouse.click(275,158)
    expect_red((275,156,0,49),(225,156,246,255))
    click("Apply","Done")
    partial = export("local-fit")
    check_close(numbers(paths(partial)[0]),[100,100,200,100,225,102,250,100,300,100,300,280,100,280])
    reload()
    assert export() == partial
    click("Undo")
    assert export() == baseline
    click("Redo")
    load(export(title=EDITABLE))
    assert export() == partial
    print("Passed selective Simplify, sparse drag, disjoint tap, clear, tolerances and history")

    load(OUTLINE)
    original_curve = paths(export())[0]
    click("Edit")
    page.mouse.click(250,221)
    click("Insert here")
    extra = paths(export())[0]
    assert extra.count("C") == 3
    click("Path","Smart delete")
    capture("smart-delete")
    click("Done")
    repaired = paths(export("refit"))[0]
    check_close(numbers(repaired),numbers(original_curve))
    click("Undo")
    assert paths(export())[0] == extra
    click("Redo")
    reload()
    assert paths(export())[0] == repaired
    click("Edit")
    page.mouse.click(360,356)
    click("Path","Smart delete","Done")
    assert paths(export())[0] == repaired
    click("Undo")
    assert paths(export())[0] == extra
    print("Passed smart deletion, sharp corner refusal without history and reload")

    load(OUTLINE)
    original = paths(export())[0]
    click("Edit")
    page.mouse.click(360,356)
    click("Path","Reverse")
    capture("reverse")
    click("Done")
    reversed_d = paths(export("reverse"))[0]
    check_close(numbers(reversed_d),[820,300,750,220,600,120,540,200,360,300,300,120,200,120,140,300])
    click("Path","Cut")
    expect(button("Cut")).to_be_disabled()
    click("Done")
    cut = export("cut")
    pieces = paths(cut)
    assert len(pieces)==2
    check_close(numbers(pieces[0])[-2:],[360,300])
    check_close(numbers(pieces[1])[:2],[360,300])
    click("Box","Select all")
    capture("join")
    click("Join")
    joined = export("joined")
    assert paths(joined)==[original], paths(joined)
    click("Undo")
    assert export()==cut
    click("Redo")
    reload()
    assert export()==joined
    load(export(title=EDITABLE))
    assert paths(export())==[original]
    print("Passed mixed segment reversal, cut, coincident join, exact undo, cold and editable replay")

    load(ART)
    baseline = export()
    click("Edit")
    page.mouse.click(605,246)
    click("Path","Corners","Bevel","All","Larger corner","Original")
    expect(button("Apply")).to_be_disabled()
    click("Preview","Cancel","Done")
    assert export() == baseline
    click("Path","Corners","All")
    capture("corner-preview")
    click("Apply","Done")
    rounded = export("rounded")
    assert paths(rounded)[1].count("C") == 4
    click("Undo")
    assert export() == baseline
    click("Redo")
    reload()
    assert export() == rounded
    load(export(title=EDITABLE))
    assert export() == rounded
    click("Edit")
    page.mouse.click(350,176)
    click("Path","Corners","Bevel","One","Apply","Done")
    assert paths(export())[0].count("L") == 4
    print("Passed round and bevel preview, single and all corners, cancel, history, cold and editable reopen")

    # Inverted rounds on both sides of a compound, including its seams.
    load(SVG+b'<path fill="#125e98" fill-rule="evenodd" d="M200 100H600V400H200Z M300 175H500V325H300Z"/></svg>')
    original = export()
    click("Edit")
    page.mouse.click(200,156)
    click("Path","Corners","Invert","All")
    expect_red((211,161,250,255),(219,167,17,19),(308,239,17,19),(315,246,250,255))
    click("Original")
    expect_red((208,164,17,19),(308,239,250,255))
    click("Preview")
    capture("inverted")
    click("Apply","Done")
    result = export("inverted")
    assert paths(result)[0].count("C") == 8 and paths(result)[0].count("M") == 2
    reload()
    assert export() == result
    click("Undo")
    assert export() == original
    click("Redo")
    assert export() == result
    print("Passed inverted compound corner preview, winding, undo and recovery")

    # Dragging the corner grip changes the proposal. Tapping a different
    # vertex targets just that vertex, even on a hole.
    click("Undo","Edit")
    page.mouse.click(200,156)
    click("Path","Corners","All")
    drag(228,184,248,204)
    expect_red((595,161,250,255))
    page.evaluate("""() => {
        const c = document.querySelector('canvas')
        for (const [type,x] of [["pointerdown",300],["pointermove",330],["pointercancel",330]])
            c.dispatchEvent(new PointerEvent(type,{pointerType:"pen",pointerId:42,
                clientX:x,clientY:x-69,button:0,buttons:1,pressure:.5}))
    }""")
    expect_red((595,161,250,255))
    click("Original")
    drag(300,231,330,261)
    click("Preview")
    expect_red((595,161,250,255))
    page.mouse.click(300,231)
    expect_red((595,161,17,19))
    capture("corner-grip")
    click("Apply","Done")
    single = export()
    assert paths(single)[0].count("C")==1 and "M300.0 219.0C" in paths(single)[0], paths(single)
    reload()
    assert export()==single
    click("Undo")
    assert export()==original
    print("Passed corner grip, stylus cancellation, comparison, hole retarget and replay")

    rect = SVG+b'<rect x="400" y="256" width="220" height="160" fill="#125e98"/></svg>'
    for actions,at,grip,to in ((("2×",),(288,242),(328,282),(368,322)),
                               (("Layers, layer 1","+90°","Layers, layer 1"),(582,270),(554,298),(534,318))):
        load(rect)
        click(*actions,"Edit")
        page.mouse.click(*at)
        click("Path","Corners")
        drag(*grip,*to)
        capture("corner-turned" if len(actions)>1 else "corner-zoom")
        click("Apply","Done")
        shape = paths(export())[0]
        assert "M400.0 300.0C" in shape, shape
    click("Fit")
    load(rect)
    click("Edit")
    page.mouse.click(400,312)
    click("Path")
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Trim","Invert")
    drag(161,344,177,360)
    expect_red((144,335,245,255))
    capture("corner-compact")
    click("Apply","Done")
    assert paths(export())[0].count("C")==1
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    load(rect)
    click("Edit","Box","Select all")
    drag(500,380,560,400)
    click("Edit","Edit")
    page.mouse.click(460,332)
    click("Path","Corners")
    drag(488,360,508,380)
    click("Apply","Done")
    moved = export()
    assert "M400.0 300.0C" in paths(moved)[0]
    check_close(numbers(next(g.get("transform") for g in ET.fromstring(moved).iter() if g.get("transform"))),[60,20])
    print("Passed corner grips with view rotation, zoom and compact panel")

    # Preserve cubic handles across preview, save and recovery.
    load(CAP)
    cap = export()
    click("Edit","Box","Select all","Mix","Minus Front")
    expect(button("Apply curves")).to_be_enabled()
    expect_red([220,330,25,35],[430,210,245,255],[370,340,245,255])
    click("Original")
    expect(button("Apply curves")).to_be_disabled()
    expect_red([430,210,230,240])
    click("Preview","0.25 pt","Curves")
    expect_red([430,210,245,255])
    capture("keep-curves")
    click("Cancel","Cancel")
    assert export() == cap
    expect(button("Undo")).to_be_disabled()
    click("Mix","Minus Front","Apply curves")
    cut = export("curve-cut")
    assert len(paths(cut)) == 1 and paths(cut)[0].count("C") == 1, paths(cut)
    assert "C200.0 200.0 250.0 175.0 300.0 175.0" in paths(cut)[0], paths(cut)
    click("Undo")
    assert export() == cap
    click("Redo")
    reload()
    assert export() == cut
    load(export(title=EDITABLE))
    assert export() == cut
    load(cut)
    assert paths(export()) == paths(cut)
    discs = (SVG + b'<circle fill="#1c8875" cx="250" cy="230" r="100"/>'
             b'<circle fill="#eb7740" cx="350" cy="230" r="100"/></svg>')
    for operation,loops in (("Union",1),("Intersect",1),("Minus Back",1),("Exclude",2)):
        load(discs)
        click("Edit","Box","Select all","Mix",operation,"Apply curves")
        d, = paths(export())
        assert d.count("M") == loops and d.count("C") >= 4 and "L" not in d, d
    load(discs.replace(b'cx="350"',b'cx="450"'))
    click("Edit","Box","Select all","Mix","Union")
    expect(button("Apply curves")).to_be_disabled()
    click("0.25 pt")
    expect(button("Apply lines")).to_be_visible()
    click("Cancel","Cancel")
    expect(button("Undo")).to_be_disabled()
    load(CAP)
    page.set_viewport_size(dict(width=360,height=700))
    page.wait_for_function("document.querySelector('canvas').width === 360")
    click("Edit","Box","All","Mix","Minus Front")
    for name in ("Curves","0.1 pt","0.25 pt","1 pt","Original","Cancel"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    capture("curve-mix-compact")
    page.get_by_title(re.compile("^Apply( curves)?$")).click()
    assert paths(export()) == paths(cut)
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width === 1024")
    print("Passed curve-preserving Mix, cubic cuts, circles, ambiguous contact and recovery")

    def expect_overlap(left, right):
        page.wait_for_function("""([left,right]) => {
            const ctx = document.querySelector('canvas').getContext('2d');
            return [275,340].every((x,i) =>
                Math.abs(ctx.getImageData(x,255,1,1).data[0]-[left,right][i]) <= 2);
        }""",arg=[left,right])

    load(CAP)
    cap = export()
    click("Edit","Box","Select all","Mix","Union","0.25 pt")
    expect(button("Apply lines")).to_be_enabled()
    expect_red([220,330,230,240],[430,210,230,240])
    click("Original")
    expect_red([220,330,25,35],[430,210,230,240])
    expect(button("Apply lines")).to_be_disabled()
    click("Preview","1 pt","0.1 pt")
    capture("curve-mix")
    click("Cancel","Cancel")
    assert export() == cap
    expect(button("Undo")).to_be_disabled()
    click("Mix","Minus Front")
    expect_red([220,330,25,35],[430,210,245,255],[370,340,245,255])
    click("0.1 pt","Apply lines")
    clipped = export("clipped")
    assert len(paths(clipped)) == 1 and "C" not in paths(clipped)[0]
    assert paths(clipped)[0].count("L") > 10
    click("Undo")
    assert export() == cap
    click("Redo")
    reload()
    assert export() == clipped
    load(export(title=EDITABLE))
    assert export() == clipped
    print("Passed curved Mix preview, precision, cancel, subtraction, undo, cold and editable reopen")

    load(CAP)
    source = export()
    click("Edit","Box","Select all","Mix","Divide")
    expect(button("Apply curves")).to_be_enabled()
    click("1 pt","Curves","Original")
    expect(button("Apply curves")).to_be_disabled()
    click("Preview","Apply curves")
    pieces = export("curve-divide")
    assert len(paths(pieces)) == 3 and sum(d.count("C") for d in paths(pieces)) == 3, paths(pieces)
    click("Undo")
    assert export() == source
    click("Redo")
    reload()
    assert export() == pieces
    load(export(title=EDITABLE))
    assert export() == pieces
    load(SVG + b'<circle fill="#1c8875" cx="300" cy="230" r="140"/>'
         b'<circle fill="#eb7740" cx="310" cy="210" r="55"/></svg>')
    click("Edit","Box","Select all","Mix","Divide","Apply curves")
    nested = paths(export())
    assert sorted(d.count("M") for d in nested) == [1,2] and all("C" in d for d in nested)
    load(CAP)
    click("Edit","Box","Select all","Mix","Divide","0.25 pt")
    expect(button("Apply lines")).to_be_enabled()
    click("1 pt","Original")
    expect(button("Apply lines")).to_be_disabled()
    click("Preview","0.1 pt")
    expect_red([220,330,25,35],[430,210,230,240],[350,310,230,240])
    capture("divide-preview")
    click("Apply lines")
    divided = export()
    assert len(paths(divided)) == 3 and all("C" not in d for d in paths(divided))
    click("Undo")
    assert "C" in paths(export())[0]
    click("Redo")
    reload()
    assert export() == divided
    load(HOLE)
    click("Edit","Box","Select all","Mix","Divide")
    assert sorted(d.count("M") for d in paths(export())) == [1,2]
    expect_red((260,191,235,235),(150,190,28,28))
    load(SVG + b'<path fill="#1c8875" d="M100 100H500V400H100Z"/>'
         b'<path fill="#eb7740" d="M230 50H310V450H230Z"/></svg>')
    before = export()
    click("Edit","Box","Select all","Mix","Divide")
    belt = export("divided")
    assert len(paths(belt)) == 5 and all(d.count("M") == 1 for d in paths(belt))
    expect_red((270,280,235,235),(150,280,28,28),(350,280,28,28))
    click("Undo")
    assert export() == before
    click("Redo")
    reload()
    assert export() == belt
    load(export(title=EDITABLE))
    assert export() == belt
    print("Passed Divide, five separate pieces, nested hole, curves, undo and recovery")

    load(HOLE)
    click("Edit","Box","Select all","Mix","Minus Front")
    punched = export("punched")
    assert len(paths(punched)) == 1 and paths(punched)[0].count("M") == 2
    expect_red((260,191,245,255),(210,191,28,28))
    reload()
    assert export() == punched
    click("Undo")
    assert len(paths(export())) == 2
    click("Redo")
    assert export() == punched
    load(SVG + b'<path fill="#1c8875" d="M100 100H500V400H100Z"/>'
         b'<path fill="#eb7740" d="M230 50H310V450H230Z"/></svg>')
    click("Edit","Box","Select all","Mix","Minus Front")
    belt = export("sliced")
    assert len(paths(belt)) == 1 and paths(belt)[0].count("M") == 2
    expect_red((270,280,245,255),(150,280,28,28),(350,280,28,28))
    load(export(title=EDITABLE))
    assert export() == belt
    click("Edit")
    page.mouse.click(100,156)
    click("Path","Break apart")
    assert len(paths(export())) == 2
    for operation, name, corners in (("Union","union",8),("Intersect","intersect",4),
                                     ("Minus Front","minus-front",6),("Minus Back","minus-back",6),
                                     ("Exclude","exclude",12)):
        load(PAIR)
        before = export()
        click("Edit","Box","Select all","Mix")
        if name == "union":
            capture("combine")
        click(operation)
        expect(button("Path")).to_be_visible()
        result = export(name)
        assert len(paths(result))==1 and len(numbers(paths(result)[0])) == 2*corners, result
        click("Undo")
        assert export()==before
        click("Redo")
        reload()
        assert export()==result
        load(export(title=EDITABLE))
        assert export()==result
    print("Passed all five polygon operations, holes and separate pieces, undo, cold and editable replay")

    load(STACK)
    original = paths(export())
    click("Edit","Box")
    drag(87,143,211,269)
    expect(button("Apply · 1")).to_be_visible()
    click("Align","Raise")
    expect_overlap(28,55)
    click("Lower")
    expect_overlap(235,55)
    click("Front")
    expect_overlap(28,28)
    capture("stack")
    click("Back","Front","Done","Clear")
    stacked = export("stacked")
    assert paths(stacked)==[original[1],original[2],original[0]]
    click("Undo")
    assert paths(export()) == original
    click("Redo")
    reload()
    assert export() == stacked
    load(export(title=EDITABLE))
    assert export() == stacked
    print("Passed all four stack commands, overlap colors, retained selection, undo and both reopen paths")

    # Two selected objects each have a different immediate neighbor.
    # The intervening paint positions must remain in exactly the same order.
    gap = b"".join(
        f'<path fill="#3757AA" d="M {x} 490 h 1 v 8 h -1 Z"/>'.encode()
        for x in range(600,856)
    )
    second = PAIR[len(SVG):].replace(b"100 100",b"105 100").replace(b"550 350",b"545 350")
    load(PAIR.removesuffix(b"</svg>")+gap+second)
    original = paths(export())
    assert len(original)==260 and len(set(original))==260
    click("Edit","Box")
    drag(87,143,211,269)
    expect(button("Apply · 2")).to_be_visible()
    click("Align","Raise","Lower","Raise","Done","Clear")
    stacked = export("stack-distant")
    assert paths(stacked)==[original[1],original[0],*original[2:-2],original[-1],original[-2]]
    click("Undo")
    assert paths(export())==original
    click("Redo")
    reload()
    assert export()==stacked
    load(export(title=EDITABLE))
    assert export()==stacked
    print("Passed separated stack steps, selection tracking, neighbor order and replay")

    load(ART)
    click("Edit","Box")
    drag(160,150,535,470)
    expect(button("Apply · 1")).to_be_visible()
    click("Add")
    drag(585,200,695,350)
    expect(button("Apply · 2")).to_be_visible()
    click("Select all")
    expect(button("Apply · 3")).to_be_visible()
    click("Subtract")
    drag(585,200,695,350)
    expect(button("Apply · 2")).to_be_visible()
    click("Add")
    drag(585,200,695,350)
    expect(button("Apply · 3")).to_be_visible()
    click("Align","Vertical","Bottom","Horizontal","Equal gaps")
    capture("equal-gaps")
    click("Done","Clear")
    expect(button("Align")).to_be_hidden()
    arranged = export("arranged")
    transforms = [g.get("transform") for g in ET.fromstring(arranged).iter() if g.get("transform")]
    # New x spans [180,520], [590,655], [725,840]. All bottom edges at 450.
    assert len(transforms)==2 and all(t.startswith("translate(") for t in transforms)
    check_close(numbers(transforms[0]),[0,60])
    check_close(numbers(transforms[1]),[-15,180])
    reload()
    assert export() == arranged
    print("Passed additive and subtractive box selection, bottom alignment, equal gaps and replay")

    load(ART)
    click("Edit","Box","Select all","Align","Key object")
    expect(button("Left")).to_be_disabled()
    page.mouse.click(65,100)
    expect(button("Left")).to_be_disabled()
    page.mouse.click(635,280)
    expect(button("Left")).to_be_enabled()
    expect(button("Space centers")).to_be_disabled()
    click("Vertical","Bottom","Horizontal","More gap")
    capture("key")
    click("Gap 17","Done")
    keyed = export("key")
    transforms = [numbers(g.get("transform")) for g in ET.fromstring(keyed).iter() if g.get("transform")]
    assert len(transforms)==2
    check_close(transforms[0],[68,-120])
    check_close(transforms[1],[-38,-180])
    click("Undo")
    transforms = [numbers(g.get("transform")) for g in ET.fromstring(export()).iter() if g.get("transform")]
    check_close(transforms[0],[0,-120])
    check_close(transforms[1],[0,-180])
    click("Redo")
    reload()
    assert export()==keyed
    print("Passed tap for key object, fixed distances on both sides, one undo and replay")

    load(OUTLINE)
    original = export()
    click("Edit","Box","Select all","Transform","Stretch")
    expect(button("Apply")).to_be_disabled()
    expect(button("Copy")).to_be_disabled()
    click("Flip Y","Slant X")
    slider("Shear in degrees",0.75)
    click("Reset shear","Reset Y")
    expect(button("Apply")).to_be_disabled()
    click("Cancel")
    assert export()==original
    click("Transform","Stretch","Flip X")
    slider("X scale in percent",0)
    page.mouse.click(360,356)
    expect(button("Recenter")).to_be_enabled()
    capture("stretch")
    click("Apply")
    stretched = export("stretched")
    check_close(numbers(paths(stretched)[0]),[415,300,400,120,375,120,360,300,315,200,300,120,262.5,220,245,300])
    assert float(ET.fromstring(stretched).find(".//{*}path").get("stroke-width"))==6
    click("Undo")
    assert export()==original
    click("Redo")
    reload()
    assert export()==stretched
    click("Edit","Box","Select all","Transform","Stretch","Flip Y","Slant X")
    page.mouse.click(360,356)
    button("Shear in degrees").fill("0.75")
    click("Copy")
    copies = paths(export())
    assert len(copies)==2 and copies[0]==paths(stretched)[0]
    copy = numbers(copies[1])
    check_close(copy[:4],[415,300+55/math.sqrt(3),400,480+40/math.sqrt(3)])
    click("Undo")
    assert export()==stretched
    print("Passed axis stretch, reflection, pivot, vertical shear, copy, weight, undo and recovery")

    load(OUTLINE)
    initial = export()
    click("Edit","Box","Select all","Transform")
    expect(button("Recenter")).to_be_disabled()
    page.mouse.click(360,356)
    click("Recenter")
    expect(button("Recenter")).to_be_disabled()
    page.mouse.click(360,356)
    click("½×","Scale strokes")
    capture("transform-pivot")
    click("Cancel")
    assert export()==initial
    click("Transform","½×","Scale strokes")
    page.mouse.click(360,356)
    click("Apply")
    expect(button("Apply · 1")).to_be_visible()
    transformed = export("rotated")
    assert len(paths(transformed))==1
    check_close(numbers(paths(transformed)[0]),[360,190,450,220,450,270,360,300,410,390,450,420,400,495,360,530])
    assert float(ET.fromstring(transformed).find(".//{*}path").get("stroke-width"))==12
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==transformed
    click("Edit")
    page.mouse.click(360,356)
    click("Transform","Copy")
    assert len(paths(export()))==2
    print("Passed arbitrary pivot, recenter, width policy, cancel, apply, copy, undo and replay")

    # Two unequal motifs rotate around their own painted centers.
    pair_art = (SVG+b'<path fill="#2a8650" d="M160 120H240L160 160Z"/>'
                    b'<path fill="#c44929" d="M600 180H720L600 260Z"/></svg>')
    load(pair_art)
    initial = export()
    click("Edit","Box","Select all","Transform")
    expect(button("Each object")).to_have_attribute("aria-pressed","false")
    page.mouse.click(450,246)
    expect(button("Recenter")).to_be_enabled()
    click("Each object")
    expect(button("Recenter")).to_be_disabled()
    page.mouse.click(550,325)
    expect_guide(217,160,6,70,35)
    expect_guide(697,222,6,105,50)
    capture("each-rotate")
    click("Grid","Stretch")
    expect(button("Each object")).to_have_attribute("aria-pressed","true")
    click("Each object")
    expect_guide(445,241,10,10,8)
    click("Each object","Flip X")
    click("Copy")
    copies = paths(export())
    assert len(copies)==4 and copies[:2]==paths(initial)
    check_close(numbers(copies[2]),[240,120,160,120,240,160])
    check_close(numbers(copies[3]),[720,180,600,180,720,260])
    click("Undo")
    assert export()==initial
    load(pair_art)
    click("Edit","Box","Select all")
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Transform","Stretch","Each object","Flip X")
    for label in ("Stretch","Each object","Flip X","Cancel","Copy","Apply"):
        expect(button(label)).to_be_in_viewport()
    capture("each-compact")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    click("Transform","Each object","½×","Apply")
    result = export("each-applied")
    turns = paths(result)
    check_close(numbers(turns[0]),[210,120,210,160,190,120])
    check_close(numbers(turns[1]),[680,190,680,250,640,190])
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    print("Passed Transform Each preview, distinct centers, shared pivot retention, flip, copy, scale, apply and replay")

    # Rotate the same painted corners that the ghost uses, even after switching modes.
    load(pair_art)
    initial = export()
    click("Edit","Box","Select all","Transform")
    page.mouse.click(450,246)
    click("Each object","X · Center","Y · Middle")
    expect_guide(157,182,6,68,35)
    expect_guide(597,242,6,105,50)
    capture("each-top-left")
    click("X · Left","Y · Top","Stretch","Each object")
    expect_guide(445,241,10,10,8)
    click("Each object","Rotate")
    expect(button("X · Right")).to_be_visible()
    expect(button("Y · Bottom")).to_be_visible()
    expect_guide(277,142,6,68,35)
    click("Copy")
    copies = paths(export())
    assert len(copies)==4 and copies[:2]==paths(initial)
    check_close(numbers(copies[2]),[280,80,280,160,240,80])
    check_close(numbers(copies[3]),[800,140,800,260,720,140])
    click("Undo")
    assert export()==initial
    load(pair_art)
    click("Edit","Box","Select all","Transform","Each object","Y · Middle","Recenter")
    expect(button("Recenter")).to_be_disabled()
    click("X · Center","Y · Middle","Apply")
    result = export()
    turns = paths(result)
    check_close(numbers(turns[0]),[160,120,160,200,120,120])
    check_close(numbers(turns[1]),[600,180,600,300,520,180])
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==result
    print("Passed per-object corner preview, shared pivot, copy, recenter, apply and recovery")

    # The left pivot includes half of a round stroke's width on each object.
    stroked_pair = pair_art.replace(b'<path ',b'<path stroke="#441100" stroke-width="10" '
                                  b'stroke-linejoin="round" stroke-linecap="round" ')
    load(stroked_pair)
    initial = export()
    click("Edit","Box","Select all","Transform","Stretch","Each object","X · Center","Flip X","Apply")
    mirrored = export()
    turns = paths(mirrored)
    check_close(numbers(turns[0]),[150,120,70,120,150,160])
    check_close(numbers(turns[1]),[590,180,470,180,590,260])
    click("Undo")
    assert export()==initial
    click("Redo")
    reload()
    assert export()==mirrored
    print("Passed painted-edge flip and replay with round outlines")

    # Recall just the applied settings on fresh geometry, even after cancelling another draft.
    load(pair_art)
    initial = export()
    click("Edit","Box","Select all","Transform")
    expect(button("Recall")).to_have_count(0)
    click("Stretch","Each object","X · Center","Flip X","Apply")
    first = export()
    check_close(numbers(paths(first)[0]),[160,120,80,120,160,160])
    click("Transform","½×","Cancel","Transform","Recall")
    expect(button("Flip X")).to_have_attribute("aria-pressed","true")
    expect(button("X · Left")).to_be_visible()
    expect_guide(77,182,6,29,12)
    capture("recall-anchored")
    click("Copy")
    copies = paths(export())
    assert len(copies)==4 and copies[:2]==paths(first)
    check_close(numbers(copies[2]),[0,120,80,120,0,160])
    check_close(numbers(copies[3]),[360,180,480,180,360,260])
    click("Undo")
    assert export()==first

    # Recall follows each new selection unless the user picked an absolute pivot.
    load(pair_art)
    click("Edit","Box")
    expect(button("Select all")).to_be_visible()
    drag(125,155,265,245)
    click("Transform","½×","Scale strokes","Apply")
    drag(550,205,750,350)
    click("Transform","Recall")
    expect(button("Keep widths")).to_be_visible()
    click("Apply")
    turned = paths(export())
    check_close(numbers(turned[0]),[210,120,210,160,190,120])
    check_close(numbers(turned[1]),[680,190,680,250,640,190])
    load(pair_art)
    click("Edit","Box","Select all","Transform")
    page.mouse.click(400,256)
    click("Apply","Transform","Recall")
    expect_guide(395,251,10,10,8)
    click("Apply")
    twice = export()
    check_close(numbers(paths(twice)[0]),[640,280,560,280,640,240])
    check_close(numbers(paths(twice)[1]),[200,220,80,220,200,140])
    reload()
    assert export()==twice
    click("Edit","Box","Select all","Transform")
    expect(button("Recall")).to_have_count(0)
    click("Cancel")
    print("Passed recall on new geometry, canceled draft, stroke policy, custom pivot and reload reset")

    # Recall the mirror line, then use a painted corner on a single object.
    one_triangle = SVG+b'<path fill="#2a8650" d="M160 120H240L160 160Z"/></svg>'
    load(one_triangle)
    initial = export()
    click("Edit","Box","Select all","Transform","Mirror","Right","Apply")
    click("Transform","Recall")
    expect(button("Mirror")).to_have_attribute("aria-pressed","true")
    click("Apply")
    assert export()==initial
    click("Transform","Anchor","Y · Middle","Apply")
    first = export()
    check_close(numbers(paths(first)[0]),[200,80,200,160,160,80])
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    click("Transform","Recall")
    expect(button("Anchor")).to_have_attribute("aria-pressed","true")
    expect(button("Y · Top")).to_be_in_viewport()
    capture("recall-compact")
    click("Apply")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    second = export()
    check_close(numbers(paths(second)[0]),[180,100,100,100,180,60])
    click("Undo")
    assert export()==first
    click("Redo")
    reload()
    assert export()==second
    print("Passed mirror axis recall and a new single-object pivot at compact width")

    # Chain copies around a point on the page, one undo step per gesture.
    load(one_triangle)
    click("Edit","Box","Select all")
    expect(button("Transform")).to_be_enabled()
    page.keyboard.press("t")
    expect(button("Undo")).to_be_disabled()
    click("Transform")
    page.mouse.click(320,316)
    click("Copy")
    expect(button("Copy again")).to_be_enabled()
    capture("again-copy")
    click("Copy again")
    three = export()
    around = paths(three)
    assert len(around)==3
    check_close(numbers(around[1]),[460,100,460,180,420,100])
    check_close(numbers(around[2]),[480,400,400,400,480,360])
    expect(button("Copy again")).to_be_enabled()
    page.keyboard.press("t")
    four = export()
    assert paths(four)[:3]==around and len(paths(four))==4
    check_close(numbers(paths(four)[3]),[180,420,180,340,220,420])
    click("Undo")
    assert export()==three
    click("Redo")
    reload()
    assert export()==four
    click("Edit","Box","Select all")
    expect(button("Transform")).to_be_visible()
    expect(button("Copy again")).to_have_count(0)
    page.keyboard.press("t")
    assert export()==four

    # Apply Again uses the current selection. Modal drafts suppress shortcuts.
    load(pair_art)
    click("Edit","Box")
    expect(button("Select all")).to_be_enabled()
    drag(125,155,265,245)
    click("Transform","Anchor","X · Center","Apply")
    expect(button("Apply again")).to_be_enabled()
    drag(550,205,750,350)
    click("Transform","½×")
    page.keyboard.press("t")
    click("Cancel")
    expect(button("Apply again")).to_be_enabled()
    page.keyboard.press("t")
    result = paths(export())
    assert len(result)==2
    check_close(numbers(result[0]),[180,140,180,220,140,140])
    check_close(numbers(result[1]),[640,220,640,340,560,220])
    click("Undo")
    check_close(numbers(paths(export())[1]),[600,180,720,180,600,260])
    click("Select all","Apply again")
    expect(button("Apply again")).to_be_enabled()
    page.set_viewport_size(dict(width=320,height=700))
    page.wait_for_function("document.querySelector('canvas').width===320")
    expect(button("Again")).to_have_count(0)
    expect(button("Transform")).to_be_in_viewport()
    click("Transform","Recall")
    expect(button("Each object")).to_have_attribute("aria-pressed","true")
    click("Cancel")
    page.set_viewport_size(dict(width=1024,height=768))
    page.wait_for_function("document.querySelector('canvas').width===1024")
    print("Passed chained copies, T shortcut, undo & reload, fresh selection and compact Recall")

    # More objects than Copy permits, within the existing point budget.
    row = 80
    count = 4800
    dense = SVG+b''.join(
        f'<path d="M{20+i%row*12} {10+i//row*10}h8v4z"/>'.encode()
        for i in range(count))+b'</svg>'
    load(dense)
    initial = export()
    assert len(paths(initial)) == count
    click("Edit","Box","Select all")
    expect(button("Select all")).to_be_enabled()
    expect(button("Duplicate")).to_be_disabled()
    expect(button("Transform")).to_be_visible()
    click("Transform")
    for name in ("Copy","Grid","Radial"):
        expect(button(name)).to_be_disabled()
    click("Each object")
    expect(page.get_by_text("Preview 128 of 4800",exact=True)).to_be_visible()
    capture("large-apply")
    click("Apply")
    first = export()
    expect(button("Apply again")).to_be_enabled()
    click("Apply again")
    second = export()
    once, twice = paths(first), paths(second)
    assert len(once)==len(twice)==count
    for i in range(count):
        x,y = 20+i%row*12,10+i//row*10
        check_close(numbers(once[i]),[x+6,y-2,x+6,y+6,x+2,y+6])
        check_close(numbers(twice[i]),[x+8,y+4,x,y+4,x,y])
    click("Undo")
    assert export()==first
    click("Undo")
    assert export()==initial
    click("Redo","Redo")
    reload()
    assert export()==second
    print("Passed Apply and Again on 4800 objects, disabled copy modes, both undos and cold replay")

    # Preview a bounded sample, then transform even the objects between samples.
    row = 64
    count = row*row
    dots = SVG+b''.join(
        f'<path d="M{20+i%row*15} {10+i//row*10}h8v4z"/>'.encode()
        for i in range(count))+b'</svg>'
    load(dots)
    first = export()
    click("Edit","Box","Select all","Transform","Each object")
    expect(page.get_by_text("Preview 128 of 4096",exact=True)).to_be_visible()
    capture("each-dense")
    click("Apply")
    full = export()
    turned = paths(full)
    assert len(turned) == count
    for i, path in enumerate(turned):
        x,y = 20+i%row*15,10+i//row*10
        check_close(numbers(path),[x+6,y-2,x+6,y+6,x+2,y+6])
    click("Undo")
    assert export()==first
    click("Redo")
    reload()
    assert export()==full
    print("Passed bounded preview, every one of 4096 rotations, one undo and recovery")

    # Reflect a motif around its whole painted bounds or a line through the page.
    wing = SVG+b'<path fill="#1C8875" d="M400 280H440L400 320Z"/></svg>'
    for side, points in (("",[480,280,440,280,480,320]),
                         ("Left",[400,280,360,280,400,320]),
                         ("Top",[400,280,440,280,400,240]),
                         ("Bottom",[400,360,440,360,400,320])):
        load(wing)
        initial = export()
        click("Edit","Box","Select all","Transform","Mirror")
        if side:
            click(side)
        click("Copy")
        pair = paths(export())
        assert len(pair)==2 and pair[0] == paths(initial)[0]
        check_close(numbers(pair[1]),points)
        click("Undo")
        assert export()==initial

    painted = (SVG+b'<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="400" y1="150" x2="550" y2="150">'
               b'<stop offset="0" stop-color="#ED6240"/><stop offset="1" stop-color="#4C32BA"/></linearGradient></defs>'
               b'<path fill="url(#g)" fill-rule="evenodd" d="M400 120C450 90 510 110 550 220L400 200Z M420 140H460V170H420Z"/>'
               b'<path fill="none" stroke="#175842" stroke-width="8" stroke-linecap="round" stroke-linejoin="round" d="M478 165Q510 175 510 185"/></svg>')
    load(painted)
    initial = export()
    click("Edit","Box","Select all","Transform","Mirror","45°","Page")
    expect_guide(507,377,10,10,8)
    page.mouse.click(300,306)
    expect_guide(295,301,10,10,8)
    click("Radial","Mirror")
    expect_guide(295,301,10,10,8)
    capture("mirror-selection")
    click("Copy")
    result = export("mirror-wing")
    pair = paths(result)
    assert len(pair)==4 and pair[:2]==paths(initial)
    for original, reflected in zip(pair[:2],pair[2:]):
        values = numbers(original)
        check_close(numbers(reflected),[n for x,y in zip(values[::2],values[1::2]) for n in (y+50,x-50)])
    gradients = ET.fromstring(result).findall(".//{*}linearGradient")
    assert len(gradients)==2
    check_close([float(gradients[1].get(k)) for k in ("x1","y1","x2","y2")],[200,350,200,500])
    reload()
    assert export()==result
    click("Undo")
    assert export()==initial
    click("Redo")
    load(export(title=EDITABLE))
    assert export()==result
    click("Edit")
    page.mouse.click(170,406)
    click("Delete selection")
    assert len(paths(export()))==3

    load(wing)
    initial = export()
    click("Edit","Box","Select all","Transform","Mirror","135°","90°","Center")
    expect_guide(415,351,10,10,8)
    nib_value("Mirror axis in degrees",0.25)
    click("Decrease angle","Increase angle","Increase angle","Apply")
    changed = export()
    assert len(paths(changed))==1
    c,s = math.cos(math.radians(92)), math.sin(math.radians(92))
    check_close(numbers(paths(changed)[0]),[v for x,y in ((-20,-20),(20,-20),(-20,20))
                                          for v in (420+x*c+y*s,300+x*s-y*c)])
    reload()
    assert export()==changed
    click("Undo")
    assert export()==initial
    click("Redo")
    assert export()==changed

    load(painted)
    page.set_viewport_size(dict(width=360,height=780))
    click("Edit","Box","All","Transform","Mirror","Right","0°")
    expect(button("Decrease angle")).to_be_disabled()
    for name in ("Mirror","Along","Left","Bottom","90°","Increase angle","Center","Page","Apply","Copy"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    capture("mirror-selection-compact")
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed mirror edges, placement, angle, stroke and gradient reflection, independent edit and replay")

    # Pick an independent radial center. Open sweeps include both ends.
    pointer = SVG + b'<path fill="#1C8875" d="M400 280H440L400 320Z"/></svg>'
    for ccw in (False,True):
        load(pointer)
        initial = export()
        click("Edit","Box","Select all","Transform","Radial")
        expect(button("Page center")).to_be_disabled()
        page.mouse.click(300,356)
        expect_guide(295,351,10,10,8)
        click("Page center")
        expect_guide(295,351,10,10,0)
        expect_guide(507,377,10,10,8)
        page.mouse.click(300,356)
        click(*(["Fewer repeats"]*5))
        expect(button("Fewer repeats")).to_be_disabled()
        nib_value("Radial sweep in degrees",0.5)
        if ccw:
            click("Clockwise")
        click("Grid","Radial")
        expect(button("CCW" if ccw else "Clockwise")).to_be_visible()
        capture("fan-preview")
        click("Copy")
        expect(button("Undo")).to_be_enabled()
        result = export("fan-ccw" if ccw else "fan-cw")
        fan = paths(result)
        assert len(fan) == 3
        check_close(numbers(fan[1])[:2],[280,200] if ccw else [320,400])
        check_close(numbers(fan[2])[:2],[200,320])
        reload()
        assert export() == result
        click("Undo")
        assert export() == initial
        click("Redo")
        load(export(title=EDITABLE))
        assert export() == result
        click("Edit")
        page.mouse.click(190,366)
        click("Delete selection")
        assert paths(export()) == fan[:2]
    load(pointer)
    click("Edit","Box","Select all","Transform","Radial","Turn copies")
    page.mouse.click(420,356)
    expect(button("Copy")).to_be_disabled()
    page.mouse.click(300,356)
    click(*(["Fewer repeats"]*5))
    nib_value("Radial sweep in degrees",0.25)
    expect_guide(295,351,10,10,8)
    click("Copy")
    expect(button("Undo")).to_be_enabled()
    upright = paths(export("fan-upright"))
    assert len(upright) == 3
    for path, delta in zip(upright,[(120,0),(60*math.sqrt(2),)*2,(0,120)]):
        dx, dy = delta
        check_close(numbers(path),[280+dx,280+dy,320+dx,280+dy,280+dx,320+dy])
    load(pointer)
    page.set_viewport_size(dict(width=360,height=780))
    click("Edit","Box","All","Transform","Radial","Clockwise","Turn copies")
    nib_value("Radial sweep in degrees",0.5)
    page.mouse.click(135,380)
    for name in ("Page center","CCW","Upright","Full circle","Fewer repeats","Copy"):
        expect(button(name)).to_be_in_viewport()
        assert button(name).bounding_box()["width"] >= 44
    expect(button("Page center")).to_be_enabled()
    capture("fan-compact")
    click("Full circle","Page center")
    expect(button("Full circle")).to_be_disabled()
    expect(button("Page center")).to_be_disabled()
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed radial pivot, reset, half circles, direction, upright, compact cancel and independent copies")

    # Mirror the entire motif and offset alternate pitches.
    triangle = SVG + b'<path fill="#1C8875" d="M100 100H180L100 160Z"/></svg>'
    load(triangle)
    original = export()
    click("Edit","Box","Select all","Transform","Grid","Straight","Flip rows","Flip cols","Cols X")
    expect_guide(325,205,110,106,40)
    capture("brick-preview")
    click("Radial","Grid")
    for title in ("Brick rows","Rows X","Cols Y"):
        expect(button(title)).to_be_visible()
    click("Cancel")
    expect_guide(325,205,110,106,0)
    expect(button("Undo")).to_be_disabled()
    click("Transform","Grid","Straight","Flip rows","Flip cols","Cols X","Copy")
    expect(button("Undo")).to_be_enabled()
    repeated = export("brick-flip")
    assert len(paths(repeated)) == 6
    for path, start in zip(paths(repeated),[(100,100),(196,160),(292,100),(228,172),(324,232),(420,172)]):
        check_close(numbers(path)[:2],start)
    click("Undo")
    assert export() == original
    click("Redo")
    reload()
    assert export() == repeated
    load(export(title=EDITABLE))
    assert export() == repeated
    click("Edit")
    page.mouse.click(405,240)
    click("Delete selection")
    assert paths(export()) == paths(repeated)[:-1]
    click("Undo")
    assert export() == repeated
    load(triangle)
    page.set_viewport_size(dict(width=360,height=780))
    click("Edit","Box","All","Transform","Grid","Straight","Brick rows","Flip rows","Rows X","Rows Y","Flip cols")
    for title in ("Brick cols","Rows XY","Cols X"):
        expect(button(title)).to_be_in_viewport()
        assert button(title).bounding_box()["width"] >= 44
    capture("brick-compact")
    click("Fewer columns","Fewer columns")
    expect(button("Flip cols")).to_be_disabled()
    click("Straight","More columns","Fewer rows")
    expect(button("Flip rows")).to_be_disabled()
    click("Straight","Flip cols","Copy")
    expect(button("Undo")).to_be_enabled()
    column = paths(export())
    assert len(column) == 2
    check_close(numbers(column[1])[:2],[276,136])
    page.set_viewport_size(dict(width=1024,height=768))
    print("Passed staggered repeat, flips, cancel, undo, replay, independent copies and compact controls")

    load(LEAF)
    click("Edit","Box","Select all","Transform","Grid","More rows","More columns")
    expect_guide(405,145,110,105,101)
    capture("grid-preview")
    click("Cancel")
    expect(button("Undo")).to_be_disabled()
    expect(button("Grid")).to_be_hidden()
    expect_guide(405,145,110,105,0)
    capture("cancel")
    click("Transform","Grid","More rows","More columns","Copy")
    expect(button("Grid")).to_be_hidden()
    expect(button("Undo")).to_be_enabled()
    capture("grid")
    repeated = export("grid")
    copies = paths(repeated)
    assert len(copies)==12
    for i,copy in enumerate(copies):
        assert copy.count("C")==1 and copy.endswith("Z")
        check_close(numbers(copy)[:1],[130+96*(i%4)])
        assert numbers(copy)[1] == numbers(copies[4*(i//4)])[1]
    click("Undo")
    assert len(paths(export()))==1
    click("Redo")
    reload()
    assert export()==repeated
    load(export("editable",EDITABLE))
    assert paths(export())==copies
    page.set_viewport_size(dict(width=370,height=800))
    click("Edit","Box","All","Transform","Grid")
    for title in ("Cancel","Copy","Fewer columns","More rows"):
        expect(button(title)).to_be_in_viewport()
    capture("compact-grid")
    click("Cancel","Align","Page","Center")
    capture("compact-align")
    click("Done")
    expect(button("Undo")).to_be_enabled()
    print("Passed grid preview, cancel, single undo, redo, reload, editable SVG and narrow layout")
    assert not errors, errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine",choices=("chrome","chromium","webkit","firefox"),default="chromium")
    parser.add_argument("--page",type=Path,default=Path("output/vector/web/index.html"))
    parser.add_argument("--evidence",type=Path)
    args = parser.parse_args()
    if args.evidence:
        args.evidence.mkdir(parents=True,exist_ok=True)
    with sync_playwright() as pw:
        browser = (pw.chromium.launch(channel="chrome") if args.engine=="chrome"
                   else getattr(pw,args.engine).launch())
        print(args.engine,browser.version)
        exercise(browser.new_page(viewport=dict(width=1024,height=768)),args)
        browser.close()
