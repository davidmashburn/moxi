"""Choose one property of the current reference object."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.paint_match import Attribute, PaintReference, MAX_TOLERANCE

comptime FIRST = 674
comptime LAST = FIRST+Attribute.PAINT.value
comptime BACK = LAST+1
comptime LESS = 783
comptime SLIDER = 784
comptime MORE = 785


def adjusted(tolerance: Int, id: Int, value: Float32) -> Int:
    if id == LESS or id == MORE:
        return max(0, min(MAX_TOLERANCE, tolerance + (1 if id == MORE else -1)))
    if id == SLIDER and value >= 0 and value <= 1:
        return Int(value * Float32(MAX_TOLERANCE) + 0.5)
    return tolerance


def label(attr: Attribute, compact: Bool, similar: Bool) -> String:
    if similar:
        if attr == Attribute.RGB:
            return "± RGB" if compact else "Similar RGB"
        if attr == Attribute.FILL:
            return "± Fill" if compact else "Similar fill"
        if attr == Attribute.STROKE:
            return "± Stroke" if compact else "Similar stroke"
        if attr == Attribute.OPACITY:
            return "± Opacity" if compact else "Similar opacity"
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


def controls(reference: PaintReference, tolerance: Int, x: Float32, bottom: Float32, width: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    h.rect(x-8,bottom-108,width+16,168,12,chrome)
    var y = bottom-100
    h.text(10,x,y,104,44,String("Tolerance ",tolerance),14,color=paper)
    h.button(LESS,x+104,y,44,44,"Lower tolerance",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
    h.slider(SLIDER,x+154,y,width-204,44,"Match tolerance",Float32(tolerance)/Float32(MAX_TOLERANCE),accent,panel)
    h.button(MORE,x+width-44,y,44,44,"Raise tolerance",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
    h.control_state(LESS,tolerance > 0,False)
    h.control_state(MORE,tolerance < MAX_TOLERANCE,False)
    var step = (width+4)/4
    for i in range(8):
        # First row follows the slider. Second row always matches exactly.
        var attr = Attribute(i)
        if attr == Attribute.WEIGHT:
            attr = Attribute.OPACITY
        elif attr == Attribute.OPACITY:
            attr = Attribute.WEIGHT
        var id = FIRST+attr.value
        var caption = String("Back") if id == BACK else label(attr,step < 124,tolerance > 0)
        h.button(Int32(id),x+Float32(i%4)*step,bottom-46+Float32(i//4)*54,step-4,44,
                 caption^,"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(id),id == BACK or reference.supports(attr),False)
