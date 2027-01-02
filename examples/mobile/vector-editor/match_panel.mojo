"""Choose one or more properties of the current reference object."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.paint_match import Attribute, MatchSet, PaintReference, MAX_TOLERANCE, MAX_WEIGHT_STEPS, WEIGHT_STEP

comptime FIRST = 674
comptime LAST = FIRST+Attribute.PAINT.value
comptime BACK = LAST+1
comptime LESS = 783
comptime SLIDER = 784
comptime MORE = 785
comptime WEIGHT_LESS = 1549
comptime WEIGHT_SLIDER = 1550
comptime WEIGHT_MORE = 1551
comptime COMBINE = 1557
comptime SELECT = 1558


def adjusted(tolerance: Int, id: Int, value: Float32, weight: Bool = False) -> Int:
    var limit = MAX_WEIGHT_STEPS if weight else MAX_TOLERANCE
    var less = WEIGHT_LESS if weight else LESS
    var more = WEIGHT_MORE if weight else MORE
    if id == less or id == more:
        return max(0, min(limit, tolerance + (1 if id == more else -1)))
    if id == (WEIGHT_SLIDER if weight else SLIDER) and value >= 0 and value <= 1:
        return Int(value * Float32(limit) + 0.5)
    return tolerance


def label(attr: Attribute, compact: Bool, similar: Bool) -> String:
    if similar:
        if attr == Attribute.RGB:
            return "± RGB" if compact else "Similar RGB"
        if attr == Attribute.FILL:
            return "± Fill" if compact else "Similar fill"
        if attr == Attribute.STROKE:
            return "± Stroke" if compact else "Similar stroke"
        if attr == Attribute.WEIGHT:
            return "± Weight" if compact else "Similar weight"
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


def tolerance_row(weight: Bool, value: Int, x: Float32, y: Float32, width: Float32,
                  panel: UInt32, paper: UInt32, accent: UInt32):
    var limit = MAX_WEIGHT_STEPS if weight else MAX_TOLERANCE
    var less = Int32(WEIGHT_LESS if weight else LESS)
    var more = Int32(WEIGHT_MORE if weight else MORE)
    var slider = Int32(WEIGHT_SLIDER if weight else SLIDER)
    var caption = String("Weight ±",Float64(value)*WEIGHT_STEP) if weight else String("Tolerance ",value)
    h.text(Int32(11 if weight else 10),x,y,104,44,caption^,14,color=paper)
    h.button(less,x+104,y,44,44,"Lower weight tolerance" if weight else "Lower tolerance",
             icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
    h.slider(slider,x+154,y,width-204,44,"Weight tolerance" if weight else "Match tolerance",
             Float32(value)/Float32(limit),accent,panel)
    h.button(more,x+width-44,y,44,44,"Raise weight tolerance" if weight else "Raise tolerance",
             icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
    h.control_state(less,value > 0,False)
    h.control_state(more,value < limit,False)


def controls(reference: PaintReference, tolerance: Int, weight_steps: Int,
             combination: Optional[MatchSet], x: Float32, bottom: Float32, width: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var weighted = reference.supports(Attribute.WEIGHT)
    var extra = Float32(54 if weighted else 0)
    h.rect(x-8,bottom-162-extra,width+16,222+extra,12,chrome)
    var multi = Bool(combination)
    var chosen = combination.value() if multi else MatchSet(0)
    var half = (width-6)/2
    var top = bottom-154-extra
    h.button(COMBINE,x,top,half,44,"Combine","",h.STYLE_TOOL,accent if multi else panel,
             chrome if multi else paper,14)
    h.control_state(COMBINE,True,multi)
    if multi:
        h.button(SELECT,x+half+6,top,half,44,"Select matches","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(SELECT,reference.supports_all(chosen),False)
    else:
        h.text(12,x+half+6,top,half,44,"Pick one property",14,color=paper)
    tolerance_row(False,tolerance,x,bottom-100-extra,width,panel,paper,accent)
    if weighted:
        tolerance_row(True,weight_steps,x,bottom-100,width,panel,paper,accent)
    var step = (width+4)/4
    for i in range(8):
        var attr = Attribute(i)
        if attr == Attribute.WEIGHT:
            attr = Attribute.OPACITY
        elif attr == Attribute.OPACITY:
            attr = Attribute.WEIGHT
        var id = FIRST+attr.value
        var similar = weight_steps > 0 if attr == Attribute.WEIGHT else tolerance > 0
        var caption = String("Back") if id == BACK else label(attr,step < 124,similar)
        var active = chosen.has(attr)
        h.button(Int32(id),x+Float32(i%4)*step,bottom-46+Float32(i//4)*54,step-4,44,
                 caption^,"",h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
        h.control_state(Int32(id),id == BACK or reference.supports(attr),active)
