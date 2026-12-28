"""Resolve ordinary SVG coordinates and normalize primitives to the path grammar."""
from std.math import cos, sin, tan
from .svg_import import SvgImportTransform, _PathNumbers
from .svg_markup import Attributes, _space
from .studio import MAX_PATH_KNOTS


def _next(p: _PathNumbers) -> Int:
    if p.position >= p.source.byte_length():
        return -1
    return Int(p.source.as_bytes()[p.position])


def _argument(mut p: _PathNumbers, first: Bool) raises -> Float64:
    if not first and not _space(_next(p)) and _next(p) != 44:
        raise Error("Missing SVG number separator")
    return p.number(not first)


def length_value(text: String, physical: Bool = True) raises -> Float64:
    var p = _PathNumbers(text)
    var value = p.number(False)
    var suffix = String(from_utf8=text.as_bytes()[p.position:])
    if suffix == "" or suffix == "px":
        return value
    if physical:
        if suffix == "in":
            return value*96
        if suffix == "cm":
            return value*96/2.54
        if suffix == "mm":
            return value*96/25.4
        if suffix == "pt":
            return value*96/72
        if suffix == "pc":
            return value*16
    raise Error("Unsupported SVG length")


def viewport(attrs: Attributes) raises -> Tuple[Float64,Float64,SvgImportTransform]:
    var explicit = attrs.index("width") >= 0
    if explicit != (attrs.index("height") >= 0) or attrs.index("transform") >= 0:
        raise Error("Invalid SVG viewport")
    var w = length_value(String(attrs.get("width","0").strip()))
    var h = length_value(String(attrs.get("height","0").strip()))
    var matrix = SvgImportTransform.identity()
    if attrs.index("viewBox") >= 0:
        var p = _PathNumbers(attrs.get("viewBox"))
        var x = _argument(p,True)
        var y = _argument(p,False)
        var vw = _argument(p,False)
        var vh = _argument(p,False)
        p.space()
        if _next(p) >= 0 or vw <= 0 or vh <= 0:
            raise Error("Invalid SVG viewBox")
        if not explicit:
            w = vw
            h = vh
        var sx = w/vw
        var sy = h/vh
        var aspect = String(attrs.get("preserveAspectRatio","xMidYMid meet").strip())
        if aspect == "xMidYMid" or aspect == "xMidYMid meet":
            sx = min(sx,sy)
            sy = sx
        elif aspect != "none":
            raise Error("Unsupported SVG aspect")
        matrix = SvgImportTransform(sx,0,0,sy,(w-vw*sx)/2-x*sx,(h-vh*sy)/2-y*sy)
    if not (w > 0 and w <= 1e6 and h > 0 and h <= 1e6 and matrix.valid()):
        raise Error("Missing or excessive SVG page dimensions")
    return w,h,matrix


def _compose(x: SvgImportTransform, y: SvgImportTransform) raises -> SvgImportTransform:
    var m = SvgImportTransform(x.a*y.a+x.c*y.b,x.b*y.a+x.d*y.b,
                               x.a*y.c+x.c*y.d,x.b*y.c+x.d*y.d,
                               x.a*y.e+x.c*y.f+x.e,x.b*y.e+x.d*y.f+x.f)
    if not m.valid():
        raise Error("SVG transform bound")
    return m


def _matrix(name: String, v: List[Float64]) raises -> SvgImportTransform:
    var n = len(v)
    if name == "matrix" and n == 6:
        return SvgImportTransform(v[0],v[1],v[2],v[3],v[4],v[5])
    if name == "translate" and 1 <= n <= 2:
        return SvgImportTransform(1,0,0,1,v[0],v[1] if n == 2 else 0)
    if name == "scale" and 1 <= n <= 2:
        return SvgImportTransform(v[0],0,0,v[n-1],0,0)
    if n > 0:
        var angle = v[0]*(Float64(3.141592653589793)/180)
        if name == "rotate" and (n == 1 or n == 3):
            var x = v[1] if n == 3 else Float64(0)
            var y = v[2] if n == 3 else Float64(0)
            var c = cos(angle)
            var s = sin(angle)
            return SvgImportTransform(c,s,-s,c,x-c*x+s*y,y-s*x-c*y)
        if name == "skewX" and n == 1:
            return SvgImportTransform(1,0,tan(angle),1,0,0)
        if name == "skewY" and n == 1:
            return SvgImportTransform(1,tan(angle),0,1,0,0)
    raise Error("Invalid SVG transform")


