"""Strict ordinary SVG import shared by all Ink hosts.

Build private author geometry in paint order and return it only after the
matching root end and EOF. Never use this as editable-metadata recovery.
"""
from .drawing_svg import DrawingSvgSource, DrawingSvgDocument
from .svg_markup import Attributes, Markup
from .svg_geometry import viewport, transform, geometry_key, primitive, length_value, _compose
from .svg_reuse import Templates
from .svg_clip import ClipDefinitions
from .svg_gradient import Definitions, Stops
from .gradient import Gradient
from .curve_mix import PAIR_LIMIT
from .parallel import JoinStyle
from .stroke_style import expand_uniform, CapStyle
from .bezier import BezierPath
from .dashes import DashGuide
from .svg_style import PaintAlpha, Presentation, _opacity
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, TILE_BYTES
from moxi.pixel_transform import PixelTransform, SMOOTH
from .svg_image import ImagePlacement, image_placement
from .svg_import import SvgImportTransform, import_svg_path
from moxi.compositing import BlendMode
from .studio import MAX_PATH_KNOTS, PIXEL_BUDGET, PixelOrigin, Layer, LayerStyle, MAX_LAYERS
from std.math import abs

comptime _SVG = "http://www.w3.org/2000/svg"
comptime _INK = "http://www.inkscape.org/namespaces/inkscape"
comptime _XLINK = "http://www.w3.org/1999/xlink"
comptime _SOD = "http://sodipodi.sourceforge.net/DTD/sodipodi-0.dtd"
comptime _RDF = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
comptime _CC = "http://creativecommons.org/ns#"
comptime _DC = "http://purl.org/dc/elements/1.1/"


struct _Content:
    comptime IMAGE = -4
    comptime TEMPLATE_GROUP = -3
    comptime USE = -2
    comptime TEMPLATE = -1
    comptime GROUP = 0
    comptime SHAPE = 1
    comptime DEFS = 2
    comptime CLIP = 3
    comptime SILHOUETTE = 4
    comptime GRADIENT = 5
    comptime STOP = 6
    comptime TEXT = 7
    comptime METADATA = 8
    comptime RDF = 9
    comptime VIEW = 10


@fieldwise_init
struct _Frame(Copyable):
    var tag: String
    var scope: Int
    var content: Int
    var style: Presentation
    var matrix: SvgImportTransform
    var stops: Stops
    var owner: Int
    var isolated: Bool


def _percent(opacity: Float64) raises -> Int:
    var percent = Int(100*opacity+0.5)
    if not 1 <= percent <= 100 or abs(opacity*100-Float64(percent)) > 1e-10:
        raise Error("Unrepresentable SVG layer opacity")
    return percent


struct _Layers(Movable):
    # A run of free artwork resumes in a fresh layer after an explicit group.
    # A compositing group must stay intact, even around nested editor labels.
    var last_owner: Int

    def __init__(out self):
        self.last_owner = -2

    def begin(mut self, mut doc: DrawingSvgDocument, owner: Int, opacity: Float64, mode: BlendMode = BlendMode.NORMAL) raises:
        var percent = _percent(opacity)
        var index = len(doc.studio.layers)
        if index >= MAX_LAYERS:
            raise Error("SVG layer limit")
        doc.studio.layers.append(Layer(LayerStyle(True,False,percent,mode)))
        doc.studio.current_layer = index
        self.last_owner = owner


struct _Namespaces(Movable):
    var prefixes: List[String]
    var uris: List[String]

    def __init__(out self):
        self.prefixes = List[String]()
        self.uris = List[String]()

    def restore(mut self, scope: Int):
        while len(self.prefixes) > scope:
            _ = self.prefixes.pop()
            _ = self.uris.pop()

    def declare(mut self, a: Attributes) raises:
        for i in range(len(a.keys)):
            ref key = a.keys[i]
            if key != "xmlns" and not key.startswith("xmlns:"):
                continue
            var prefix = String() if key == "xmlns" else String(from_utf8=key.as_bytes()[6:])
            ref uri = a.values[i]
            if not uri.byte_length() or prefix == "xml" or prefix == "xmlns" or len(self.prefixes) >= 64:
                raise Error("Unsupported SVG namespace")
            for j in range(len(self.prefixes)):
                if self.prefixes[j] == prefix and self.uris[j] != uri:
                    raise Error("SVG namespace rebinding")
            self.prefixes.append(prefix^)
            self.uris.append(uri)

    def resolve(self, qname: String) raises -> Tuple[String,String]:
        var parts = qname.split(":")
        var prefix = String(parts[0]) if len(parts) == 2 else String()
        for i in range(len(self.prefixes)):
            if self.prefixes[i] == prefix:
                return self.uris[i],String(parts[len(parts)-1])
        raise Error("Missing SVG namespace")

    def editor_attribute(self, key: String, value: String) raises -> Bool:
        if key == "xml:space":
            return value == "preserve"
        var uri: String
        var name: String
        uri,name = self.resolve(key)
        if uri == _INK:
            return name == "label" or name == "groupmode" or name == "version"
        if uri == _SOD:
            return name == "docname" or name == "nodetypes" or name == "version"
        return False


