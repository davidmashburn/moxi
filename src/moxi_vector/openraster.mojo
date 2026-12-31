"""Open a flat OpenRaster document without buffering the ZIP or merged page.

Keep the entire result private until the archive directory, layer references
and PNG payloads agree. Only the original layers contribute to the drawing.
Viewer previews get ZIP integrity checks but no PNG decode or visual comparison.
"""
from std.collections import Optional
from moxi.image_stream import ImageSource
from moxi.zip_reader import ZipReader, ZipMember
from moxi.png import read_png
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE
from .drawing_svg import DrawingSvgDocument
from .ora_stack import RasterStack, read_stack, MAX_STACK_BYTES, MAX_STACK_LAYERS
from .pixel_table import check_pixel_name
from .studio import Layer, PIXEL_BUDGET

comptime _MIME = "image/openraster"
comptime _STACK = "stack.xml"
comptime _PREVIEW = "mergedimage.png"
comptime _THUMBNAIL = "Thumbnails/thumbnail.png"


def read_openraster[R: ImageSource](var source: R,
        max_decoded_bytes: Int = PIXEL_BUDGET) raises -> DrawingSvgDocument:
    var archive = ZipReader(source^)
    if not archive.advance() or archive.name() != "mimetype" or not archive.stored():
        raise Error("Missing initial OpenRaster mimetype")
    var mime = archive.contents(16)
    if String(from_utf8=mime[:]) != _MIME:
        raise Error("Invalid OpenRaster mimetype")
    var manifest = Optional[RasterStack]()
    var paths = List[String]()
    var planes = List[Optional[PixelPlane]]()
    var remaining = min(PIXEL_BUDGET,max_decoded_bytes)
    var preview = False
    var thumbnail = False
    while archive.advance():
        var path = archive.name()
        if path == _STACK:
            manifest = read_stack(archive.contents(MAX_STACK_BYTES))
        elif path == _PREVIEW or path == _THUMBNAIL:
            preview = preview or path == _PREVIEW
            thumbnail = thumbnail or path == _THUMBNAIL
            archive.discard()
        elif path == "data/" or path == "Thumbnails/":
            archive.discard()
        elif path.startswith("data/") and path.endswith(".png"):
            if len(paths) >= MAX_STACK_LAYERS:
                raise Error("Too many OpenRaster source images")
            var plane = read_png(ZipMember(archive),remaining)
            # Even fully transparent tiles cost a full pass over their pixels.
            var across = (plane.width+TILE_SIDE-1)//TILE_SIDE
            var down = (plane.height+TILE_SIDE-1)//TILE_SIDE
            remaining -= across*down*TILE_BYTES
            plane.adopt_initial(PIXEL_BUDGET)
            paths.append(path^)
            planes.append(Optional(plane^))
        else:
            raise Error("Unsupported OpenRaster member")
    if not manifest or not preview or not thumbnail:
        raise Error("Incomplete OpenRaster archive")
    var stack = manifest.take()
    var n = len(stack.layers)
    if n != len(paths):
        raise Error("Unexpected number of OpenRaster images")
    var doc = DrawingSvgDocument()
    doc.width = Float64(stack.width)
    doc.height = Float64(stack.height)
    ref book = doc.studio
    # File order is top first. Preserve layer zero for future vector strokes.
    for index in range(n-1,-1,-1):
        ref spec = stack.layers[index]
        var at = 0
        while at < n and paths[at] != spec.source:
            at += 1
        if at == n or not planes[at]:
            raise Error("Missing or repeated OpenRaster source")
        check_pixel_name(spec.name)
        var layer = Layer(spec.style)
        layer.pixel_name = spec.name.copy()
        layer.origin = spec.origin
        layer.plane = book.pixel_count
        book.layers.append(layer^)
        book.planes.append(planes[at].take())
        book.pixel_count += 1
    book.current_layer = n-stack.selected if stack.selected >= 0 else n
    return doc^
