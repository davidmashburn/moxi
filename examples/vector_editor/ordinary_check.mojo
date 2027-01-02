"""Portable ordinary SVG contracts and independent raster conversion driver."""
from moxi.compositing import BlendMode
from std.time import perf_counter_ns
from std.sys import argv
from moxi_vector.drawing_svg import DrawingSvgSource, DrawingSvgDocument
from moxi_vector.studio import PathPaint
from moxi_vector.svg_style import PaintAlpha
from moxi_vector.svg_document import read_ordinary
from moxi_vector.svg_stream import SvgByteSink, SvgStream
from moxi_vector.drawing_svg import DrawingSvgProjection


@fieldwise_init
struct Source(DrawingSvgSource):
    var data: String
    var offset: Int
    var chunk: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = min(len(dest),min(self.chunk,self.data.byte_length()-self.offset))
        for i in range(n):
            dest[i] = self.data.as_bytes()[self.offset+i]
        self.offset += n
        return n


@fieldwise_init
struct Sink(SvgByteSink):
    var data: String

    def write(mut self, span: Span[UInt8, _]) raises -> Int:
        self.data += String(from_utf8=span)
        return len(span)


def convert(doc: DrawingSvgDocument) raises -> String:
    var stream = SvgStream(Sink(String()),compact_integrals=True)
    stream.begin_page(doc.width,doc.height)
    var projection = DrawingSvgProjection()
    while not projection.advance(stream,doc.studio,256,64):
        pass
    return stream.sink.data


def reject(var text: String) raises:
    var failed = False
    try:
        _ = read_ordinary(Source(text^,0,5))
    except:
        failed = True
    assert failed


comptime ROOT = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">'
comptime TRIANGLE = '<path d="M10 10L80 20L20 80Z"/>'


def gradient_templates() raises:
    var root = String(ROOT,'<defs xmlns:x="http://www.w3.org/1999/xlink" xmlns:i="http://www.inkscape.org/namespaces/inkscape">')
    var colors = String('<linearGradient id="a" i:collect="always"><stop style="stop-color:#e74927;stop-opacity:1;"/>',
                        '<stop offset="25%" stop-color="#0066cc" stop-opacity=".5"/><stop offset=".875" stop-color="red"/>',
                        '<stop offset="1.0" stop-color="blue" stop-opacity="1" style="stop-color:#fadd19;stop-opacity:0"/></linearGradient>')
    var g = String('<radialGradient id="b" x:href="#a" gradientUnits="userSpaceOnUse" cx="50" cy="70" r="40" fx="50" fy="70" fr="0" spreadMethod="pad"/>')
    var body = String('</defs><g style="fill:url(#c)">',
        '<rect width="100" height="140"/>',
        '<rect width="70" height="140" fill="red" style="fill:inherit"/>',
        '<rect width="100" height="140" fill="url(#b)" style="fill:orange"/>',
        '<rect width="100" height="140" fill="red" style="fill: black; fill: url(#a);"/>',
        '<rect width="100" height="140" style="fill:none;stroke:blue;stroke-linecap:round;stroke-linejoin:round"/>',
        '</g></svg>')
    var doc = read_ordinary(Source(String(root,colors,g,'<radialGradient id="c" href="#b"></radialGradient>',body),0,1))
    var p = doc.studio.path_paint(0)
    assert p.color == 0xe74927FF and p.ramp.end == 0xfadd19FF
    assert p.ramp.stops.count() == 2 and p.ramp.stops.offsets[0] == 0.25 and p.ramp.stops.colors[1] == 0xFF0000FF
    assert p.ramp.stops.alpha(1) == 128 and p.ramp.stops.alpha(3) == 0
    assert p.ramp.radial and p.ramp.x == 50 and p.ramp.y == 70 and p.ramp.u == 90
    assert doc.studio.path_paint(1) == p
    assert doc.studio.path_paint(2).color == 0xffa500ff and not doc.studio.path_paint(2).ramp.end
    var q = doc.studio.path_paint(3)
    assert not q.ramp.radial and q.ramp.u == 100 and q.ramp.end == 0xfadd19FF
    assert not doc.studio.path_paint(4).ramp.end
    var plain = convert(doc)
    var again = read_ordinary(Source(plain,0,2))
    assert convert(again) == plain
    var tail = String('</defs>',TRIANGLE,'</svg>')
    for bad in ['<linearGradient id="m" href="#m"/>','<linearGradient id="c" href="#d"/><linearGradient id="d" href="#c"/>',
                '<linearGradient id="c" x:href="file.svg#a"/>','<linearGradient id="c" x:href="#a" href="#b"/>',
                '<linearGradient id="c" i:href="#a"/>','<linearGradient id="c" href="#a"><stop offset="0"/></linearGradient>',
                '<radialGradient id="d" href="#b" cx="12"/>','<radialGradient id="c" href="#a" fx=".4"/>',
                '<linearGradient id="c"><stop offset="0" style="stop-opacity:1.5"/><stop offset="1"/></linearGradient>',
                '<linearGradient id="c"><stop offset="0" style="color:red"/><stop offset="1"/></linearGradient>']:
        reject(String(root,colors,g,bad,tail))
    for middle in ['<stop offset="1.5"/>','<stop offset="0"/>','<stop offset=".9999999"/>',
                   '<stop offset=".3"/><stop offset=".2"/>','<stop offset=".7"/><stop offset="70%"/>',
                   '<stop offset=".1"/><stop offset=".2"/><stop offset=".3"/><stop offset=".4"/><stop offset=".5"/>']:
        reject(String(root,'<linearGradient id="s"><stop/>',middle,'<stop offset="1"/></linearGradient>',tail))
    print("Gradient templates, namespace resolution, CSS precedence, inheritance and rejection passed")