def _content(parent: Int, depth: Int, uri: String, name: String) raises -> Int:
    if depth == 0:
        if uri == _SVG and name == "svg":
            return _Content.GROUP
        raise Error("Expected SVG document")
    if parent == _Content.METADATA or parent == _Content.RDF:
        if parent == _Content.METADATA and (uri != _RDF or name != "RDF"):
            raise Error("Unsupported SVG metadata")
        if uri == _RDF or uri == _CC or uri == _DC:
            return _Content.RDF
        raise Error("Unrecognized RDF vocabulary")
    if parent == _Content.VIEW and (uri == _INK or uri == _SOD):
        return _Content.VIEW
    if parent == _Content.DEFS and uri == _SVG and (name == "linearGradient" or name == "radialGradient"):
        return _Content.GRADIENT
    if parent == _Content.GRADIENT and uri == _SVG and name == "stop":
        return _Content.STOP
    if parent == _Content.DEFS and uri == _SVG and name == "clipPath":
        return _Content.CLIP
    if parent == _Content.CLIP and uri == _SVG and (
            name == "path" or name == "rect" or name == "circle" or name == "ellipse" or name == "polygon"):
        return _Content.SILHOUETTE
    var template = parent == _Content.DEFS or parent == _Content.TEMPLATE_GROUP
    if template and uri == _SVG and name == "g":
        return _Content.TEMPLATE_GROUP
    if template and uri == _SVG and (name == "title" or name == "desc"):
        return _Content.TEXT
    if template and uri == _SVG and (
            name == "path" or name == "rect" or name == "circle" or name == "ellipse"
            or name == "polygon" or name == "polyline" or name == "line"):
        return _Content.TEMPLATE
    if parent != _Content.GROUP and parent != _Content.USE:
        raise Error("Unexpected SVG child")
    if depth == 1 and uri == _SOD and name == "namedview":
        return _Content.VIEW
    if uri != _SVG:
        raise Error("Foreign SVG content")
    if name == "title" or name == "desc":
        return _Content.TEXT
    if name == "metadata" and depth == 1:
        return _Content.METADATA
    if parent == _Content.GROUP and name == "image":
        return _Content.IMAGE
    if name == "use":
        return _Content.USE
    if name == "defs":
        return _Content.DEFS
    if name == "g":
        return _Content.GROUP
    if (name == "path" or name == "rect" or name == "circle" or name == "ellipse"
            or name == "polygon" or name == "polyline" or name == "line"):
        return _Content.SHAPE
    raise Error("Unsupported ordinary SVG element")


def _fit_pixels(var source: PixelPlane, fit: ImagePlacement, mut remaining: Int) raises -> PixelPlane:
    # Account for empty tiles too. A thin strip stretched horizontally
    # while shrinking vertically can cost much more than either area.
    var cols = (source.width+TILE_SIDE-1)//TILE_SIDE
    var rows = (source.height+TILE_SIDE-1)//TILE_SIDE
    var across = (fit.width+TILE_SIDE-1)//TILE_SIDE
    var down = (fit.height+TILE_SIDE-1)//TILE_SIDE
    var resize = fit.width != source.width or fit.height != source.height
    var tiles = cols*rows
    if resize:
        tiles = max(tiles+across*down,max(cols,across)*max(rows,down))
    if tiles > remaining//TILE_BYTES:
        raise Error("SVG image scale exceeds decode budget")
    remaining -= tiles*TILE_BYTES
    if not resize:
        return source^
    var budget = across*down*TILE_BYTES
    if not source.tile_count():
        return PixelPlane(fit.width,fit.height,budget)
    var job = PixelTransform(source,SMOOTH,budget,width=fit.width,height=fit.height)
    while not job.advance(source,16):
        pass
    return job^.finish()


