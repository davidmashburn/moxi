"""Count background repaints through live Canvas calls in an isolated profile."""
import re
import argparse
import xml.etree.ElementTree as ET
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

from vector_workflows import FILES, SVG, PLAIN


def check_tile_edges(page):
    # A half-pixel translation places device centers exactly on a diagonal
    # tile edge. Use contrasting outer columns to catch sampling wraparound.
    page.set_content('<canvas width="200" height="200"></canvas>')
    src = Path("native/hosts/web-canvas/canvas.js").read_text()
    page.add_script_tag(content=src.split("\nrun().catch")[0])
    samples = page.evaluate("""() => {
        const data=new Uint8Array(64*64*4);
        const painter=createPainter(null,null,{memory:data});
        const ctx=document.querySelector("canvas").getContext("2d");
        ctx.setTransform(1,1,-1,1,0.5,0.5);
        for(let tile=0;tile<2;tile++) {
            for(let i=0;i<64*64;i++) {
                data[4*i]=tile ? 32 : 224;
                data[4*i+3]=((i%64===0 && !tile) || (i%64===63 && tile)) ? 0 : 128;
            }
            painter.bitmap_tile(0,data.length,64,64,64*tile,0,64*(tile+1),64);
        }
        return Array.from({length:60},(_,i)=>
            [...ctx.getImageData(62-i,66+i,1,1).data]);
    }""")
    assert all(a == 128 and (abs(r-224)<=2 or abs(r-32)<=2)
               for r,g,b,a in samples), samples[:5]
    # At each orientation, compare partial replacement (including erased
    # samples) with an independent full redraw onto a transparent target.
    for matrix in [[1.5,0,0,1.5,0,0],[0.75,0,0,0.75,0.35,0.5],[0,1.5,-1.5,0,128.5,1],
                   [1,1,-1,1,0.5,0.5],[.48,-.32,.32,.48,32,66]]:
        result = page.evaluate("""matrix => {
            const data=new Uint8Array(64*64*4);
            const painter=createPainter(null,null,{memory:data});
            const ctx=document.querySelector("canvas").getContext("2d");
            function reset() {
                ctx.resetTransform();
                ctx.clearRect(0,0,200,200);
                ctx.setTransform(...matrix);
            }
            function tile(i,changed,replace) {
                for (let j=0;j<4096;j++) {
                    data[4*j]=changed?16:224;
                    data[4*j+1]=i?100:200;
                    data[4*j+3]=changed?(j%3?64:0):128;
                }
                painter.bitmap_tile(0,data.length,64,64,64*i,0,64*(i+1),64,replace);
            }
            reset();
            tile(0,false,false);
            tile(1,false,false);
            tile(0,true,true);
            const live=ctx.getImageData(0,0,200,200).data;
            reset();
            tile(0,true,false);
            tile(1,false,false);
            const cold=ctx.getImageData(0,0,200,200).data;
            return cold.findIndex((v,i)=>v!==live[i]);
        }""",matrix)
        assert result == -1, (matrix,result)
    # The 16x16 source tiles occupy only four device samples. Count actual
    # transfers and compare coverage before and after a transparent refresh.
    uploads = page.evaluate("""() => {
        const data=new Uint8Array(64*64*4);
        const painter=createPainter(null,null,{memory:data});
        const ctx=document.querySelector("canvas").getContext("2d");
        ctx.canvas.width=240;
        ctx.canvas.height=200;
        const proto=CanvasRenderingContext2D.prototype, put=proto.putImageData;
        let transfers=0;
        proto.putImageData=function(...args) {
            transfers++;
            return put.apply(this,args);
        };
        try {
            const results=[];
            for (const m of [[1,0,0,1,5,6],[-1,0,0,1,7,6],[0,1,-1,0,7,6],
                             [1,0,0,1,-2,6],[0,-1,1,0,5,202],[1,1,-1,1,244,6],
                             [0,1,-1,0,222,6],[1,0,0,1,239,6]]) {
                ctx.resetTransform();
                ctx.clearRect(0,0,240,200);
                ctx.setTransform(...m);
                ctx.scale(1/512,1/512);
                for (const erase of [false,true]) {
                    transfers=0;
                    data.fill(erase?0:255);
                    for (let j=0;j<16;j++) for (let i=0;i<16;i++)
                        painter.bitmap_tile(0,data.length,64,64,i*64,j*64,(i+1)*64,(j+1)*64,erase);
                    const pixels=ctx.getImageData(0,0,240,200).data, coverage=[];
                    for (let i=3;i<pixels.length;i+=4) if (pixels[i]) coverage.push(i>>2);
                    results.push([transfers,coverage]);
                }
            }
            return results;
        } finally {
            proto.putImageData=put;
        }
    }""")
    four = [1445,1446,1685,1686]
    expected = [[4,four],[4,[]]]*3 + [[0,[]]]*6
    expected += [[4,[1660,1661,1900,1901]],[4,[]],[2,[1679,1919]],[2,[]]]
    assert uploads == expected, uploads
    # Adjacent magnified texels must stay distinct, including exact ties.
    # Encode the source column and row as independent, opaque channels.
    mismatch = page.evaluate("""() => {
        const data=new Uint8Array(64*64*4);
        const painter=createPainter(null,null,{memory:data});
        const ctx=document.querySelector("canvas").getContext("2d");
        for (const width of [64,65,72,80,83,96,120,155,259,296]) {
            const height=width+1;
            ctx.canvas.width=2*width+2;
            ctx.canvas.height=height+2;
            for (const refresh of [false,true]) {
                for (let tile=0;tile<2;tile++) {
                    for (let i=0;i<4096;i++) {
                        data[4*i]=4*(i%64);
                        data[4*i+1]=4*(i>>6);
                        data[4*i+2]=tile ? 128 : refresh ? 255 : 0;
                        data[4*i+3]=255;
                    }
                    painter.bitmap_tile(0,data.length,64,64,1+tile*width,1,
                                        1+(tile+1)*width,1+height,refresh);
                    if (refresh) break; // Neighbor stays intact.
                }
                const pixels=ctx.getImageData(0,0,2*width+2,height+2).data;
                for (let j=-1;j<=height;j++) for (let i=-1;i<=2*width;i++) {
                    const k=4*((j+1)*(2*width+2)+i+1);
                    if (j<0 || i<0 || j===height || i===2*width) {
                        if (pixels[k+3]) return [width,refresh,i,j,"outside"];
                        continue;
                    }
                    const red=4*Math.floor((i%width+.5)*64/width);
                    const green=4*Math.floor((j+.5)*64/height);
                    const blue=i>=width ? 128 : refresh ? 255 : 0;
                    if (pixels[k]!==red || pixels[k+1]!==green ||
                        pixels[k+2]!==blue || pixels[k+3]!==255)
                        return [width,refresh,i,j,red,green,blue,...pixels.slice(k,k+4)];
                }
            }
        }
        return null;
    }""")
    assert mismatch is None, mismatch
    # At 100.78%, adjacent tiles alternate between 65 and 64 columns.
    surfaces = page.evaluate("""() => {
        const data=new Uint8Array(64*64*4);
        const painter=createPainter(null,null,{memory:data});
        const ctx=document.querySelector("canvas").getContext("2d");
        ctx.canvas.width=1032;
        ctx.canvas.height=64;
        const proto=CanvasRenderingContext2D.prototype, put=proto.putImageData;
        const buffers=new Set();
        proto.putImageData=function(...args) {
            buffers.add(this);
            return put.apply(this,args);
        };
        try {
            for (let i=0;i<16;i++)
                painter.bitmap_tile(0,data.length,64,64,i*64.5,0,(i+1)*64.5,64);
            return buffers.size;
        } finally {
            proto.putImageData=put;
        }
    }""")
    assert surfaces <= 2, surfaces
    page.close()