def relative_gradients() raises:
    var stops = String('<stop id="s" offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/>')
    var body = String('<defs><linearGradient id="paint">',stops,'</linearGradient></defs>',
        '<path d="M30 10C110 10 110 130 30 130Z" fill="url(#paint)" stroke="red" stroke-width="12" stroke-linejoin="round" stroke-linecap="round"/>',
        '<rect x="10" y="30" width="150" height="80" fill="url(#paint)" transform="matrix(0 1 -1 0 240 0)"/>')
    for n in [1,17,4096]:
        var doc = read_ordinary(Source(String(ROOT,body,'</svg>'),0,n))
        var a = doc.studio.path_paint(0)
        assert a.ramp.x == 30 and a.ramp.u == 90 and a.ramp.y == 10 and a.ramp.v == 10
        assert a.ramp.sample(a.color,60,80) == 0x800080FF
        var b = doc.studio.path_paint(1).ramp
        assert b.x == 210 and b.u == 210 and b.y == 10 and b.v == 160
        var again = read_ordinary(Source(convert(doc),0,n))
        assert convert(again) == convert(doc)
    var start = String(ROOT,'<defs><radialGradient id="r"')
    var tail = String('>',stops,'</radialGradient></defs><rect x="20" y="30" width="140" height="80" fill="url(#r)" transform="skewX(45)"/></svg>')
    var disk = read_ordinary(Source(String(start,' gradientUnits="objectBoundingBox" gradientTransform="translate(-.25 .25)"',tail),0,1))
    var r = disk.studio.path_paint(0).ramp
    assert r.radial and abs(r.x-145) < 1e-10 and r.y == 90 and abs(r.u-215) < 1e-10
    assert r.v == 90 and abs(r.sx-40) < 1e-10 and r.sy == 40
    var shifted = read_ordinary(Source(String(start,' cx="-25%" cy="150%" r=".25"',tail),0,1))
    var s = shifted.studio.path_paint(0).ramp
    assert abs(s.x-135) < 1e-10 and s.y == 150 and abs(s.u-170) < 1e-10
    for bad in [' cx="25px"',' r="0"',' fx="25%"',' cy="12%%"',' gradientUnits="invalid"',' x2="1"',' gradientTransform="scale(1 0)"']:
        reject(String(start,bad,tail))
    print("Object gradients, tight cubic bounds, percentages, transforms and reuse passed")


def clipping_contracts() raises:
    var defs = String('<defs transform="translate(500)"><clipPath id="cut" transform="translate(3 4)" clip-rule="evenodd">',
        '<path transform="scale(2)" fill-rule="nonzero" d="M1 1H50V50H1Z M5 5H20V20H5Z"/>',
        '</clipPath></defs>')
    var mixed = String(ROOT,defs,TRIANGLE,'<g transform="translate(10 20)" opacity=".5" clip-path="url(#cut)">',
        TRIANGLE,TRIANGLE,'</g><rect width="200" height="100" transform="scale(2)" style="clip-path:url(#cut)"/>',
        '<g clip-path="url(#cut)" style="clip-path:none">',TRIANGLE,'</g></svg>')
    for chunk in [1,9,8192]:
        var d = read_ordinary(Source(mixed,0,chunk))
        assert len(d.studio.layers) == 4 and d.studio.clip_knots == 16
        assert d.studio.layers[1].style.opacity == 50
        assert d.studio.layers[1].boundary._knots[0].x == 15 and d.studio.layers[1].boundary._knots[0].y == 26
        assert d.studio.layers[1].boundary.even_odd and d.studio.layers[1].boundary._knots[3].loop == 4
        assert d.studio.layers[2].boundary._knots[0].x == 10 and d.studio.layers[2].boundary._knots[0].y == 12
        assert not d.studio.layers[3].boundary.count()
        var saved = convert(d)
        var reopened = read_ordinary(Source(saved,0,chunk))
        assert convert(reopened) == saved
        d.studio.release_clip(1)
        assert not d.studio.layers[1].boundary.count() and d.studio.layers[2].boundary.count() == 8
        d.studio.undo()
        assert convert(d) == saved
    var scaled = String('<svg xmlns="http://www.w3.org/2000/svg" width="200" height="200" ',
        'viewBox="-1e9 -1e9 2e9 2e9"><defs><clipPath id="cut"><circle r="1e9"/></clipPath></defs>',
        '<rect x="-1e9" y="-1e9" width="2e9" height="2e9" clip-path="url(#cut)"/></svg>')
    var small = read_ordinary(Source(scaled,0,1))
    assert 4 <= small.studio.clip_knots <= 64
    for bad_id in ["bad id","a)","nested#key","encoded%20id"]:
        reject(String(ROOT,TRIANGLE,'<defs><clipPath id="',bad_id,'">',TRIANGLE,
                      '</clipPath></defs><g clip-path="url(#',bad_id,')"/></svg>'))
    var start = String('<defs><clipPath id="other">')
    var end = String('</clipPath></defs>')
    for bad in [start+end,start+TRIANGLE+TRIANGLE+end,start+'<path d="M0 0H20V20"/>'+end,
                start+'<rect width="30" height="40" clip-path="url(#cut)"/>'+end,
                String('<defs><clipPath id="other" clipPathUnits="objectBoundingBox">',TRIANGLE,end),
                String('<g clip-path="url(#cut)"><g opacity=".3"/></g>'),
                String('<g opacity=".5"><g clip-path="url(#cut)"/></g>'),
                String('<g style="clip-path:url(#unknown)"/>'),String('<g clip-path="url(file.svg#cut)"/>'),
                String('<g clip-path="inherit"/>'),String('<g clip-rule="bad"/>')]:
        reject(String(ROOT,defs,TRIANGLE,bad,'</svg>'))
    var many = String(ROOT,TRIANGLE)
    for i in range(65):
        many += String('<defs><clipPath id="t',i,'">',TRIANGLE,end)
    reject(many+"</svg>")
    print("Passed local clipping, independent snapshots, transforms, release, winding and rejection")