def _place_image(mut doc: DrawingSvgDocument, mut layers: _Layers, frame: _Frame,
                 ns: _Namespaces, a: Attributes, var source: PixelPlane, mut remaining: Int) raises:
    for key in a.keys:
        if (key == "xmlns" or key.startswith("xmlns:") or key == "id" or key == "href"
                or key == "x" or key == "y" or key == "width" or key == "height"
                or key == "transform" or key == "opacity" or key == "preserveAspectRatio"):
            continue
        if not key.endswith(":href") or ns.resolve(key)[0] != _XLINK:
            raise Error("Unsupported SVG image attribute")
    var fit = image_placement(a,frame.matrix,source.width,source.height)
    var opacity = _opacity(String(a.get("opacity","1").strip()))
    # A single image may occupy its parent layer. Never split an isolated
    # group or silently drop a clip when vectors and images interleave.
    ref book = doc.studio
    if (layers.last_owner != frame.owner or book.layers[book.current_layer].paint_count()
            or book.layers[book.current_layer].boundary.count()):
        if frame.isolated:
            raise Error("Unsupported SVG image composition")
        layers.begin(doc,frame.owner,opacity)
    elif opacity != 1:
        if frame.isolated:
            raise Error("Nested SVG image opacity")
        book.layers[book.current_layer].style.opacity = _percent(opacity)
    # Recovery reserves layer zero for vector artwork. Keep the image's
    # group style on a new layer above a blank base.
    if book.current_layer == 0:
        var style = book.layers[0].style
        book.layers[0].style = LayerStyle(True,False,100)
        book.layers.append(Layer(style))
        book.current_layer = 1
    var plane = _fit_pixels(source^,fit,remaining)
    plane.adopt_initial(book.pixel_budget)
    book.layers[book.current_layer].plane = book.pixel_count
    book.layers[book.current_layer].origin = PixelOrigin(fit.x,fit.y)
    book.planes.append(plane^)
    book.pixel_count += 1
    layers.last_owner = -2


def _gradient_attributes(ns: _Namespaces, a: Attributes) raises -> Attributes:
    var result = Attributes()
    for i in range(len(a.keys)):
        var key = a.keys[i]
        if key == "xmlns" or key.startswith("xmlns:"):
            continue
        if ":" in key:
            var uri: String
            var local: String
            uri,local = ns.resolve(key)
            if uri == _INK and local == "collect" and a.values[i] == "always":
                continue
            if uri != _XLINK or local != "href":
                raise Error("Unexpected gradient namespace")
            key = local
        if result.index(key) >= 0:
            raise Error("Ambiguous gradient attribute")
        result.keys.append(key^)
        result.values.append(a.values[i])
    return result^


def _property(mut style: Presentation, mut stops: Stops, mut clip: String, inherited: Presentation,
              parent: Stops, defs: Definitions, key: String, value: String) raises:
    if key == "clip-path":
        var v = String(value.strip())
        clip = String() if v == "none" else v
        if not v.byte_length():
            raise Error("Empty SVG clip reference")
        return
    if key == "fill":
        var paint = String(value.strip())
        if paint.startswith("url("):
            stops = defs.resolve(paint)
            style.fill = stops.first
            return
        stops = parent if paint == "inherit" else Stops(0,Gradient())
    if not style.apply(inherited,key,value):
        raise Error("Unsupported SVG presentation")


