"""Resolve preceding local gradient definitions without external resources."""
from std.collections import Set
from .gradient import Gradient
from .svg_geometry import length_value, transform
from .svg_import import SvgImportTransform, _PathNumbers
from .bezier import BezierPath, bezier_geometry_bounds
from .svg_markup import Attributes
from .svg_style import _paint, _opacity


def _coordinate(a: Attributes, key: String, fallback: String, box: Bool) raises -> Float64:
    if not box:
        return length_value(a.get(key))
    var text = String(a.get(key,fallback).strip())
    var p = _PathNumbers(text)
    var n = p.number(False)
    if p.position == text.byte_length():
        return n
    if p.position+1 == text.byte_length() and text.endswith("%"):
        return n/100
    raise Error("Expected gradient fraction or percent")


struct Stops(ImplicitlyCopyable):
    var first: UInt32
    var ramp: Gradient
    var boxed: Bool
    var colors_only: Bool

    def __init__(out self, first: UInt32, ramp: Gradient, boxed: Bool = False):
        self.first = first
        self.ramp = ramp
        self.boxed = boxed
        self.colors_only = False

    def fitted(self, path: BezierPath) raises -> Self:
        var bounds = bezier_geometry_bounds(path)
        var box = SvgImportTransform(bounds.x1-bounds.x0,0,0,bounds.y1-bounds.y0,bounds.x0,bounds.y0)
        return Self(self.first,self.transformed(box))

    def transformed(self, m: SvgImportTransform) raises -> Gradient:
        var r = self.ramp
        if not r.valid() or not m.valid() or m.a*m.d == m.b*m.c:
            raise Error("Invalid gradient transform")
        var result = r.mapped(m.a*r.x+m.c*r.y+m.e,m.b*r.x+m.d*r.y+m.f,m.a,m.b,m.c,m.d)
        if not result.valid():
            raise Error("Transformed gradient exceeds limits")
        return result


struct Definitions(Movable):
    var ids: Set[String]
    var paints: Dict[String,Stops]
    var current: String
    var building: Stops

    def __init__(out self):
        self.ids = Set[String]()
        self.paints = Dict[String,Stops]()
        self.current = ""
        self.building = Stops(0,Gradient())

    def register_id(mut self, a: Attributes) raises:
        if a.index("id") >= 0:
            var key = a.get("id")
            if key in self.ids:
                raise Error("Duplicate SVG id")
            self.ids.add(key)

    def begin(mut self, a: Attributes, radial: Bool) raises:
        var key = a.get("id")
        var units = a.get("gradientUnits","objectBoundingBox")
        var box = units == "objectBoundingBox"
        if not 1 <= key.byte_length() <= 128 or (not box and units != "userSpaceOnUse"):
            raise Error("Expected simple SVG gradient")
        var has_geometry = False
        for attr in a.keys:
            if attr == "id" or attr == "href":
                continue
            if attr == "spreadMethod" and a.get(attr) == "pad":
                continue
            has_geometry = True
            if attr == "gradientUnits" or attr == "gradientTransform":
                continue
            if radial and (attr == "cx" or attr == "cy" or attr == "r" or attr == "fx" or attr == "fy" or attr == "fr"):
                continue
            if not radial and (attr == "x1" or attr == "y1" or attr == "x2" or attr == "y2"):
                continue
            raise Error("Unsupported gradient attribute")
        for byte in key.as_bytes():
            var v = Int(byte)
            if not (48 <= v <= 57 or 65 <= v <= 90 or 97 <= v <= 122 or v == 45 or v == 95):
                raise Error("Unsupported gradient id")
        self.current = key
        var base = Stops(0,Gradient())
        if a.index("href") >= 0:
            var link = a.get("href")
            if not link.startswith("#"):
                raise Error("Expected local gradient template")
            base = self.resolve(String("url(",link,")"))
            if not base.colors_only:
                if has_geometry or base.ramp.radial != radial:
                    raise Error("Unsupported partial gradient inheritance")
                self.building = base
                return
        var r: Gradient
        if radial:
            var x = _coordinate(a,"cx","50%",box)
            var y = _coordinate(a,"cy","50%",box)
            var size = _coordinate(a,"r","50%",box)
            if size <= 0:
                raise Error("Expected positive gradient radius")
            if ((a.index("fx") >= 0 and _coordinate(a,"fx","",box) != x)
                    or (a.index("fy") >= 0 and _coordinate(a,"fy","",box) != y)
                    or (a.index("fr") >= 0 and _coordinate(a,"fr","",box) != 0)):
                raise Error("Unsupported off-center focus")
            r = Gradient(0,x,y,x+size,y,True,0,size)
        else:
            r = Gradient(0,_coordinate(a,"x1","0",box),_coordinate(a,"y1","0",box),
                         _coordinate(a,"x2","1",box),_coordinate(a,"y2","0",box))
        if a.index("gradientTransform") >= 0:
            var m = transform(SvgImportTransform.identity(),a.get("gradientTransform"))
            r.end = 255
            r = Stops(0,r).transformed(m)
        r.end = base.ramp.end
        r.stops = base.ramp.stops
        self.building = Stops(base.first,r,box)
        self.building.colors_only = not has_geometry

    def stop(mut self, a: Attributes) raises:
        if self.building.ramp.end:
            raise Error("Stops after final color or inherited stops")
        for attr in a.keys:
            if (attr != "offset" and attr != "id" and attr != "style"
                    and attr != "stop-opacity" and attr != "stop-color"):
                raise Error("Unsupported gradient stop attribute")
        var offset = _coordinate(a,"offset","0",True)
        var paint = a.get("stop-color","black")
        var opacity = a.get("stop-opacity","1")
        if a.index("style") >= 0:
            var text = a.get("style")
            for declaration in text.split(";"):
                if declaration.strip().byte_length() == 0:
                    continue
                var pair = declaration.split(":")
                if len(pair) != 2:
                    raise Error("Malformed stop style")
                var key = String(pair[0].strip())
                if key == "stop-color":
                    paint = String(pair[1].strip())
                elif key == "stop-opacity":
                    opacity = String(pair[1].strip())
                else:
                    raise Error("Unsupported gradient stop style")
        var alpha = UInt32(_opacity(String(opacity.strip()))*255+0.5)
        var color = _paint(String(paint.strip()))
        if not color:
            raise Error("Expected solid gradient stop")
        if not self.building.first and offset == 0:
            self.building.first = color
            self.building.ramp.stops.set_alpha(0,alpha)
        elif self.building.first and offset == 1:
            self.building.ramp.end = color
            self.building.ramp.stops.set_alpha(self.building.ramp.stops.count()+1,alpha)
        elif self.building.first:
            var i = self.building.ramp.stops.count()
            self.building.ramp.stops.insert(i,offset,color,alpha)
        else:
            raise Error("Invalid gradient stop positions")

    def finish(mut self) raises:
        if not self.building.ramp.valid() or not self.building.first:
            raise Error("Incomplete gradient")
        self.paints[self.current] = self.building
        self.current = ""

    def resolve(self, value: String) raises -> Stops:
        if not value.startswith("url(#") or not value.endswith(")"):
            raise Error("Unsupported paint reference")
        var key = String(from_utf8=value.as_bytes()[5:value.byte_length()-1])
        var stops = self.paints.get(key,Stops(0,Gradient()))
        if not stops.ramp.end:
            raise Error("Missing local gradient")
        return stops