def layer_contracts() raises:
    var label = String('<g xmlns:i="http://www.inkscape.org/namespaces/inkscape" i:groupmode="layer">')
    var mixed = String(ROOT,TRIANGLE,label,TRIANGLE,TRIANGLE,'</g>',label,'</g>',
        '<g fill="red" opacity=".3" style="opacity:.5">',TRIANGLE,
        '<g fill="blue">',TRIANGLE,'</g>',label,TRIANGLE,'</g></g>',
        TRIANGLE,'<g>',TRIANGLE,'</g></svg>')
    for chunk in [1,7,8192]:
        var d = read_ordinary(Source(mixed,0,chunk))
        assert len(d.studio.layers) == 5 and d.studio.current_layer == 4
        var sizes: List[Int] = [1,2,0,3,2]
        for i in range(5):
            assert len(d.studio.layers[i].slots) == sizes[i]
            assert d.studio.layers[i].style.opacity == (50 if i == 3 else 100)
        assert d.studio.path_paint(3).color == 0xff0000ff
        assert d.studio.path_paint(4).color == 0x0000ffff
        assert d.studio.path_paint(5).color == 0xff0000ff
        var saved = convert(d)
        var reopened = read_ordinary(Source(saved,0,chunk))
        assert convert(reopened) == saved
    var many = String(ROOT)
    for _ in range(64):
        many += String(label,TRIANGLE,'</g>')
    var limit = read_ordinary(Source(many+"</svg>",0,3))
    assert len(limit.studio.layers) == 64
    reject(String(many,TRIANGLE,"</svg>"))
    reject(String(many,label,"</g></svg>"))
    for bad in ['<g opacity="0"/>','<g opacity=".123"/>','<g opacity=".99"><g opacity=".5"/></g>',
                '<g opacity=".99"><g opacity="inherit"/></g>']:
        reject(String(ROOT,TRIANGLE,bad,'</svg>'))
    for i in range(BlendMode.COUNT):
        var mode = BlendMode(i)
        var svg = String(ROOT,TRIANGLE,'<g style="mix-blend-mode:',mode.css(),';opacity:0.65">',
                         TRIANGLE,'<g>',TRIANGLE,'</g></g>',TRIANGLE,'</svg>')
        var opened = read_ordinary(Source(svg,0,5))
        assert len(opened.studio.layers) == 3
        assert opened.studio.layers[1].style.mode == mode
        assert opened.studio.layers[1].style.opacity == 65
        var again = read_ordinary(Source(convert(opened),0,1))
        assert again.studio.layers[1].style == opened.studio.layers[1].style
    for invalid in ['<g style="mix-blend-mode:nope"/>','<g opacity=".5"><g style="mix-blend-mode:screen"/></g>',
                    '<rect width="10" height="10" style="mix-blend-mode:multiply"/>']:
        reject(String(ROOT,TRIANGLE,invalid,'</svg>'))
    print("Passed ordinary layer runs, empty layers, isolated opacity, round-trip and boundaries")


def stroke_contracts() raises:
    var svg = String(ROOT,'<defs><path id="elbow" d="M10 10H80V80"/></defs>',
        '<g fill="none" stroke="red" stroke-width="6" stroke-linecap="square" stroke-miterlimit="1.25">',
        '<use href="#elbow" transform="translate(10 0) scale(2)" style="stroke-linecap:inherit"/>',
        '<path d="M10 10H80V80" stroke-linejoin="bevel" transform="translate(10 0) scale(2)"/>',
        '<path d="M10 100H80" stroke-linecap="round"/><path d="M10 120H80" stroke-linecap="butt"/></g>',
        '<path fill="red" stroke="blue" d="M0 0H20V10Z"/>',
        '<rect x="35" y="40" width="180" height="100" fill="none" stroke="blue" stroke-opacity=".4" stroke-width="2"/>',
        '</svg>')
    var doc = read_ordinary(Source(svg,0,1))
    ref s = doc.studio
    assert len(s.marks) == 7
    assert s.marks[0].filled and s.curves[0]._knots == s.curves[1]._knots
    assert abs(s.bounds(0).x0-24) < 1e-6 and abs(s.bounds(0).y1-166) < 1e-6
    assert not s.marks[2].filled and s.marks[3].filled and s.curves[3].count() == 4
    assert s.marks[4].color == 0xFF0000FF and s.marks[5].color == 0x0000FFFF
    assert s.curves[5].compound() and s.curves[6].compound() and s.marks[6].color == 0x0000FF66
    var again = read_ordinary(Source(convert(doc),0,2))
    assert len(again.studio.marks) == 7 and again.studio.curves[5].compound()
    for bad in ['stroke-miterlimit="3px"','stroke-miterlimit=".99"','stroke-linecap="flat"',
                'stroke-linejoin="rounded"','stroke-dasharray="0 10"','stroke-width="400"',
                'transform="scale(2 1)"']:
        reject(String(ROOT,TRIANGLE,'<path fill="none" stroke="blue" ',bad,' d="M10 10H90V100"/></svg>'))
    # A 300-edge silhouette spends 44,850 unordered pairs. The next
    # instance after 93 takes the complete document over 4,194,304.
    var dense = String(ROOT,'<defs><path id="rail" d="M0 10')
    for _ in range(149):
        dense += 'h1'
    dense += '"/></defs><g fill="none" stroke="blue">'
    for _ in range(93):
        dense += '<use href="#rail"/>'
    var near = read_ordinary(Source(dense+"</g></svg>",0,1024))
    assert len(near.studio.marks) == 93 and near.studio.curves[92].count() == 300
    reject(dense+'<use href="#rail"/></g></svg>')
    print("Passed SVG default, inherited, reused and transformed stroke styles and separate borders")