def _enter(mut doc: DrawingSvgDocument, stack: List[_Frame], mut ns: _Namespaces,
           tag: String, a: Attributes, mut defs: Definitions, mut clips: ClipDefinitions,
           mut layers: _Layers, mut dash_samples: Int, mut comparisons: Int,
           precision: PaintAlpha, instance: Bool = False) raises -> _Frame:
    var scope = len(ns.prefixes)
    ns.declare(a)
    var uri: String
    var name: String
    if instance:
        uri = _SVG
        name = tag
    else:
        uri,name = ns.resolve(tag)
    var depth = len(stack)
    var owner = -1
    var isolated = False
    var named = False
    var parent = _Content.GROUP
    var style = Presentation()
    var stops = Stops(0,Gradient())
    var m = SvgImportTransform.identity()
    if depth:
        owner = stack[depth-1].owner
        isolated = stack[depth-1].isolated
        parent = stack[depth-1].content
        style = stack[depth-1].style
        stops = stack[depth-1].stops
        m = stack[depth-1].matrix
    var mode = _content(parent,depth,uri,name)
    if parent == _Content.USE and not instance:
        raise Error("Unexpected SVG use content")
    if mode == _Content.IMAGE:
        defs.register_id(a)
        return _Frame(tag,scope,mode,style,m,stops,owner,isolated)
    if mode != _Content.GRADIENT and mode != _Content.USE:
        for attr in a.keys:
            if attr == "href" or attr.endswith(":href"):
                raise Error("Unexpected SVG reference")
    defs.register_id(a)
    if mode == _Content.GRADIENT:
        defs.begin(_gradient_attributes(ns,a),name == "radialGradient")
    elif mode == _Content.STOP:
        defs.stop(a)
    if mode >= _Content.GRADIENT:
        return _Frame(tag,scope,mode,style,m,stops,owner,isolated)
    var clip = String()
    if mode == _Content.CLIP:
        clips.begin(a.get("id"),a.get("clipPathUnits","userSpaceOnUse"))
        m = SvgImportTransform.identity()
    var inherited = style
    style.mode = BlendMode.NORMAL
    style.opacity = 1  # Only explicit inherit propagates object opacity.
    var parent_paint = stops
    for i in range(len(a.keys)):
        ref key = a.keys[i]
        if (key == "xmlns" or key.startswith("xmlns:") or key == "id" or key == "style"
                or key == "transform" or geometry_key(name,key)):
            continue
        if mode == _Content.USE and (key == "x" or key == "y" or key == "href" or key.endswith(":href")):
            continue
        if mode == _Content.CLIP and key == "clipPathUnits":
            continue
        if not depth and (key == "version" or key == "width" or key == "height"
                          or key == "viewBox" or key == "preserveAspectRatio"):
            continue
        if mode == _Content.GROUP and key.endswith(":groupmode") and a.values[i] == "layer":
            var attr_uri = ns.resolve(key)[0]
            if attr_uri == _INK:
                named = True
        if ":" in key and ns.editor_attribute(key,a.values[i]):
            continue
        if key == "mix-blend-mode":
            raise Error("Expected CSS blend mode")
        _property(style,stops,clip,inherited,parent_paint,defs,key,a.values[i])
    if a.index("style") >= 0:
        var text = a.get("style")
        for declaration in text.split(";"):
            if declaration.strip().byte_length() == 0:
                continue
            var pair = declaration.split(":")
            if len(pair) != 2:
                raise Error("Unsupported SVG style")
            _property(style,stops,clip,inherited,parent_paint,defs,String(pair[0].strip()),String(pair[1]))
    if not depth:
        doc.width,doc.height,m = viewport(a)
    elif a.index("transform") >= 0:
        m = transform(m,a.get("transform"))
    if mode == _Content.USE:
        var x = length_value(String(a.get("x","0").strip()))
        var y = length_value(String(a.get("y","0").strip()))
        m = _compose(m,SvgImportTransform(1,0,0,1,x,y))
    if style.mode != BlendMode.NORMAL and (not depth or mode != _Content.GROUP):
        raise Error("Expected a group blend mode")
    var clipped = clip.byte_length() > 0
    if mode == _Content.TEMPLATE or mode == _Content.TEMPLATE_GROUP:
        if parent == _Content.DEFS and a.index("id") < 0:
            raise Error("Expected SVG definition id")
        if clipped:
            _ = clips.lookup(clip)
        return _Frame(tag,scope,mode,style,m,stops,owner,isolated)
    var group = mode == _Content.GROUP or mode == _Content.USE
    if clipped and (not depth or (not group and mode != _Content.SHAPE)):
        raise Error("Unsupported SVG clip target")
    if group or clipped:
        var opacity = style.opacity if group else Float64(1)
        var composite = opacity != 1 or clipped or style.mode != BlendMode.NORMAL
        if isolated and composite:
            raise Error("Nested compositing groups unsupported")
        if not isolated and (named or composite):
            owner = len(doc.studio.layers)
            layers.begin(doc,owner,opacity,style.mode)
            isolated = composite
            if clipped:
                var path = clips.resolve(clip,m)
                doc.studio.clip_knots += path.count()
                doc.studio.layers[owner].boundary = path^
    elif mode != _Content.SHAPE and style.opacity != 1:
        raise Error("Unsupported SVG definition opacity")
    if mode == _Content.SILHOUETTE:
        clips.shape(primitive(name,a),m,style.clip_even_odd)
    if mode == _Content.SHAPE:
        if isolated and owner != layers.last_owner:
            raise Error("Cannot split SVG compositing group after image")
        if len(doc.studio.marks) >= 100000:
            raise Error("SVG object cap")
        var paint = style.resolve(m,precision)
        var data = primitive(name,a)
        var path = import_svg_path(data,m,paint.filled,MAX_PATH_KNOTS)
        path.even_odd = style.even_odd
        if stops.ramp.end:
            if stops.boxed:
                # Fit before any shape or group transform. A rotated world
                # AABB would change the colors inside an unchanged object.
                if m.a == 1 and m.b == 0 and m.c == 0 and m.d == 1 and m.e == 0 and m.f == 0:
                    stops = stops.fitted(path)
                else:
                    var local = import_svg_path(data,SvgImportTransform.identity(),paint.filled,MAX_PATH_KNOTS)
                    stops = stops.fitted(local)
            paint.ramp = stops.transformed(m)
        var dashed = style.dashes.spaced()
        if style.stroke and (dashed or (not path.closed and style.ends.cap != CapStyle.ROUND)
                or (path.segment_count() > 1 and style.ends.join != JoinStyle.ROUND)):
            # A single native stroke always has round caps and joins. Bake
            # visible differences only. The staging document stays private.
            var limit = min(comparisons,4*PAIR_LIMIT)
            var budget = limit
            var silhouette: BezierPath
            if dashed:
                var pattern = style.pattern(m)
                var guide = DashGuide(path)
                dash_samples += len(guide.measure._samples)
                if dash_samples > 262144:
                    raise Error("SVG dash sample budget exceeded")
                silhouette = guide.expand_budget(paint.width,pattern,style.ends,budget)
            else:
                silhouette = expand_uniform(path,paint.width,style.ends,MAX_PATH_KNOTS,budget)
            comparisons -= limit-budget
            if paint.outline:
                # resolve() has ruled out object opacity. Keep the fill,
                # then its border, both in this same compositing group.
                if (len(doc.studio.marks) >= 99999 or
                        doc.studio.curve_knots_used+path.count()+silhouette.count() > 524288):
                    raise Error("SVG border exceeds drawing capacity")
                if owner != layers.last_owner:
                    layers.begin(doc,owner,1)
                doc.studio.append_curve(path^,paint.color,paint.width,doc.studio.current_layer,
                                        record=False,filled=True,ramp=paint.ramp)
                paint.color = paint.outline
                paint.outline = 0
                paint.ramp = Gradient()
            path = silhouette^
            paint.filled = True
        if doc.studio.curve_knots_used + path.count() > 524288:
            raise Error("SVG knot cap")
        if owner != layers.last_owner:
            layers.begin(doc,owner,1)
        doc.studio.append_curve(path^,paint.color,paint.width,doc.studio.current_layer,record=False,
                                filled=paint.filled,outline=paint.outline,ramp=paint.ramp)
    return _Frame(tag,scope,mode,style,m,stops,owner,isolated)


