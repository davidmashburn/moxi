"""Choose one property of the current reference object."""
from moxi import app_host as h
from moxi_vector.paint_match import Attribute, PaintReference

comptime FIRST = 674
comptime LAST = FIRST+Attribute.PAINT.value
comptime BACK = LAST+1


def label(attr: Attribute, compact: Bool) -> String:
    if attr == Attribute.RGB:
        return "Same RGB"
    if attr == Attribute.FILL:
        return "Fill" if compact else "Fill color"
    if attr == Attribute.STROKE:
        return "Stroke" if compact else "Stroke color"
    if attr == Attribute.WEIGHT:
        return "Weight" if compact else "Stroke weight"
    if attr == Attribute.OPACITY:
        return "Opacity"
    if attr == Attribute.KIND:
        return "Kind" if compact else "Object kind"
    return "Paint" if compact else "Fill & stroke"


def controls(reference: PaintReference, x: Float32, bottom: Float32, width: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32):
    h.rect(x-8,bottom-54,width+16,114,12,chrome)
    var step = (width+4)/4
    for i in range(8):
        var id = FIRST+i
        var attr = Attribute(i)
        var caption = String("Back") if id == BACK else label(attr,step < 124)
        h.button(Int32(id),x+Float32(i%4)*step,bottom-46+Float32(i//4)*54,step-4,44,
                 caption^,"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(id),id == BACK or reference.supports(attr),False)