def dash_contracts() raises:
    var group = String(ROOT,'<g transform="translate(10 10) scale(2)" fill="none" stroke="#125e98" stroke-width="3" ',
                       'stroke-linecap="round" stroke-linejoin="round" stroke-dasharray="8px , 12" stroke-dashoffset="-5">')
    var source = String(group,'<path d="M0 0H96"/><path style="stroke-dasharray:inherit;stroke-dashoffset:15" d="M0 0H96"/>',
                        '<path d="M0 20H96" stroke-dasharray="none"/><path d="M0 40H96" stroke-dasharray="0 0"/>',
                        '<path d="M0 60H96" stroke-dasharray="0,20"/><path d="M0 80H96" stroke-dasharray="10"/>',
                        '<path d="M0 90H96" stroke-dasharray="7 0"/></g></svg>')
    var doc = read_ordinary(Source(source,0,1))
    ref s = doc.studio
    assert len(s.marks) == 7 and s.marks[0].filled and s.curves[0].count() == 30
    assert s.curves[0]._knots == s.curves[1]._knots and s.marks[0].color == 0x125E98FF
    assert abs(s.bounds(0).x0-17) < 0.001 and abs(s.bounds(0).x1-199) < 0.001
    assert not s.marks[2].filled and not s.marks[3].filled and not s.marks[6].filled
    assert s.curves[4].count() == 20 and s.curves[5].count() == 30
    for invalid in ["-1","-0.1 1","1 2 3 4 5 6 7 8 9","2,","1,,1","1 -1","1% 2","1 2em","1 2,3,","0 .001",""]:
        reject(String(group,'<path d="M0 0H96"/><path d="M0 10H100" stroke-dasharray="',invalid,'"/></g></svg>'))
    reject(String(group,'<path d="M0 0H96V50Z" fill="blue" opacity=".5"/></g></svg>'))
    var multi = String(ROOT,'<g transform="scale(2)" fill="none" stroke="blue" stroke-width="2" ',
        'stroke-dasharray="12px , 6 3" stroke-dashoffset="-7">',
        '<path d="M0 10H96"/><path d="M0 10H96" style="stroke-dasharray:12 6,3,12 6 3;stroke-dashoffset:35"/>',
        '<path d="M0 40H96" stroke-dasharray="12 0 6 10" stroke-dashoffset="0"/>',
        '<rect x="10" y="50" width="80" height="40" fill="red" stroke-dasharray="12 8 2 8" stroke-dashoffset="0"/>',
        '<path d="M0 90H96" stroke-dasharray="0 0 0"/>',
        '<path d="M0 90H96" stroke-dasharray="2 0 12 0"/>',
        '<path d="M0 90H96" stroke-dasharray="2 4 6 8 10 12 14 16"/>',
        '</g></svg>')
    var result = read_ordinary(Source(multi,0,1))
    ref r = result.studio
    assert len(r.marks) == 8 and r.curves[0]._knots == r.curves[1]._knots
    assert r.curves[2].count() == 16 and r.curves[2]._knots[1].x == 36
    assert r.marks[3].color == 0xFF0000FF and r.marks[4].color == 0x0000FFFF
    assert r.curves[4].compound() and r.curves[5]._knots == r.curves[6]._knots
    assert r.curves[7].compound()
    reject(String(group,'<path d="M0 0H96" stroke-dashoffset="1%"/></g></svg>'))
    reject(String(group,'<path d="M0 0H96" stroke-dashoffset="1e11"/></g></svg>'))
    reject(String(group,'<path d="M0 0H96" transform="scale(2 3)"/></g></svg>'))
    var styled = String(ROOT,'<defs><path id="row" d="M5 10H100"/></defs>',
        '<g transform="scale(2)" fill="none" stroke="blue" stroke-width="4" stroke-dasharray="12 18">',
        '<use href="#row"/><use href="#row" y="20" stroke-linecap="square"/>',
        '<use href="#row" y="40" style="stroke-linecap:square;stroke-dasharray:0 30"/>',
        '<use href="#row" y="60" stroke-dashoffset="15"/></g></svg>')
    var opened = read_ordinary(Source(styled,0,2))
    assert len(opened.studio.marks) == 4
    assert opened.studio.curves[0].count() == 16 and opened.studio.curves[2].count() == 16
    assert abs(opened.studio.bounds(0).x0-10) < 1e-7 and abs(opened.studio.bounds(1).x0-6) < 1e-7
    assert abs(opened.studio.bounds(3).x0-40) < 1e-7
    var again = read_ordinary(Source(convert(opened),0,1))
    assert again.studio.curves[3]._knots == opened.studio.curves[3]._knots
    print("Passed SVG round dashes, negative phase, single-value repetition, inheritance and rejection")