def read_ordinary[R: DrawingSvgSource](var source: R, precision: PaintAlpha = PaintAlpha.EXACT) raises -> DrawingSvgDocument:
    return _read(source^,precision,0)


def read_artwork[R: DrawingSvgSource](var source: R, precision: PaintAlpha = PaintAlpha.EXACT,
                                      max_decoded_bytes: Int = PIXEL_BUDGET) raises -> DrawingSvgDocument:
    """Accept pixel-aligned PNG and JPEG data images as well as ordinary vector content."""
    return _read(source^,precision,max_decoded_bytes)


def _read[R: DrawingSvgSource](var source: R, precision: PaintAlpha, max_decoded_bytes: Int) raises -> DrawingSvgDocument:
    var p = Markup(source^)
    var doc = DrawingSvgDocument()
    var remaining = min(max_decoded_bytes,doc.studio.pixel_budget)
    doc.studio.layers.clear()
    var dash_samples = 0
    var comparisons = 16*PAIR_LIMIT
    var layers = _Layers()
    var stack = List[_Frame]()
    var ns = _Namespaces()
    var defs = Definitions()
    var clips = ClipDefinitions()
    var templates = Templates()
    var expanded = 0
    var nodes = 0
    var initial = True
    while True:
        var declaration_allowed = initial and p.c == 60
        initial = False
        _ = p.space()
        if p.c < 0:
            break
        if p.c != 60:
            if (len(stack) and stack[len(stack)-1].content >= _Content.TEXT
                    and stack[len(stack)-1].content != _Content.METADATA):
                p.skip_text(False)
                continue
            raise Error("Unexpected SVG text")
        p.take(60)
        if p.c == 33:
            p.skip_text(True)
            continue
        if p.c == 63 and declaration_allowed:
            p.declaration()
            continue
        if p.c == 47:
            p.advance()
            if not len(stack):
                raise Error("Unexpected SVG end")
            var frame = stack.pop()
            if frame.tag != p.name():
                raise Error("Unmatched SVG end")
            _ = p.space()
            p.take(62)
            if frame.content == _Content.GRADIENT:
                defs.finish()
            elif frame.content == _Content.CLIP:
                clips.finish()
            templates.finish(len(stack))
            ns.restore(frame.scope)
            continue
        if (nodes and not len(stack)) or len(stack) >= 32 or nodes >= 200000:
            raise Error("Extra SVG root or structural limit")
        nodes += 1
        var tag = p.name()
        var image = remaining > 0 and (tag == "image" or tag.endswith(":image"))
        var attrs = p.attributes(pixel_budget=remaining if image else -1)
        var frame = _enter(doc,stack,ns,tag,attrs,defs,clips,layers,dash_samples,comparisons,precision)
        if frame.content == _Content.IMAGE:
            if not p.picture:
                raise Error("Expected inline SVG image")
            templates.invalidate()
            _place_image(doc,layers,frame,ns,attrs,p.picture.take(),remaining)
        elif p.picture:
            raise Error("Unexpected embedded SVG image")
        elif frame.content == _Content.USE:
            templates.invalidate()
            var index = attrs.index("href")
            for i in range(len(attrs.keys)):
                if attrs.keys[i].endswith(":href"):
                    if index >= 0 or ns.resolve(attrs.keys[i])[0] != _XLINK:
                        raise Error("Ambiguous SVG use reference")
                    index = i
            if index < 0 or len(stack) >= 31:
                raise Error("Missing SVG reference or excessive depth")
            var first = templates.resolve(attrs.values[index])
            var root_depth = templates.entries[first].depth
            var stop = templates.entries[first].end
            expanded += stop-first
            if expanded > 200000:
                raise Error("Exceeded expanded SVG node limit")
            var depth = len(stack)
            stack.append(frame.copy())
            for i in range(first,stop):
                templates.entries[i].unchecked = False
                ref entry = templates.entries[i]
                var target = depth+1+entry.depth-root_depth
                if target >= 32 or target > len(stack):
                    raise Error("Excessive SVG instance depth")
                while len(stack) > target:
                    _ = stack.pop()
                var child = _enter(doc,stack,ns,entry.name,entry.a,defs,clips,layers,dash_samples,comparisons,precision,True)
                if child.content == _Content.GROUP:
                    stack.append(child^)
            while len(stack) > depth:
                _ = stack.pop()
        elif frame.content == _Content.DEFS:
            templates.invalidate()
        elif (len(stack) and (frame.content == _Content.TEMPLATE or frame.content == _Content.SHAPE
              or frame.content == _Content.GROUP or frame.content == _Content.TEMPLATE_GROUP)
              and (len(templates.pending) or attrs.index("id") >= 0 or frame.content == _Content.TEMPLATE)):
            var name = ns.resolve(tag)[1]
            var definition = frame.content == _Content.TEMPLATE
            var before = len(templates.entries)
            templates.remember(name,attrs,len(stack),definition)
            if definition and before == len(templates.entries):
                _ = import_svg_path(primitive(name,attrs),SvgImportTransform.identity(),False,MAX_PATH_KNOTS)
        if p.c == 47:
            if frame.content == _Content.GRADIENT:
                defs.finish()
            elif frame.content == _Content.CLIP:
                clips.finish()
            p.advance()
            templates.finish(len(stack))
            ns.restore(frame.scope)
        else:
            stack.append(frame^)
        p.take(62)
    if len(stack) or (not len(doc.studio.marks) and not doc.studio.has_pixels()):
        raise Error("Incomplete or empty SVG")
    # An arc can meet the error bound at its placement scale but fail in
    # definition space. Validate there only when no instance was painted.
    for idx in range(len(templates.entries)):
        ref entry = templates.entries[idx]
        if entry.unchecked:
            _ = import_svg_path(primitive(entry.name,entry.a),SvgImportTransform.identity(),False,MAX_PATH_KNOTS)
    clips.check_unused()
    return doc^
