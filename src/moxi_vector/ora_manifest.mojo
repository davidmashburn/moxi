"""Describe a flat, re-openable pixel drawing in OpenRaster file order.

The empty vector base is implicit. Never flatten an unsupported layer property
into its PNG or silently discard editable data. ZIP size is checked separately.
"""
from moxi.compositing import BlendMode
from moxi.image_stream import MAX_IMAGE_SIDE
from moxi.pixel_tiles import TILE_BYTES, TILE_SIDE
from .ora_stack import MAX_STACK_BYTES, MAX_STACK_LAYERS, _NORMAL
from .pixel_table import check_pixel_name
from .studio import Studio, LayerStyle, PIXEL_BUDGET


def layer_path(index: Int) -> String:
    return String("data/",index,".png")


def _quote(name: String) raises -> String:
    check_pixel_name(name)
    var escaped = String()
    for c in name.codepoints():
        var s = String(c)
        if s == "&":
            escaped += "&amp;"
        elif s == "<":
            escaped += "&lt;"
        elif s == ">":
            escaped += "&gt;"
        elif s == chr(34):
            escaped += "&quot;"
        elif s == "'":
            escaped += "&apos;"
        else:
            escaped += s
    return escaped^


def stack_xml(book: Studio, width: Float64, height: Float64) raises -> String:
    if not (1.0 <= width <= Float64(MAX_IMAGE_SIDE) and 1.0 <= height <= Float64(MAX_IMAGE_SIDE)
            and width == Float64(Int(width)) and height == Float64(Int(height))):
        raise Error("ORA needs whole pixel page dimensions up to 32768")
    if Int(width)*Int(height) > PIXEL_BUDGET//4:
        raise Error("ORA page exceeds the preview budget")
    if book.active or book.pixel_target >= 0:
        raise Error("Finish the stroke before exporting ORA")
    if (not 1 <= book.pixel_count <= MAX_STACK_LAYERS
            or len(book.layers) != book.pixel_count+1):
        raise Error("ORA needs pixel layers only")
    book.order.validate(len(book.layers))
    ref base = book.layers[0]
    if (book.order.at(0) != 0 or base.plane != -1 or len(base.slots)
            or base.boundary.count() or base.style != LayerStyle(True,False,100)):
        raise Error("Use editable SVG to keep vector layers")
    if not book.is_pixel(book.current_layer):
        raise Error("Select a pixel layer before exporting ORA")
    if book.selections.count:
        raise Error("Use editable SVG to keep saved selections")

    var xml = String('<image w="',Int(width),'" h="',Int(height),'" version="0.0.6"><stack>')
    var remaining = PIXEL_BUDGET
    for pos in range(book.pixel_count,0,-1):
        var index = book.order.at(pos)
        ref layer = book.layers[index]
        if (layer.plane != index-1 or layer.plane >= len(book.planes)
                or len(layer.slots) or layer.boundary.count() or not layer.origin.valid()):
            raise Error("Invalid ORA layer geometry")
        var style = layer.style
        if not 1 <= style.opacity <= 100 or not style.mode.valid():
            raise Error("Invalid ORA layer style")
        if style.mode == BlendMode.EXCLUSION:
            raise Error("Use editable SVG to keep Exclusion blending")
        if style.alpha_locked:
            raise Error("Use editable SVG to keep alpha locks")
        ref plane = book.planes[layer.plane]
        if plane.mask.present():
            raise Error("Use editable SVG to keep layer masks")
        if len(plane.effects):
            raise Error("Use editable SVG to keep layer adjustments")
        if not (1 <= plane.width <= MAX_IMAGE_SIDE and 1 <= plane.height <= MAX_IMAGE_SIDE):
            raise Error("ORA layer exceeds PNG dimensions")
        var across = (plane.width+TILE_SIDE-1)//TILE_SIDE
        var down = (plane.height+TILE_SIDE-1)//TILE_SIDE
        remaining -= across*down*TILE_BYTES
        if remaining < 0:
            raise Error("ORA layers exceed the decoded tile budget")

        var opacity = String("1")
        if style.opacity < 100:
            opacity = String("0.",style.opacity//10,style.opacity%10)
        var mode = String(_NORMAL)
        if style.mode != BlendMode.NORMAL:
            mode = String("svg:",style.mode.css())
        xml += String('<layer name="',_quote(layer.pixel_name),'" src="',layer_path(index),
            '" x="',layer.origin.x,'" y="',layer.origin.y,'" opacity="',opacity,
            '" visibility="',"visible" if style.visible else "hidden",
            '" composite-op="',mode,'" selected="',"true" if index == book.current_layer else "false",
            '" edit-locked="',"true" if style.locked else "false",'"/>')
    xml += "</stack></image>"
    if xml.byte_length() > MAX_STACK_BYTES:
        raise Error("ORA layer list too large")
    return xml^