def group_contracts() raises:
    var defs = String(ROOT,'<defs><g id="flag" transform="translate(10 5)"><title>Signal</title>',
                 '<g transform="translate(8 2)" id="inner"><path id="rim" d="M4 2V60H56Z"/>',
                 '<rect width="32" height="50" fill="red"/></g><rect x="22" width="5" height="20"/></g></defs>')
    var art = String(defs,'<use href="#flag" fill="blue" x="10" y="10"/>',
                 '<g fill="lime" transform="translate(50 12)"><use href="#inner"/></g>',
                 '<use href="#rim" x="100" y="101"/>',
                 '<g id="pair" opacity=".5"><rect x="20" width="30" height="10"/><rect width="45" height="20"/></g>',
                 '<use href="#pair" x="125" y="120" fill="blue"/></svg>')
    var doc = read_ordinary(Source(art,0,2))
    ref s = doc.studio
    assert len(s.marks) == 10 and len(s.layers) == 3
    assert s.marks[0].color == 0x0000FFFF and s.marks[1].color == 0xFF0000FF and s.marks[2].color == 0x0000FFFF
    assert s.curves[0]._knots[0].x == 32 and s.curves[0]._knots[0].y == 19
    assert s.curves[2]._knots[0].x == 42 and s.curves[2]._knots[0].y == 15
    assert s.marks[3].color == 0x00FF00FF and s.curves[3]._knots[0].x == 62
    assert s.marks[5].color == 0x000000FF and s.curves[5]._knots[0].x == 104
    assert s.marks[8].color == 0x0000FFFF and s.curves[8]._knots[0].x == 145
    assert s.layers[1].style.opacity == 50 and s.layers[2].style.opacity == 50
    for bad in ['<g id="a"><use href="#a"/></g>', '<g id="a"><use href="#flag"/></g><use href="#a"/>',
                '<defs><g id="a"><use href="#flag"/></g></defs>', '<g id="a"><defs/></g><use href="#a"/>',
                '<g id="flag"/>','<use href="#flag"><path d="M0 0H1V1Z"/></use>']:
        reject(String(defs,TRIANGLE,bad,'</svg>'))
    var huge = String(ROOT,'<defs><g id="too-many">',TRIANGLE)
    for _ in range(8192):
        huge += '<g/>'
    reject(String(huge,'</g></defs>',TRIANGLE,'<use href="#too-many"/></svg>'))
    var deep = String('<use href="#flag"/>')
    for _ in range(28):
        deep = String('<g>',deep,'</g>')
    reject(String(defs,deep,'</svg>'))
    var scaled = String('<svg xmlns="http://www.w3.org/2000/svg" width="200" height="200" ',
        'viewBox="-1e9 -1e9 2e9 2e9"><defs><g id="pair"><circle r="1e9"/></g></defs>',
        '<use href="#pair"/></svg>')
    var small = read_ordinary(Source(scaled,0,1))
    assert 4 <= small.studio.curves[0].count() <= 64
    print("Passed nested SVG group reuse, child IDs, alpha, order and truncation rejection")


def reuse_contracts() raises:
    var base = String(ROOT,'<defs fill="red"><rect id="tile" width="21" height="16" transform="translate(5,2)"/></defs>')
    var art = String(base,'<g transform="translate(10 20)" fill="blue"><use href="#tile" x="30" y="1in" transform="scale(2)"/></g>',
                     '<g fill="red" transform="translate(20 20)"><path id="art" d="M1 2L30 5L3 9Z"/></g>',
                     '<use xmlns:r="http://www.w3.org/1999/xlink" r:href="#art" style="fill:lime" x="80" y="10"/>',
                     '<use href="#tile" x="11" opacity=".4"></use></svg>')
    var doc = read_ordinary(Source(art,0,1))
    ref s = doc.studio
    assert len(s.marks) == 4
    assert s.marks[0].color == 0x0000FFFF and s.marks[1].color == 0xFF0000FF and s.marks[2].color == 0x00FF00FF
    assert s.curves[0]._knots[0].x == 80 and s.curves[0]._knots[0].y == 216
    assert s.curves[1]._knots[0].x == 21 and s.curves[2]._knots[0].x == 81
    assert s.curves[3]._knots[0].x == 16 and s.marks[3].color == 0x000000FF
    assert len(s.layers) == 2 and s.layers[1].style.opacity == 40
    for bad in ['<use/>','<use href="#unknown"/>','<use href="#tile" x="55%"/>','<use href="ext.svg#tile"/>',
                '<use id="self" href="#self"/>','<use href="#tile" id="a"/><use href="#a"/>',
                '<use href="#tile" width="15"/>','<use href="#tile"><g/></use>',
                '<use xmlns:r="urn:invalid" r:href="#tile"/>','<use href="#tile" xmlns:r="http://www.w3.org/1999/xlink" r:href="#tile"/>',
                '<defs><path id="a" d="M5 3Z"/></defs>','<use href="#later"/><rect id="later" width="20" height="10"/>']:
        reject(String(base,TRIANGLE,bad,'</svg>'))
    # A small file can otherwise trigger gigabytes of repeated path parsing.
    var spaces = String(" ")
    for _ in range(16):
        spaces += spaces.copy()
    var huge = String(ROOT,'<defs><path id="p" d="M0 0',spaces,'H1V1Z"/></defs>')
    for _ in range(513):
        huge += '<use href="#p"/>'
    reject(huge+'</svg>')
    print("Passed local SVG instances, independent styles, placement, XLink and rejection")