def exercise(page, args):
    # Observe the host at its Canvas boundary without changing the app or
    # bypassing its document import, gesture recognition or undo commands.
    page.add_init_script("""
        // Exercise a host dropping the optional fourth image mid-preview.
        const instantiate = WebAssembly.instantiate;
        WebAssembly.instantiate = (module,imports) => {
            const split = imports?.env?.moxi_host_begin_split_ink_layer;
            if (split) imports.env.moxi_host_begin_split_ink_layer =
                (...args) => window.noSplit ? -1n : split(...args);
            const end = imports?.env?.moxi_host_end_active_ink_layer;
            if (end) imports.env.moxi_host_end_active_ink_layer = n => {
                const result = end(n);
                if (window.switchAfterSlice && n > 0n) {
                    window.firstSlice = Number(n);
                    window.switchAfterSlice = false;
                    window.noSplit = !window.noSplit;
                }
                return result;
            };
            return instantiate(module,imports);
        };
        window.inkWork = {clears: 0, fills: 0};

        window.canvasCount = 0;
        const create = document.createElement.bind(document);
        document.createElement = (name,...args) => {
            if (name === 'canvas') canvasCount++;
            return create(name,...args);
        };
        window.gridPaints = 0;
        window.gridClears = 0;
        const painted = new WeakSet();
        window.inkStrokes = 0;
        const stroke = CanvasRenderingContext2D.prototype.stroke;
        CanvasRenderingContext2D.prototype.stroke = function(...args) {
            if (!this.canvas.isConnected) inkStrokes++;
            return stroke.apply(this,args);
        };
        for (const [name, counter] of [['clearRect', 'clears'], ['fill', 'fills']]) {
            const proto = CanvasRenderingContext2D.prototype;
            const original = proto[name];
            proto[name] = function(...args) {
                if (name === 'fill' && this.fillStyle === '#1c8875') {
                    gridPaints++;
                    painted.add(this);
                } else if (name === 'clearRect' && painted.has(this)) {
                    gridClears++;
                    painted.delete(this);
                }
                if (!this.canvas.isConnected) inkWork[counter]++;
                return original.apply(this,args);
            };
        }
    """)
    def button(name):
        return page.get_by_title(name, exact=True)

    def counts():
        return page.evaluate("""async () => {
            for (let i = 0; i < 3; i++) await new Promise(requestAnimationFrame);
            const prev = inkWork;
            window.inkWork = {clears: 0, fills: 0};
            return prev;
        }""")

    def pixels():
        return page.evaluate("""() => {
            const ctx = document.querySelector('canvas').getContext('2d');
            const area = ctx.getImageData(188,548,580,55).data;
            let hash = 0;
            for (const c of area) hash = (Math.imul(hash,31) + c) | 0;
            return hash;
        }""")

    page.goto(args.page.resolve().as_uri())
    expect(button("Edit")).to_be_enabled()
    total = 4608
    art = SVG + b''.join(
        f'<path fill="#1C8875" d="M {20+10*(i%96)} {20+10*(i//96)} h 5 v 5 h -5 Z"/>'.encode()
        for i in range(total)) + b'</svg>'
    button(FILES).click()
    with page.expect_file_chooser() as chooser:
        button("Open artwork").click()
    with page.expect_navigation():
        chooser.value.set_files(dict(name="Grid.svg", mimeType="image/svg+xml", buffer=art))
    expect(button("Edit")).to_be_enabled()
    page.wait_for_function("n => inkWork.fills >= n", arg=total)
    base = counts()
    assert base["fills"] >= total and base["clears"], base
    button("Brushes, Ink").click()
    button("Pencil").click()
    button("Brushes, Pencil").click()
    expect(button("Smoothing")).to_be_hidden()
    assert page.evaluate("gridPaints") >= total
    before = pixels()
    page.mouse.move(200,570)
    page.mouse.down()
    page.mouse.move(750,580,steps=5)
    page.mouse.up()
    expect(button("Undo")).to_be_enabled()
    appended = counts()
    drawn = pixels()
    assert drawn != before
    button("Undo").click()
    expect(button("Redo")).to_be_enabled()
    undo = counts()
    assert pixels() == before
    button("Redo").click()
    expect(button("Undo")).to_be_enabled()
    redo = counts()
    assert pixels() == drawn
    print("Offscreen Canvas work", base, appended, undo, redo)
    assert all(work == {"clears": 0, "fills": 0} for work in (appended, undo, redo))

    button("Brushes, Pencil").click()
    for name in ("Mirror","Flip X","Flip Y","Brushes, Pencil"):
        button(name).click()
    expect(button("Smoothing")).to_be_hidden()
    counts()
    before = pixels()
    page.mouse.move(200,590)
    page.mouse.down()
    page.mouse.move(400,590,steps=5)
    page.mouse.up()
    expect(button("Redo")).to_be_disabled()
    appended = counts()
    mirrored = pixels()
    assert mirrored != before
    button("Undo").click()
    expect(button("Redo")).to_be_enabled()
    undo = counts()
    assert pixels() == before
    button("Redo").click()
    expect(button("Redo")).to_be_disabled()
    redo = counts()
    assert pixels() == mirrored
    print("Four-way Pencil", appended, undo, redo)
    assert all(work == {"clears": 0, "fills": 0} for work in (appended, undo, redo))

    # Eight copies fill the entire recent-object allowance. Only the five
    # previous Pencil paths should be promoted into the cached base.
    for name in ("Brushes, Pencil","Radial",*(["More spokes"]*4),"Brushes, Pencil"):
        button(name).click()
    expect(button("Smoothing")).to_be_hidden()
    counts()
    before = pixels()
    # The old paths move from direct painting into a transparent bitmap.
    # Browsers antialias these targets differently. Check all solid pixels
    # across promotion, then require identical hashes on the same target.
    page.evaluate("""() => {
        window.inkStrokes = 0;
        window.strip = () => document.querySelector("canvas").getContext("2d")
            .getImageData(188,548,580,55).data;
        window.originalStrip = strip();
    }""")
    page.mouse.move(260,555)
    page.mouse.down()
    page.mouse.move(380,555,steps=4)
    page.mouse.up()
    appended = counts()
    spin = pixels()
    assert spin != before
    button("Undo").click()
    undo = counts()
    assert page.evaluate("""() => {
        const after = strip();
        for (let i=0; i<after.length; i+=4) {
            if (originalStrip[i] > 32 && originalStrip[i] < 255) continue;
            if (Math.abs(after[i]-originalStrip[i]) > 2) return false;
        }
        return true;
    }""")
    settled = pixels()
    assert page.evaluate("inkStrokes") == 5
    button("Redo").click()
    redo = counts()
    assert pixels() == spin
    print("Eight-way Pencil", appended, undo, redo)
    assert appended == {"clears": 0, "fills": 0}
    assert all(work == {"clears": 0, "fills": 0} for work in (undo,redo))
    button("Undo").click()
    counts()
    assert pixels() == settled and page.evaluate("inkStrokes") == 5
    for name in ("Brushes, Pencil","Radial","Flip X","Flip Y","Brushes, Pencil"):
        button(name).click()

    page.evaluate("window.inkStrokes = 0")
    # Exercise the long source fallback through the actual pen adapter.
    # A full prefix is painted offscreen once. The next sample changes
    # the live tail only. Dropping oversized reflections must keep depth.
    for name in ("Brushes, Pencil","Ink"):
        button(name).click()
    page.get_by_title(re.compile("^Tune")).click()
    for name in ("Steady","Done","Brushes, Ink","Layers, layer 1","Draw behind","Layers, layer 1"):
        button(name).click()
    counts()
    page.evaluate("""() => {
        const canvas = document.querySelector("canvas");
        window.feed = (type,x) => canvas.dispatchEvent(new PointerEvent(type,
            {pointerType:"pen",pointerId:86,clientX:x,clientY:563,button:0,buttons:1,pressure:1}));
        feed("pointerdown",210);
        for (let i=1;i<=16550;i++) feed("pointermove",210+i/32);
    }""")
    # After the depth change the active image refines across frames.
    # Its last five objects are the promoted Pencil strokes.
    page.wait_for_function("() => inkStrokes >= 5 && inkWork.fills > 100")
    first = counts()
    page.evaluate('feed("pointermove",741)')
    last = counts()
    assert first["fills"] > 100 and last["fills"] == 0, (first,last)
    page.evaluate('feed("pointerup",750)')
    expect(button("Undo")).to_be_enabled()
    def source():
        button(FILES).click()
        with page.expect_download() as download:
            button(PLAIN).click()
        return ET.fromstring(download.value.path().read_bytes()).findall(".//{*}path")
    marks = source()
    assert len(marks) == total+6 and marks[0].get("stroke-width") is not None, marks[0].attrib.keys()
    assert marks[0].get("d").startswith("M210") and "750" in marks[0].get("d")[-40:]
    page.wait_for_function("() => document.querySelector('canvas').getAttribute('aria-busy') === 'false'")
    page.reload()
    expect(button("Undo")).to_be_enabled()
    assert source()[0].get("d") == marks[0].get("d")
    button("Undo").click()
    assert len(source()) == total+5
    print("Long Draw Behind initial prefix and next event",first,last)

    # Freeze everything on each side of a live path, including occlusion.
    # A translucent group must be combined before applying group alpha.
    dots = art[len(SVG):-6]
    # Reuse a blended upper source while ink changes the backdrop.
    scene = (SVG+b'<rect x="120" y="510" width="450" height="96" fill="#805030"/>'
             b'<g style="mix-blend-mode:multiply">'+dots+
             b'<rect x="300" y="510" width="500" height="96" fill="#4080f0"/></g></svg>')
    button(FILES).click()
    with page.expect_file_chooser() as chooser:
        button("Open artwork").click()
    with page.expect_navigation():
        chooser.value.set_files(dict(name="Blend.svg",mimeType="image/svg+xml",buffer=scene))
    button("Layers, layer 2").click()
    page.evaluate("gridPaints=0")
    button("Adjust opacity").click()
    page.wait_for_function("n => gridPaints >= n",arg=total)
    page.wait_for_function("""() =>
        document.querySelector('canvas').getContext('2d').getImageData(650,572,1,1).data[0] === 64""")
    counts()
    page.evaluate("gridPaints=0")
    for name in ("Next blend mode","Previous blend mode"):
        button(name).click()
    counts()
    assert page.evaluate("gridPaints") == 0, page.evaluate("gridPaints")
    for name in ("Cancel","↓","Layers, layer 1"):
        button(name).click()
    page.wait_for_function("""() => {
        const c = document.querySelector('canvas').getContext('2d');
        return Math.abs(c.getImageData(420,600,1,1).data[0]-32) <= 1 &&
               c.getImageData(650,600,1,1).data[0] === 64;
    }""")
    counts()
    page.evaluate("gridPaints=0")
    resources = page.evaluate("canvasCount")
    page.mouse.move(200,600)
    page.mouse.down()
    page.mouse.move(700,600,steps=8)
    live = counts()
    def blended_red():
        return page.evaluate("document.querySelector('canvas').getContext('2d').getImageData(420,600,1,1).data[0]")
    assert abs(blended_red()-8) <= 1, blended_red()
    page.mouse.up()
    counts()
    assert abs(blended_red()-8) <= 1
    assert page.evaluate("gridPaints") == 0
    assert page.evaluate("canvasCount") == resources
    print("Blended upper layer on live and committed ink",live)

    half = dots.index(b'<path',len(dots)//2)
    for alpha in (100,50):
        middle = (SVG+f'<g opacity="{alpha/100}">'.encode()+dots[:half]
                  +b'<rect fill="blue" x="140" y="200" width="640" height="220"/>'
                  +dots[half:]+b'<rect fill="red" x="360" y="240" width="60" height="70"/></g></svg>')
        button(FILES).click()
        with page.expect_file_chooser() as chooser:
            button("Open artwork").click()
        with page.expect_navigation():
            chooser.value.set_files(dict(name="Bend.svg",mimeType="image/svg+xml",buffer=middle))
        expect(button("Edit")).to_be_enabled()
        button("Edit").click()
        page.mouse.click(140,256)
        counts()
        for name in ("Path","Redraw","Warp"):
            button(name).click()
        page.wait_for_function("n => inkWork.fills >= n",arg=total)
        def settle():
            return counts()
        def colors():
            return page.evaluate("""() => {
                const ctx = document.querySelector("canvas").getContext("2d");
                return [[465,300],[385,322],[223,328],[222,158],[222,508]].map(([x,y]) =>
                    [...ctx.getImageData(x,y,1,1).data].slice(0,3));
            }""")
        settle()
        initial = colors()
        assert initial[0][2] == 255 and initial[0][0] <= 130, initial
        assert initial[1][0] == 255 and initial[1][2] <= 130, initial
        assert initial[2:] == [initial[4]]*3, initial
        page.mouse.move(450,256)
        page.mouse.down()
        page.mouse.move(450,348,steps=4)
        active = settle()
        page.mouse.up()
        expect(button("Apply")).to_be_enabled()
        bent = colors()
        assert bent[0] == [255]*3 and bent[1:] == initial[1:], (initial,bent)
        button("Original").click()
        compare = settle()
        assert colors() == initial
        button("Preview").click()
        restored = settle()
        assert colors() == bent
        button("Cancel").click()
        page.wait_for_function("n => inkWork.fills >= n",arg=total)
        settle()
        assert colors() == initial, (colors(),initial)
        print("Warp background work",alpha,active,compare,restored)
        assert all(work["fills"] < 32 for work in (active,compare,restored))
        button("Knife").click()
        page.wait_for_function("n => inkWork.fills >= n",arg=total)
        settle()
        page.evaluate("gridPaints = gridClears = 0")
        page.mouse.move(100,365)
        page.mouse.down()
        page.mouse.move(900,365,steps=4)
        page.mouse.up()
        expect(button("Apply")).to_be_enabled()
        button("Straight").click()
        button("Original").click()
        button("Pieces").click()
        slices = settle()
        assert page.evaluate("gridPaints + gridClears") == 0, slices
        assert colors() == initial
        print("Knife background work",alpha,slices)
        button("Cancel").click()
        button("Done").click()

        # The same cache must stay usable when a Pen path becomes pressure
        # ink and then switches preview modes. Keep the red object on top.
        pressure = middle.replace(b'<rect fill="blue" x="140" y="200" width="640" height="220"/>',
                                  b'<path fill="none" stroke="blue" stroke-width="14" '
                                  b'stroke-linecap="round" stroke-linejoin="round" d="M128 200H772"/>').replace(b'y="240"',b'y="185"')
        button(FILES).click()
        with page.expect_file_chooser() as chooser:
            button("Open artwork").click()
        with page.expect_navigation():
            chooser.value.set_files(dict(name="Width.svg",mimeType="image/svg+xml",buffer=pressure))
        expect(button("Edit")).to_be_enabled()
        button("Edit").click()
        page.mouse.click(128,256)
        for name in ("Path","Width","Local"):
            expect(button(name)).to_be_enabled(timeout=2500)
            button(name).click()
        page.evaluate("""() => {
            window.widths = () => {
                const ctx = document.querySelector('canvas').getContext('2d');
                return [[466,269],[386,259]].map(([x,y]) =>
                    [...ctx.getImageData(x,y,1,1).data].slice(0,3));
            };
        }""")
        def widths():
            return page.evaluate("widths()")
        # The red shape is last. A restored layer may take several frames.
        page.wait_for_function("() => widths()[1][2] <= 130")
        counts()
        start = widths()
        assert start[0] == [255]*3 and start[1][0] == 255, start
        def pull():
            assert page.evaluate("gridPaints") >= total
            page.evaluate("gridPaints = gridClears = 0")
            page.mouse.move(450,296)
            page.mouse.down()
            page.mouse.move(450,328,steps=4)
            page.mouse.up()
            work = counts()
            # Only the blue stroke can be repainted inside group opacity.
            # Each offscreen drawing includes a strip and 129 sample discs.
            assert page.evaluate("gridPaints") == 0, work
            assert page.evaluate("gridClears") == 0
            if alpha == 100:
                assert work["clears"] == 0
                assert work["fills"] == 0
            else:
                assert work["fills"] % 130 == 0, work
            final = widths()
            assert final[0][2] == 255 and final[0][0] <= 130 and final[1] == start[1], final
            return work
        pen = pull()
        button("To ink").click()
        button("Undo").click()
        button("Redo").click()
        page.wait_for_function("() => widths()[1][2] <= 130 && widths()[0][0] <= 130")
        assert widths()[1] == start[1]
        button("Undo").click()
        page.wait_for_function("() => widths()[1][2] <= 130 && widths()[0][0] === 255")
        assert widths() == start
        print("Width background work",alpha,pen)


    # A bucket preview keeps both halves of the scene, including the
    # selected strokes themselves, off the changing canvas.
    for alpha in (100,50):
        scene = (SVG+f'<g opacity="{alpha/100}">'.encode()+dots[:half]
                 +b'<path stroke="#202332" fill="none" stroke-width="5" stroke-linejoin="round" '
                  b'stroke-linecap="round" d="M280 515H680V565H280Z"/>'+dots[half:]+b'</g></svg>')
        button(FILES).click()
        with page.expect_file_chooser() as chooser:
            button("Open artwork").click()
        with page.expect_navigation():
            chooser.value.set_files(dict(name="Cell.svg",mimeType="image/svg+xml",buffer=scene))
        button("Edit").click()
        button("Box").click()
        page.mouse.move(260,564)
        page.mouse.down()
        page.mouse.move(700,630,steps=4)
        page.mouse.up()
        counts()
        button("Bucket").click()
        page.wait_for_function("n => inkWork.fills >= n",arg=total)
        counts()
        page.evaluate("gridPaints = gridClears = 0")
        for name in ("Red","Blue","Gold"):
            button(name).click()
            page.mouse.move(265,595)
            page.mouse.down()
            page.mouse.move(695,595)
            page.mouse.move(265,595)
            page.mouse.up()
        work = counts()
        assert page.evaluate("gridPaints + gridClears") == 0, work
        actual = page.evaluate("""() => document.querySelector('canvas').getContext('2d')
                                      .getImageData(460,595,1,1).data[0]""")
        assert abs(actual-(230 if alpha == 100 else 243)) <= 1, actual
        button("Apply").click()
        print("Bucket background work",alpha,work)


    # A selected guide in a grouped middle layer needs four ranges.
    # Short ranges draw directly. Four long ranges can all be retained.
    def open_drawing(scene):
        button(FILES).click()
        with page.expect_file_chooser() as chooser:
            button("Open artwork").click()
        with page.expect_navigation():
            chooser.value.set_files(dict(name="Middle.svg",mimeType="image/svg+xml",buffer=scene))

    open_drawing(SVG+b'<rect fill="#125e98" x="100" y="100" width="100" height="50"/>'
                 b'<rect fill="#eb7740" x="200" y="100" width="50" height="50"/></svg>')
    for name in ("Edit","Box","Select all","Stamps","Stamp 3","Save selection","Done"):
        button(name).click()
    guide = (b'<path stroke="#223344" fill="none" stroke-width="4" stroke-linejoin="round" '
             b'stroke-linecap="round" d="M180 254H780"/>')
    dot = b'<rect fill="blue" x="40" y="50" width="4" height="4"/>'
    # Leave the center of the page clear of both grid and controls.
    dots = re.sub(rb'(d="M [0-9]+ )([0-9]+)',lambda m: m[1]+str(int(m[2])%150).encode(),dots)
    for lower,prefix,suffix,upper in ((dots,b"",dots,dots),(dot,dots,dots,dot),
                                      (dots,dots,dots,dot),(dots,dots,b"",dots),(dots,dots,dots,dots)):
        scene = (SVG+lower+b'<g opacity=".5">'+prefix+guide+suffix+
                 b'</g><g opacity=".75">'+upper+b'</g></svg>')
        open_drawing(scene)
        for name in ("Layers, layer 3","↓","Layers, layer 2","Edit","Box"):
            button(name).click()
        page.mouse.move(285,275)
        page.mouse.down()
        page.mouse.move(355,345,steps=4)
        page.mouse.up()
        for name in ("Stamps","Stamp 3","Art brush","Use path"):
            button(name).click()
        counts()
        page.evaluate("gridPaints=0")
        button("Replace").click()
        amount = total*(lower,prefix,suffix,upper).count(dots)
        page.wait_for_function("n => gridPaints >= n",arg=amount)
        counts()
        assert page.evaluate("gridPaints") == amount
        page.evaluate("gridPaints=0")
        for red in (245,137):
            button("Reverse").click()
            page.wait_for_function("""r => Math.abs(document.querySelector('canvas').getContext('2d')
                .getImageData(325,310,1,1).data[0]-r) <= 2""", arg=red)
            counts()
        paints = page.evaluate("gridPaints")
        assert paints == 0, paints
        if amount == 4*total:
            # Auxiliary switches from suffix to full group and back. The
            # live guide changes at both transitions and once while denied.
            for missing,red,work in ((True,245,2*total),(True,137,2*total),(False,245,total)):
                page.evaluate("v => { window.noSplit=v; gridPaints=0; }",missing)
                button("Reverse").click()
                page.wait_for_function("n => gridPaints >= n",arg=work)
                counts()
                assert page.evaluate("gridPaints") == work
                actual = page.evaluate("""() => document.querySelector('canvas').getContext('2d')
                    .getImageData(325,310,1,1).data[0]""")
                assert abs(actual-red) <= 2, (missing,red,actual)
        button("Cancel").click()
        page.wait_for_function("""() => document.querySelector('canvas').getContext('2d')
            .getImageData(325,298,1,1).data[0] === 255""")
        print("Middle layer replacements",amount,paints)


    outline = guide.replace(b"H780",b"H780V350H180Z")
    open_drawing(SVG+dots+b'<g opacity=".5">'+dots+outline+dots+
                 b'</g><g opacity=".75">'+dots+b'</g></svg>')
    for name in ("Layers, layer 3","↓","Layers, layer 2","Edit","Box"):
        button(name).click()
    page.mouse.move(285,275)
    page.mouse.down()
    page.mouse.move(355,345,steps=4)
    page.mouse.up()
    counts()
    page.evaluate("gridPaints=0")
    button("Bucket").click()
    page.wait_for_function("n => gridPaints >= n",arg=4*total)
    counts()
    assert page.evaluate("gridPaints") == 4*total
    page.evaluate("gridPaints=gridClears=0")
    for name in ("Red","Gold"):
        button(name).click()
        page.mouse.move(265,360)
        page.mouse.down()
        page.mouse.move(695,360)
        page.mouse.up()
        counts()
        assert page.evaluate("gridPaints + gridClears") == 0
    page.wait_for_function("""() => {
        const c = document.querySelector('canvas').getContext('2d')
        return Math.abs(c.getImageData(460,360,1,1).data[0]-243)<=1 &&
               Math.abs(c.getImageData(460,310,1,1).data[0]-145)<=1
    }""")
    for name in ("Same","Swatches","Store","1","Back","Blue"):
        button(name).click()
    page.mouse.click(460,360)
    page.wait_for_function("""() => document.querySelector('canvas').getContext('2d')
        .getImageData(460,360,1,1).data[0] < 160""")
    gold = "Swatch 1 · RGB 230, 157, 35"
    for name in ("Swatches",gold,"Swatches","Clear",gold,"Back"):
        button(name).click()
    page.mouse.click(460,360)
    page.wait_for_function("""() => Math.abs(document.querySelector('canvas').getContext('2d')
        .getImageData(460,360,1,1).data[0]-243)<=1""")
    counts()
    assert page.evaluate("gridPaints + gridClears") == 0
    for missing,amount in ((True,2*total),(False,total)):
        page.evaluate("v => { window.noSplit=v; gridPaints=0; }",missing)
        button("Blue" if missing else "Red").click()
        page.wait_for_function("n => gridPaints >= n",arg=amount)
        counts()
        assert page.evaluate("gridPaints") == amount
        # The selected color changes but the previous fill and outline stay.
        assert page.evaluate("""() => {
            const c = document.querySelector('canvas').getContext('2d')
            return Math.abs(c.getImageData(460,360,1,1).data[0]-243)<=1 &&
                   Math.abs(c.getImageData(460,310,1,1).data[0]-145)<=1
        }""")
    button("Cancel").click()
    page.wait_for_function("""() => document.querySelector('canvas').getContext('2d')
        .getImageData(460,360,1,1).data[0] === 255""")
    print("Middle layer bucket sweeps repaint zero grid paths and restore on cancel")


    # Test both the live path between images and the dense middle image.
    shape = b'<rect x="180" y="254" width="600" height="120" fill="#125e98"/>'
    for prefix in (dot,dots):
        open_drawing(SVG+dots+b'<g opacity=".5">'+prefix+shape+dots+
                     b'</g><g opacity=".75">'+dots+b'</g></svg>')
        # Import and switching the active layer each paint all the grids
        # in slices. Finish both before counting the corner preview alone.
        amount = (4 if prefix == dots else 3)*total
        page.wait_for_function("n => gridPaints >= n",arg=amount)
        page.evaluate("gridPaints=0")
        for name in ("Layers, layer 3","↓","Layers, layer 2","Edit"):
            button(name).click()
        page.wait_for_function("n => gridPaints >= n",arg=amount)
        page.mouse.click(180,310)
        button("Path").click()
        page.evaluate("gridPaints=0")
        button("Corners").click()
        page.wait_for_function("n => gridPaints >= n",arg=amount)
        def probe(red):
            page.wait_for_function("""r => Math.abs(document.querySelector('canvas').getContext('2d')
                .getImageData(771,421,1,1).data[0]-r) <= 2""",arg=red)
            counts()
        probe(137)
        assert page.evaluate("gridPaints") == amount
        page.evaluate("gridPaints=0")
        for name,red in (("All",137),("Invert",255),("Original",137),("Preview",255)):
            button(name).click()
            probe(red)
        paints = page.evaluate("gridPaints")
        assert paints == 0, paints
        if prefix == dots:
            # Refuse just the first slice. Its combined ordinals must
            # never be interpreted as already drawn suffix positions.
            page.evaluate("window.switchAfterSlice=window.noSplit=true; gridPaints=0")
            button("Original").click()
            page.wait_for_function("n => window.firstSlice > 0 && gridPaints >= firstSlice+n",arg=total)
            probe(137)
            partial,work = page.evaluate("[firstSlice,gridPaints]")
            assert 0 < partial < total and work == partial+total, (partial,work)
            # Reopen with the extra image unavailable, then recover while
            # the panel is still open. Verify pixels before and after.
            page.evaluate("gridPaints=0")
            button("Cancel").click()
            page.wait_for_function("n => gridPaints >= n",arg=amount)
            probe(137)
            page.evaluate("window.noSplit=true; gridPaints=0")
            button("Corners").click()
            page.wait_for_function("n => gridPaints >= n",arg=amount)
            probe(137)
            page.evaluate("gridPaints=0")
            button("All").click()
            page.wait_for_function("n => gridPaints >= n",arg=2*total)
            probe(137)
            assert page.evaluate("gridPaints")==2*total, page.evaluate("gridPaints")
            page.evaluate("window.noSplit=false; gridPaints=0")
            button("Invert").click()
            page.wait_for_function("n => gridPaints >= n",arg=2*total)
            probe(255)
            assert page.evaluate("gridPaints")==2*total, page.evaluate("gridPaints")
        button("Cancel").click()
        probe(137)
        print("Middle layer corner edit",len(prefix)==len(dots),paints)


    clip = (b'<defs><clipPath id="window"><rect x="100" y="0" width="500" height="500"/>'
            b'</clipPath></defs><g opacity=".5" clip-path="url(#window)">')
    for tool,control,mark in (("Offset","Inset",shape),("Dash","Dots",guide),("Outline","Square",guide)):
        open_drawing(SVG+dots+clip+mark+dots+b'</g></svg>')
        # Finish the import paint before measuring the modal rebuild.
        # Otherwise late import slices also count toward its two grids.
        page.wait_for_function("n => gridPaints >= n",arg=total*2)
        button("Edit").click()
        page.mouse.click(180,310)
        if tool != "Outline":
            button("Path").click()
        page.evaluate("gridPaints=0")
        button(tool).click()
        page.wait_for_function("n => gridPaints >= n",arg=total*2)
        counts()
        page.evaluate("gridPaints=gridClears=0")
        actions = ("Round","Bevel","Miter",control) if tool == "Offset" else (control,)
        if tool == "Outline":
            actions += ("Arrows","Arrow","Extend","Swap","Diamond","Larger arrow")
        for key in (*actions,"Original","Preview"):
            button(key).click()
            counts()
            assert page.evaluate("""() => document.querySelector('canvas').getContext('2d')
                .getImageData(620,310,1,1).data[0]""") == 255
        work = page.evaluate("[gridPaints,gridClears]")
        assert work == [0,0], (tool,work)
        button("Cancel").click()
        print("Clipped contour preview",tool)


    open_drawing(SVG+dots+clip+guide+dots+b'</g></svg>')
    page.wait_for_function("n => gridPaints >= n",arg=total*2)
    button("Edit").click()
    page.mouse.click(180,310)
    button("Path").click()
    page.evaluate("gridPaints=0")
    button("Redraw").click()
    page.wait_for_function("n => gridPaints >= n",arg=total*2)
    counts()
    page.evaluate("gridPaints=gridClears=0")
    button("Extend").click()
    button("Straight").click()
    page.mouse.move(180,310)
    page.mouse.down()
    page.mouse.move(60,430,steps=10)
    page.mouse.up()
    for action,expected in ((None,144),("Original",255),("Preview",144)):
        if action:
            button(action).click()
        page.wait_for_function("""r => {
            const ctx = document.querySelector('canvas').getContext('2d');
            return Math.abs(ctx.getImageData(140,350,1,1).data[0]-r) <= 2 &&
                ctx.getImageData(80,410,1,1).data[0] === 255;
        }""",arg=expected)
        counts()
    assert page.evaluate("gridPaints+gridClears")==0
    button("Cancel").click()
    print("Clipped extension preview retains background images")

    open_drawing(SVG+dots+clip+shape+dots+b'</g></svg>')
    page.wait_for_function("n => gridPaints >= n",arg=total*2)
    button("Edit").click()
    page.mouse.click(180,310)
    button("Path").click()
    page.evaluate("gridPaints=0")
    button("Knife").click()
    page.wait_for_function("n => gridPaints >= n",arg=total*2)
    counts()
    page.evaluate("gridPaints=gridClears=0")
    button("Erase").click()
    page.mouse.click(400,360)
    expect(button("Apply")).to_be_enabled()
    for action,expected in ((None,255),("Original",137),("Preview",255),("Cut diameter",255)):
        if action:
            button(action).click()
        counts()
        cut_samples = page.evaluate("""() => {
            const ctx = document.querySelector('canvas').getContext('2d');
            const r = (x,y) => ctx.getImageData(x,y,1,1).data[0];
            return [r(400,360),r(490,360),r(615,360),gridPaints,gridClears];
        }""")
        assert abs(cut_samples[0]-expected)<=2 and abs(cut_samples[1]-137)<=2 and cut_samples[2:] == [255,0,0], cut_samples
    button("Next cut").click()
    button("Tip").click()
    for label,value in (("Nib angle",0.5),("Nib roundness",0.25)):
        button(label).evaluate("""(control,v) => {
            control.valueAsNumber=v;
            control.dispatchEvent(new Event("input",{bubbles:true}));
        }""",value)
        expect(button(label)).to_have_value(str(value))
    button("Back").click()
    page.mouse.click(490,360)
    for action,expected in ((None,255),("Undo cut",137)):
        if action:
            button(action).click()
        counts()
        samples = page.evaluate("""() => {
            const ctx = document.querySelector('canvas').getContext('2d');
            const r = x => ctx.getImageData(x,360,1,1).data[0];
            return [r(400),r(490),r(615),gridPaints,gridClears,ctx.getImageData(490,370,1,1).data[0]];
        }""")
        assert samples[0] == 255 and abs(samples[1]-expected)<=2 and samples[2:5] == [255,0,0], samples
        assert abs(samples[5]-137)<=2, samples
    button("Cancel").click()
    print("Clipped fill eraser retains background and foreground across cuts and undo")

    # Repeated unions change only the final contour of a clipped layer.
    open_drawing(SVG+clip+dots+b'</g></svg>')
    page.wait_for_function("n => gridPaints >= n",arg=total)
    for action in ("Brushes, Ink","Blob","Merge","Brushes, Blob"):
        button(action).click()
    counts()
    page.evaluate("gridPaints=gridClears=0")
    for x,y,u,v in ((160,356,650,356),(250,240,250,460),(400,240,400,460),(530,240,530,460)):
        page.mouse.move(x,y)
        page.mouse.down()
        page.mouse.move(u,v,steps=5)
        page.mouse.up()
        counts()
        values = page.evaluate("""([x,y]) => {
            const ctx = document.querySelector('canvas').getContext('2d');
            const r = (x,y) => ctx.getImageData(x,y,1,1).data[0];
            return [r(x,y),r(200,356),r(620,356),gridPaints,gridClears];
        }""",[x,y])
        assert all(141 <= v <= 146 for v in values[:2]) and values[2:] == [255,0,0], values
    # Bridge the three uprights. The second bar crosses a pair of holes,
    # leaving four without invalidating the grid.
    for y in (262,310):
        page.mouse.move(195,y)
        page.mouse.down()
        page.mouse.move(568,y,steps=5)
        page.mouse.up()
        counts()
        values = page.evaluate("""y => {
            const ctx = document.querySelector('canvas').getContext('2d');
            const r = (x,v) => ctx.getImageData(x,v,1,1).data[0];
            return [r(310,y),r(475,y),r(310,285),r(475,333),gridPaints,gridClears];
        }""",y)
        assert all(141 <= v <= 146 for v in values[:2]) and values[2:] == [255,255,0,0], values
    button(FILES).click()
    with page.expect_download() as download:
        button(PLAIN).click()
    painted = ET.fromstring(download.value.path().read_bytes()).findall(".//{*}path")
    merged = [p.get("d").count("M") for p in painted if p.get("fill") == "rgb(32,35,50)"]
    assert merged == [5], (merged,painted[-1].attrib)
    def check_bars(x,first,second,ink):
        counts()
        page.evaluate("gridPaints=gridClears=0")
        for command,top,bottom in (("Undo",ink,255),("Undo",255,255),
                                   ("Redo",ink,255),("Redo",ink,ink)):
            button(command).click()
            counts()
            values = page.evaluate("""([x,a,b]) => {
                const ctx = document.querySelector('canvas').getContext('2d');
                const r = y => ctx.getImageData(x,y,1,1).data[0];
                return [r(a),r(b),gridPaints,gridClears];
            }""",[x,first,second])
            assert abs(values[0]-top) <= 1 and abs(values[1]-bottom) <= 1, values
            assert values[2:] == [0,0], values
    check_bars(310,262,310,143)

    # This silhouette starts out inside the ordinary background image.
    # Enabling Merge must exclude it before its history can be retained.
    open_drawing(SVG+dots+b'<path fill="#202332" d="M200 150H300V350H500V150H600V450H200Z"/></svg>')
    page.wait_for_function("n => gridPaints >= n",arg=total)
    for action in ("Brushes, Ink","Blob","Merge","Brushes, Blob"):
        button(action).click()
    def bridge(y):
        page.mouse.move(250,y)
        page.mouse.down()
        page.mouse.move(550,y,steps=5)
        page.mouse.up()
        counts()
    bridge(280)
    bridge(350)
    check_bars(400,280,350,32)
    button("Undo").click()
    bridge(330)
    assert page.evaluate("""() => {
        const ctx = document.querySelector('canvas').getContext('2d');
        const r = y => ctx.getImageData(400,y,1,1).data[0];
        return [r(280),r(330),r(350),gridPaints,gridClears];
    }""") == [32,32,255,0,0]
    # Append a disconnected stroke, then exchange it and the prior merge
    # in the same event turn. The visible result must match both commands.
    page.mouse.move(700,300)
    page.mouse.down()
    page.mouse.move(760,300,steps=4)
    page.mouse.up()
    counts()
    for action,expected in (("Undo",255),("Redo",32)):
        button(action).evaluate("b => { b.click(); b.click(); }")
        counts()
        values = page.evaluate("""() => {
            const ctx = document.querySelector('canvas').getContext('2d');
            const r = (x,y) => ctx.getImageData(x,y,1,1).data[0];
            return [r(400,280),r(400,330),r(730,300)];
        }""")
        assert values == [32,expected,expected], (action,values)
    print("Clipped and ordinary Blob histories retain the background image")

    # The border and far gradient stop must refresh inside the isolated span.
    ramp = (b'<defs><linearGradient id="r" gradientUnits="userSpaceOnUse" x1="200" x2="460" y1="254" y2="254">'
            b'<stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs>')
    edged = (b'<path d="M180 254H700V380H180Z" fill="url(#r)" stroke="#00ff00" stroke-width="16" '
             b'stroke-linejoin="round" stroke-linecap="round"/>')
    for clipped in (False,True):
        open_drawing(SVG+ramp+dots+(clip if clipped else b"<g>")+edged+dots+b'</g></svg>')
        page.wait_for_function("n => gridPaints >= n",arg=2*total)
        button("Edit").click()
        button("Box").click()
        page.mouse.move(155,270)
        page.mouse.down()
        page.mouse.move(520,407,steps=5)
        page.mouse.up()
        expect(button("Apply · 1")).to_be_visible()
        page.evaluate("gridPaints=0")
        button("Palette").click()
        page.wait_for_function("n => gridPaints >= n",arg=2*total)
        counts()
        page.evaluate("gridPaints=gridClears=0")
        dark = 127 if clipped else 0
        for action,left,right in (("All paints",255,dark),("Cycle colors",dark,255),("Original",255,dark),
                                  ("Preview",dark,255),("All paints",dark,dark),("All paints",dark,255),
                                  ("Pin",dark,255),("Limit",dark,dark),("Fewer",dark,dark),
                                  ("Original",255,dark),("Preview",dark,dark),("Reset",dark,255)):
            button(action).click()
            counts()
            observed = page.evaluate("""() => {
                const ctx = document.querySelector('canvas').getContext('2d');
                const r = x => ctx.getImageData(x,370,1,1).data[0];
                return [r(195), r(490), r(650), gridPaints, gridClears];
            }""")
            assert all(abs(a-b)<=1 for a,b in zip(observed[:3],[left,right,255 if clipped else right])), (action,observed)
            assert observed[3:] == [0,0], (action,observed)
        button("Cancel").click()
        print("Palette and Limit retained the background, clipped",clipped)

    # Two selected paths straddle an unselected green bar. The bar must
    # still cover red and stay underneath blue through every adjustment.
    bars = (b'<rect x="130" y="210" width="250" height="160" fill="#ff0000"/>'
            b'<rect x="190" y="310" width="360" height="90" fill="#00ff00"/>'
            b'<rect x="320" y="210" width="380" height="160" fill="#0000ff"/>')
    for above,amount in ((b"",3*total),(b'<g opacity=".75">'+dots+b'</g>',4*total)):
        open_drawing(SVG+dots+clip+dots+bars+dots+b'</g>'+above+b'</svg>')
        page.wait_for_function("n => gridPaints >= n",arg=amount)
        if above:
            page.evaluate("gridPaints=0")
            for name in ("Layers, layer 3","↓","Layers, layer 2"):
                button(name).click()
            page.wait_for_function("n => gridPaints >= n",arg=amount)
        for action in ("Edit","Box"):
            button(action).click()
        page.mouse.move(150,284)
        page.mouse.down()
        page.mouse.move(480,338,steps=5)
        page.mouse.up()
        expect(button("Apply · 2")).to_be_visible()
        page.evaluate("gridPaints=0")
        button("Palette").click()
        page.wait_for_function("n => gridPaints >= n",arg=amount)
        counts()
        page.evaluate("gridPaints=gridClears=0")
        button("Adjust").click()
        button("Hue").fill("1")
        def palette_pixels(action,left,right):
            observed = page.evaluate("""() => {
                const ctx = document.querySelector('canvas').getContext('2d');
                const r = x => ctx.getImageData(x,391,1,1).data[0];
                return [r(160),r(235),r(440),r(620),gridPaints,gridClears];
            }""")
            assert all(abs(a-b)<=1 for a,b in zip(observed[:4],[left,127,right,255])), (action,observed)
            return observed
        for action,left,right in ((None,127,255),("Original",255,127),("Preview",127,255),
                                   ("All colors",127,127),("One color",127,255),("Reset",255,127)):
            if action:
                button(action).click()
            counts()
            observed = palette_pixels(action,left,right)
            assert observed[4:]==[0,0], (action,observed)
        if above:
            # Start a whole-group rebuild, then revoke the extra image
            # after the first slice of the returning suffix. Rebuild the
            # whole group from zero, including the correct palette span.
            page.evaluate("window.noSplit=true; gridPaints=0")
            button("Hue").fill("1")
            page.wait_for_function("n => gridPaints >= n",arg=2*total)
            counts()
            assert palette_pixels("refused",127,255)[4] == 2*total
            page.evaluate("window.noSplit=false; window.switchAfterSlice=true; gridPaints=0")
            button("Original").click()
            page.wait_for_function("n => window.firstSlice > 0 && gridPaints >= firstSlice+n",arg=2*total)
            counts()
            partial,work = page.evaluate("[firstSlice,gridPaints]")
            palette_pixels("interrupted",255,127)
            assert 0 < partial < total and work == partial+2*total, (partial,work)
            page.evaluate("window.noSplit=false; gridPaints=0")
            button("Preview").click()
            page.wait_for_function("n => gridPaints >= n",arg=total)
            counts()
            assert palette_pixels("restored",127,255)[4] == total
        button("Cancel").click()
        print("Clipped palette retains intervening paint order and grid paths",amount)

    open_drawing(SVG+dots+clip+shape+dots+b'</g></svg>')
    page.wait_for_function("n => gridPaints >= n",arg=total*2)
    button("Edit").click()
    page.mouse.click(180,310)
    button("Path").click()
    page.evaluate("gridPaints=0")
    button("Points").click()
    page.wait_for_function("n => gridPaints >= n",arg=total*2)
    counts()
    page.evaluate("gridPaints=gridClears=0")
    for x,y,u,v in ((150,282,210,465),(180,330,300,330)):
        page.mouse.move(x,y)
        page.mouse.down()
        page.mouse.move(u,v,steps=8)
        page.mouse.up()
        if x == 150:
            button("Move").click()
    counts()
    observed = page.evaluate("""() => {
        const ctx = document.querySelector('canvas').getContext('2d');
        const r = x => ctx.getImageData(x,391,1,1).data[0];
        return [r(235),r(440),r(620),gridPaints,gridClears];
    }""")
    assert observed[0]==255 and abs(observed[1]-137)<=1 and observed[2:]==[255,0,0], observed
    button("Reset").click()
    counts()
    assert page.evaluate("gridPaints+gridClears")==0
    button("All").click()
    button("Align").click()
    button("Space X").click()
    counts()
    assert page.evaluate("gridPaints+gridClears")==0
    button("Reset").click()
    button("All").click()
    button("Align").click()
    button("Handles").click()
    button("Curve").click()
    button("Single").click()
    button("Side").click()
    def grip_at(y):
        page.wait_for_function("""y => {
            const ctx = document.querySelector('canvas').getContext('2d')
            const [r,g,b] = ctx.getImageData(380,y,1,1).data
            return r===99 && g===51 && b===216
        }""",arg=y)
    grip_at(310)
    page.mouse.move(380,310)
    page.mouse.down()
    page.mouse.move(380,255,steps=8)
    grip_at(255)
    counts()
    assert page.evaluate("gridPaints+gridClears")==0
    page.mouse.up()
    expect(button("Apply")).to_be_enabled()
    for operation in ("Smooth","Corner","Line","Curve","Symmetric"):
        button(operation).click()
        counts()
        assert page.evaluate("gridPaints+gridClears")==0
    button("Reset").click()
    button("All").click()
    button("Sculpt").click()
    page.mouse.move(180,310)
    page.mouse.down()
    page.mouse.move(300,340,steps=8)
    page.mouse.up()
    expect(button("Apply")).to_be_enabled()
    counts()
    assert page.evaluate("gridPaints+gridClears")==0
    button("Reset").click()
    button("All").click()
    button("Align").click()
    button("Transform").click()
    button("Turn right").click()
    counts()
    assert page.evaluate("gridPaints+gridClears")==0
    button("Set").click()
    button("Reset").click()
    button("All").click()
    button("Align").click()
    button("Insert").click()
    button("Midpoint").click()
    expect(button("Apply")).to_be_enabled()
    counts()
    assert page.evaluate("gridPaints+gridClears")==0
    button("Cancel").click()
    print("Clipped anchor drag, spacing, sculpt, transform, insertion and reset retain both grids")

    # Distinguish active image rebuilds from unrelated layer paints.
    source = b'<rect fill="#d08040" x="870" y="270" width="70" height="70" stroke="#bb6644" stroke-width="4"/>'
    amber = dots.replace(b"#1C8875",b"#d08040")
    assert amber != dots
    for prefix,dense in ((b"<g>",False),(clip,False),(clip,True)):
        if dense:
            open_drawing(SVG+dots+source+clip+amber+shape+amber+b'</g><g opacity=".75">'+dots+b'</g></svg>')
            for name in ("Layers, layer 3","↓","Layers, layer 2"):
                button(name).click()
        else:
            open_drawing(SVG+dots+source+prefix+shape+dots+b'</g></svg>')
        button("Edit").click()
        page.mouse.click(180,310)
        button("Path").click()
        page.evaluate("gridPaints=0")
        button("Paint").click()
        page.wait_for_function("n => gridPaints >= n",arg=total*2)
        counts()
        page.evaluate("gridPaints=gridClears=0")
        button("Linear gradient").click()
        button("Stop opacity").fill("0")
        page.mouse.move(280,365)
        page.mouse.down()
        page.mouse.move(490,365,steps=9)
        page.mouse.up()
        counts()
        assert page.evaluate("""() => document.querySelector('canvas').getContext('2d')
            .getImageData(620,340,1,1).data[0]""") == 255
        button("Start").click()
        button("Path color").fill("#ff0000")
        expect(button("Path color")).to_have_value("#ff0000")
        if dense:
            page.wait_for_function("""() => document.querySelector('canvas').getContext('2d')
                .getImageData(240,340,1,1).data[1] < 132""")
        for name in ("Eyedropper","RGB"):
            button(name).click()
        page.mouse.click(340,345)
        expect(button("Path color")).to_have_value("#125e98")
        counts()
        for name in ("Eyedropper","Style"):
            button(name).click()
        page.mouse.click(900,355)
        expect(button("Path color")).to_have_value("#d08040")
        page.wait_for_function("""red => Math.abs(document.querySelector('canvas').getContext('2d')
            .getImageData(530,340,1,1).data[0]-red)<=2""",arg=232 if prefix==clip else 208)
        counts()
        assert page.evaluate("gridPaints+gridClears")==0
        button("Cancel").click()
        counts()
        page.wait_for_function("""red => Math.abs(document.querySelector('canvas').getContext('2d')
            .getImageData(530,340,1,1).data[0]-red)<=2""",arg=137 if prefix==clip else 18)
        print("Paint cache, sample and cancel",prefix==clip,dense)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", choices=("chrome", "chromium", "webkit"), default="chrome")
    parser.add_argument("--page", type=Path, default=Path("output/vector/web/index.html"))
    args = parser.parse_args()
    with sync_playwright() as pw:
        browser = (pw.chromium.launch(channel="chrome") if args.engine == "chrome"
                   else getattr(pw,args.engine).launch())
        print(args.engine,browser.version)
        check_tile_edges(browser.new_page())
        exercise(browser.new_page(viewport=dict(width=1024,height=768)), args)
        browser.close()