def transform(parent: SvgImportTransform, text: String) raises -> SvgImportTransform:
    var p = _PathNumbers(text)
    p.space()
    var local = SvgImportTransform.identity()
    while True:
        var start = p.position
        while 65 <= _next(p) <= 90 or 97 <= _next(p) <= 122:
            p.position += 1
        var name = String(from_utf8=text.as_bytes()[start:p.position])
        p.space()
        if _next(p) != 40:
            raise Error("Expected SVG transform arguments")
        p.position += 1
        var values = List[Float64]()
        while True:
            if len(values) >= 6:
                raise Error("Excessive SVG transform arguments")
            values.append(_argument(p,len(values) == 0))
            var last = p.position
            p.space()
            if _next(p) == 41:
                break
            p.position = last
        p.position += 1
        local = _compose(local,_matrix(name,values))
        var end = p.position
        p.space()
        if _next(p) < 0:
            return _compose(parent,local)
        if _next(p) == 44:
            p.position += 1
            p.space()
        elif p.position == end:
            raise Error("Missing SVG transform separator")


def geometry_key(name: String, key: String) -> Bool:
    if name == "path":
        return key == "d"
    if name == "rect":
        return key == "x" or key == "y" or key == "width" or key == "height" or key == "rx" or key == "ry"
    if name == "circle" or name == "ellipse":
        return key == "cx" or key == "cy" or (key == "r" if name == "circle" else key == "rx" or key == "ry")
    if name == "line":
        return key == "x1" or key == "y1" or key == "x2" or key == "y2"
    return (name == "polygon" or name == "polyline") and key == "points"


def _coord(a: Attributes, key: String) raises -> Float64:
    return length_value(String(a.get(key,"0").strip()),False)


def primitive(name: String, a: Attributes) raises -> String:
    if name == "path":
        return a.get("d")
    if name == "rect":
        var x = _coord(a,"x")
        var y = _coord(a,"y")
        var w = _coord(a,"width")
        var h = _coord(a,"height")
        var rx = _coord(a,"rx")
        var ry = _coord(a,"ry")
        if a.index("rx") < 0:
            rx = ry
        if a.index("ry") < 0:
            ry = rx
        if w <= 0 or h <= 0 or rx < 0 or ry < 0 or x+w == x or y+h == y:
            raise Error("Invalid SVG rectangle")
        rx = min(w/2,rx)
        ry = min(h/2,ry)
        if rx == 0 or ry == 0:
            return String("M",x," ",y,"H",x+w,"V",y+h,"H",x,"Z")
        var arc = String("A",rx," ",ry," 0 0 1 ")
        return String("M",x+rx," ",y,"H",x+w-rx,arc,x+w," ",y+ry,
                      "V",y+h-ry,arc,x+w-rx," ",y+h,"H",x+rx,arc,x," ",y+h-ry,
                      "V",y+ry,arc,x+rx," ",y,"Z")
    if name == "circle" or name == "ellipse":
        var x = _coord(a,"cx")
        var y = _coord(a,"cy")
        var rx = _coord(a,"r" if name == "circle" else "rx")
        var ry = rx if name == "circle" else _coord(a,"ry")
        if rx <= 0 or ry <= 0:
            raise Error("Invalid SVG ellipse")
        var arc = String("A",rx," ",ry," 0 0 1 ")
        return String("M",x+rx," ",y,arc,x," ",y+ry,arc,x-rx," ",y,
                      arc,x," ",y-ry,arc,x+rx," ",y,"Z")
    if name == "line":
        var x = _coord(a,"x1")
        var y = _coord(a,"y1")
        var u = _coord(a,"x2")
        var v = _coord(a,"y2")
        if x == u and y == v:
            raise Error("Degenerate SVG line")
        return String("M",x," ",y,"L",u," ",v)
    if name == "polygon" or name == "polyline":
        var p = _PathNumbers(a.get("points"))
        var path = String()
        var count = 0
        while True:
            if count == MAX_PATH_KNOTS:
                raise Error("SVG point pair cap")
            var x = _argument(p,count == 0)
            var y = _argument(p,False)
            path += String("M" if count == 0 else "L",x," ",y)
            count += 1
            var last = p.position
            p.space()
            if _next(p) < 0:
                break
            p.position = last
        if name == "polygon":
            path += "Z"
        return path^
    raise Error("Unsupported SVG geometry")