def current_color() raises:
    var art = String(ROOT,'<defs><path id="tile" d="M0 0H20V20Z" fill="currentColor"/></defs>',
        '<g color="red" fill="currentColor"><rect width="20" height="20"/>',
        '<rect x="32" width="20" height="20" fill="inherit" color="blue"/>',
        '<rect x="64" width="20" height="20" color="gold" style="color:currentColor"/>',
        '<rect x="96" width="20" height="20" fill="green" color="blue" ',
        'style="fill:CURRENTCOLOR;stroke:currentColor;stroke-linejoin:round;color:coral;stroke-opacity:.2"/>',
        '<use x="128" href="#tile" color="tomato"/>',
        '<use x="160" href="#tile" color="lime"/>',
        '<path d="M0 80H100" fill="none" stroke="currentColor" stroke-linecap="round" color="inherit"/>',
        '</g><rect y="48" width="20" height="20" fill="currentColor"/></svg>')
    var doc = read_ordinary(Source(art,0,1))
    ref s = doc.studio
    var expected: List[UInt32] = [0xff0000ff,0x0000ffff,0xff0000ff,0xff7f50ff,
                                  0xff6347ff,0x00ff00ff,0xff0000ff,0x000000ff]
    assert len(s.marks) == len(expected)
    var again = read_ordinary(Source(convert(doc),0,1))
    for i in range(len(expected)):
        assert s.marks[i].color == expected[i] and s.path_paint(i) == again.studio.path_paint(i)
    assert s.path_paint(3).outline == 0xff7f5033 and not s.marks[6].filled
    for invalid in ["none","bogus","url(#tile)"]:
        reject(String(ROOT,TRIANGLE,'<rect width="20" height="20" color="',invalid,'"/></svg>'))
    reject(String(ROOT,'<defs><linearGradient id="r"><stop stop-color="currentColor"/>',
        '<stop offset="1" stop-color="blue"/></linearGradient></defs>',TRIANGLE,'</svg>'))
    print("Passed currentColor inheritance, overrides, opacity, reuse and RGB re-import")


def named_paints() raises:
    var art = String(ROOT,'<defs><linearGradient id="r"><stop stop-color="CornflowerBlue"/>',
        '<stop offset="1" style="stop-color:PAPAYAWHIP"/></linearGradient></defs>',
        '<g fill="SlateGrey"><rect width="24" height="24" style="stroke:tomato;stroke-linejoin:round"/>',
        '<rect x="32" width="24" height="24" fill="url(#r)"/></g></svg>')
    var doc = read_ordinary(Source(art,0,1))
    ref s = doc.studio
    assert len(s.marks) == 2
    assert s.marks[0].color == 0x708090ff and s.path_paint(0).outline == 0xff6347ff
    assert s.marks[1].color == 0x6495edff and s.path_paint(1).ramp.end == 0xffefd5ff
    var again = read_ordinary(Source(convert(doc),0,1))
    for i in range(2):
        assert s.path_paint(i) == again.studio.path_paint(i)
    for invalid in ["","blueish","gray50","cy an","darkslategreyy","transparent","currentColour"]:
        reject(String(ROOT,TRIANGLE,'<rect width="20" height="20" fill="',invalid,'"/></svg>'))
    print("Passed inherited, inline and gradient named colors, re-import and unknown names")


def paint_alpha_contracts() raises:
    var art = String(ROOT,'<defs><path id="tile" d="M0 0H24V24H0Z"/>',
        '<linearGradient id="r"><stop stop-color="red" stop-opacity=".5"/>',
        '<stop offset="1" stop-color="blue"/></linearGradient></defs>',
        '<g fill="red" style="fill-opacity:.5"><use href="#tile"/>',
        '<rect x="35" width="24" height="24" opacity=".7"/>',
        '<rect x="70" width="24" height="24" stroke="blue" stroke-opacity=".125" stroke-linejoin="round"/>',
        '<rect x="105" width="24" height="24" fill="url(#r)"/></g>',
        '<path d="M10 80H210" fill="none" stroke="blue" stroke-opacity=".749"/>',
        '</svg>')
    reject(art)
    var doc = read_ordinary(Source(art,0,1),PaintAlpha.NEAREST)
    ref s = doc.studio
    assert len(s.marks) == 5
    assert s.marks[0].color == 0xFF000080 and s.marks[1].color == 0xFF000059
    assert s.marks[2].color == 0xFF000080 and s.path_paint(2).outline == 0x0000FF20
    assert s.marks[3].color == 0xFF000080 and s.path_paint(3).ramp.stops.alpha(0) == 128
    assert s.marks[4].filled and s.marks[4].color == 0x0000FFBF
    var again = read_ordinary(Source(convert(doc),0,1))
    for i in range(5):
        assert s.path_paint(i) == again.studio.path_paint(i)
    for attr in ['opacity=".001"','opacity=".999"','opacity="50%"','opacity="1.01"',
                 'opacity="-.1"','opacity=".5."','stroke="blue" opacity=".5"',
                 'stroke="blue" stroke-opacity=".001"','stroke="blue" stroke-opacity="0"']:
        var failed = False
        try:
            var bad = String(ROOT,TRIANGLE,'<path d="M0 0H20V20Z" ',attr,'/></svg>')
            _ = read_ordinary(Source(bad,0,1),PaintAlpha.NEAREST)
        except:
            failed = True
        assert failed
    print("Passed exact and rounded paint opacity, use, outlines and plain re-import")


def contracts() raises:
    current_color()
    named_paints()
    paint_alpha_contracts()
    group_contracts()
    reuse_contracts()
    stroke_contracts()
    dash_contracts()
    clipping_contracts()
    layer_contracts()
    relative_gradients()
    gradient_templates()
    var text = String('<?xml version="1.0" encoding="utf-8"?>',
        '<svg width="2in" height="1in" viewBox="0 0 48 48" xmlns="http://www.w3.org/2000/svg">',
        '<title>Crème</title><!-- sample --><defs/>',
        '<g fill="purple" stroke="#fa4214" stroke-linecap="round" stroke-linejoin="round"',
        ' stroke-opacity="0.2549019607843137" transform="translate(5,-1) scale(2)">',
        '<rect x="1" y="3" width="5" height="4" fill="#fff" ',
        'style="fill:rgb(28, 136, 117);stroke-width: 2px;fill-opacity:0.5019607843137255"/>',
        '<ellipse rx="3" ry="5" cy="7" stroke="none" fill="inherit"/>',
        '<polyline fill="none" points="0,1 3,4 5,6"/></g></svg>')
    for chunk in [1,7,8192]:
        var d = read_ordinary(Source(text,0,chunk))
        assert d.width == 192 and abs(d.height-96) < 1e-12
        assert len(d.studio.marks) == 3
        assert d.studio.path_paint(0) == PathPaint(0x1c887580,8,True,0xfa421441)
        assert d.studio.path_paint(1) == PathPaint(0x800080ff,1,True)
        assert d.studio.path_paint(2) == PathPaint(0xfa421441,4,False)
        assert d.studio.curves[0]._knots[0].x == 62 and d.studio.curves[0]._knots[0].y == 10
        var plain = convert(d)
        var again = read_ordinary(Source(plain,0,chunk))
        assert convert(again) == plain
    var metric = read_ordinary(Source(String('<svg xmlns="http://www.w3.org/2000/svg" width="25.4mm" height="2.54cm">',TRIANGLE,"</svg>"),0,3))
    assert abs(metric.width-96) < 1e-12 and abs(metric.height-96) < 1e-12
    var start = String('<defs><linearGradient id="a" gradientUnits="userSpaceOnUse" x1="10" y1="20" x2="90" y2="20">')
    var stops = String('<stop offset="0" stop-color="red"/><stop offset="100%" stop-color="#00f"/>')
    var finish = String('</linearGradient></defs>')
    var painted = String('<rect width="100" height="70" fill="url(#a)" transform="matrix(2 0 1 1 0 0)"/>')
    var text_ramp = String(ROOT,start,stops,finish,painted,painted,"</svg>")
    var ramp_doc = read_ordinary(Source(text_ramp,0,1))
    var style = ramp_doc.studio.path_paint(0)
    assert style.ramp.end == 0x0000FFFF and style.color == 0xFF0000FF
    assert style.ramp.sample(style.color,125,25) == 0x800080FF
    var output = convert(ramp_doc)
    var reread = read_ordinary(Source(output,0,3))
    assert convert(reread) == output
    var radial = String('<defs><radialGradient id="a" gradientUnits="userSpaceOnUse" cx="5" cy="6" r="10"')
    var tail = String('>',stops,'</radialGradient></defs>',painted,'</svg>')
    var disk = read_ordinary(Source(String(ROOT,radial,' gradientTransform="scale(2 3)"',tail),0,2))
    var d = disk.studio.path_paint(0).ramp
    assert d.radial and d.x == 38 and d.y == 18 and d.u == 78 and d.v == 18 and d.sx == 30 and d.sy == 30
    var disk_svg = convert(disk)
    var disk_again = read_ordinary(Source(disk_svg,0,3))
    assert convert(disk_again) == disk_svg
    var wide = String('<defs><radialGradient id="a" gradientUnits="userSpaceOnUse" cx="0" cy="0" r="1000001"')
    var large = read_ordinary(Source(String(ROOT,wide,tail),0,1))
    var large_again = read_ordinary(Source(convert(large),0,1))
    assert large_again.studio.path_paint(0) == large.studio.path_paint(0)
    for bad in [' fx="9"',' spreadMethod="repeat"',' gradientTransform="scale(0)"']:
        reject(String(ROOT,radial,bad,tail))
    for bad in [String(painted),start+finish,start+stops+stops+finish,
                start+stops+finish+'<path fill="url(#a)" d="M0 0L100 0L0 100"/>',
                String('<g id="a"/><g id="a"/>'),
                start+stops+finish+start+stops+finish,start+stops+finish+'<g id="a"/>',
                String('<rect width="30" height="40" fill="url(https://example.invalid/x)"/>')]:
        reject(String(ROOT,TRIANGLE,bad,"</svg>"))
    var unpainted = String(ROOT,'<g fill-rule="evenodd" fill="none" stroke="red" stroke-linejoin="round" stroke-linecap="round">',
        '<path d="M0 0L20 0L0 20Z"/><path fill-rule="nonzero" d="M0 0L4 4H0Z"/></g></svg>')
    var strokes = read_ordinary(Source(unpainted,0,1))
    var restored = read_ordinary(Source(convert(strokes),0,2))
    assert restored.studio.curves[0].even_odd and not restored.studio.curves[1].even_odd
    var good = String(ROOT,TRIANGLE)
    var valid = good+"</svg>"
    for tail in ['<path d="M3 4 C5"/>','<script/>','<use href="#x"/>','<text>x</text>',
                 '<g opacity="0.999"/>','<defs><path d="M0 0"/></defs>','<g>','</g>',
                 '<g fill="red" fill="blue"/>','<g onclick="test"/>','<g id="&amp;"/>',
                 '<g transform="translate(3,)"/>','<g transform="scale(4-)"/>',
                 '<rect width="20" height="0"/>','<path d="M0 0L4 4H0Z" fill-rule="parity"/>',
                 '<g style="fill:url(#x)"/>','<g id="moxi-ink"/>','<svg/>',
                 '<g xmlns="other"/>','<g xmlns:inkscape="other" inkscape:label="s"/>',
                 '<metadata>stale</metadata>','<metadata><drawing/></metadata>','<!--x--y-->','<g>unexpected</g>',
                 '<path fill="rgb(256,0,0)" d="M0 0H20V10Z"/>',
                 '<polygon points="0,0 10,0 10,10" fill-opacity="0.5"/>',
                 '<path fill="red" stroke="blue" opacity=".4" d="M0 0H20V10Z"/>',
                 '<path fill="red" stroke="blue" stroke-linejoin="round" stroke-linecap="round" d="M0 0H20V10"/>',
                 '<path fill="red" stroke="blue" stroke-linejoin="round" stroke-linecap="round" stroke-opacity="0" d="M0 0H20V10Z"/>',
                 '<path fill="red" stroke="blue" stroke-linejoin="round" stroke-linecap="round" opacity="0.2" d="M0 0H20V10Z"/>',
                 '<path fill="red" stroke="blue" stroke-linejoin="round" stroke-linecap="round" transform="scale(2 1)" d="M0 0H20V10Z"/>']:
        reject(String(good,tail,"</svg>"))
    reject(valid+"garbage")
    reject(String(valid,valid))
    reject(String("<!DOCTYPE svg>",valid))
    reject(String('<?xml version="1.0" encoding="utf-16"?>',valid))
    reject(String("<?xml-stylesheet?>",valid))
    reject(String(ROOT,"</svg>"))
    var inner = String(TRIANGLE)
    for _ in range(30):
        inner = String("<g>",inner,"</g>")
    _ = read_ordinary(Source(String(ROOT,inner,"</svg>"),0,13))
    reject(String(ROOT,"<g>",inner,"</g></svg>"))
    for fixture in ["moth","marigold"]:
        with open(String("examples/vector_editor/fixtures/",fixture,".svg"),"r") as f:
            var d = read_ordinary(Source(f.read(),0,17))
            assert len(d.studio.marks) == (19 if fixture == "moth" else 43)
    print("Passed shared SVG input, short reads, independent alpha, transforms, limits, rejection and fixtures")


def many() raises:
    var text = String(ROOT)
    for _ in range(100000):
        text += TRIANGLE
    var start = perf_counter_ns()
    var d = read_ordinary(Source(text+"</svg>",0,8192))
    var elapsed = perf_counter_ns()-start
    assert len(d.studio.marks) == 100000 and d.studio.curve_knots_used == 300000
    print("100000 ordinary triangles, bytes",text.byte_length()+6,"ns",elapsed)
    reject(String(text,TRIANGLE,"</svg>"))


def repeated_strokes() raises:
    var text = String(ROOT,'<defs><path id="p" d="M10 10H80"/></defs><g fill="none" stroke="blue">')
    for _ in range(100000):
        text += '<use href="#p"/>'
    var start = perf_counter_ns()
    var d = read_ordinary(Source(text+"</g></svg>",0,8192))
    var elapsed = perf_counter_ns()-start
    assert len(d.studio.marks) == 100000 and d.studio.curve_knots_used == 400000
    assert d.studio.curves[99999].closed and d.studio.marks[99999].filled
    var slots = 0
    for i in range(len(d.studio.curves)):
        slots += d.studio.curves[i]._knots.capacity()
    print("Retained knot slots",slots)
    print("100000 repeated butt strokes, bytes",text.byte_length()+10,"ns",elapsed)


def clones() raises:
    var text = String(ROOT,'<defs><path id="p" d="M10 10L80 20L20 80Z"/></defs>')
    for _ in range(100000):
        text += '<use href="#p"/>'
    var start = perf_counter_ns()
    var d = read_ordinary(Source(text+"</svg>",0,8192))
    var elapsed = perf_counter_ns()-start
    assert len(d.studio.marks) == 100000 and d.studio.curve_knots_used == 300000
    print("100000 independent SVG clones, bytes",text.byte_length()+6,"ns",elapsed)


def main() raises:
    var args = argv()
    if len(args) == 4 and args[1] == "--convert":
        with open(args[2],"r") as source:
            var d = read_ordinary(Source(source.read(),0,8192),PaintAlpha.NEAREST)
            with open(args[3],"w") as output:
                output.write(convert(d))
    elif len(args) == 2 and args[1] == "--strokes":
        repeated_strokes()
    elif len(args) == 2 and args[1] == "--clones":
        clones()
    elif len(args) == 2 and args[1] == "--many":
        many()
    else:
        contracts()
