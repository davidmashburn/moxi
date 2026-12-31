"""One node at a time. Linkage is a tool constraint, not saved SVG metadata."""
import points_panel as pts
import knife_panel as blade
import dash_panel as dp
import width_panel as wp
import path_type as pt
import distort_panel as dist
import redraw_panel as redraw
import paint_panel as paint
import contour_panel as contour
import simplify_panel as simplify
from moxi_vector.pixel_guide import MAX_GUIDE_KNOTS
from moxi.pixel_lasso import MAX_LASSO_POINTS
from moxi import app_host as h
from moxi_vector.reshape import PathChange, PathPatch, Tangent, shape_node, shape_segment
from moxi_vector.offset import MAX_OFFSET_KNOTS
from moxi_vector.bezier import BezierPath, BezierKind

comptime SELECT_PIXELS = 1330
comptime COPY_GUIDE = SELECT_PIXELS+1
comptime PANEL_HEIGHT = 154
comptime BREAK_APART = 411
comptime FILL_RULE = 415
comptime REVERSE_LOOP = 412
comptime SHOW = 175
comptime FREE = 176
comptime CORNER = 177
comptime SMOOTH = 178
comptime SYMMETRIC = 179
comptime SEGMENT = 180
comptime CLOSURE = 181
comptime REMOVE = 182
comptime DONE = 183
comptime REVERSE = 248
comptime CUT = 249
comptime JOIN = 250
comptime SMART = 253


def is_curve(path: BezierPath, vertex: Int) -> Bool:
    return path._knots[min(vertex,path.segment_count()-1)].outgoing == BezierKind.CUBIC


def change(path: BezierPath, vertex: Int, id: Int) -> PathPatch:
    if id == REVERSE:
        return PathPatch.at(path,vertex,PathChange.REVERSE)
    if id == SEGMENT:
        return shape_segment(path,vertex,not is_curve(path,vertex))
    if id == REMOVE:
        return PathPatch.at(path,vertex,PathChange.REMOVE)
    if id == CLOSURE:
        return PathPatch.at(path,vertex,PathChange.OPEN if path.closed else PathChange.CLOSE)
    return shape_node(path,vertex,mode(id))


def mode(id: Int) -> Tangent:
    if id == SMOOTH:
        return Tangent.SMOOTH
    if id == SYMMETRIC:
        return Tangent.SYMMETRIC
    return Tangent.FREE


def rule_button(path: BezierPath, x: Float32, y: Float32, width: Float32, ready: Bool,
                panel: UInt32, paper: UInt32):
    h.button(FILL_RULE,x,y,width,44,"Nonzero" if path.even_odd else "Even-odd","",
             h.STYLE_TOOL,panel,paper,14)
    h.control_state(FILL_RULE,ready,False)


def controls(path: BezierPath, vertex: Int, filled: Bool, tangent: Tangent,
             x: Float32, bottom: Float32, width: Float32, idle: Bool, writable: Bool,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    h.rect(x-8,bottom-PANEL_HEIGHT,width+16,PANEL_HEIGHT+60,12,chrome)
    var half = (width+4)/2
    h.button(SELECT_PIXELS,x,bottom-PANEL_HEIGHT+6,half-4,44,"Select pixels","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(SELECT_PIXELS,idle and writable and path.count() <= MAX_LASSO_POINTS,False)
    h.button(COPY_GUIDE,x+half,bottom-PANEL_HEIGHT+6,half-4,44,"Copy guide","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(COPY_GUIDE,idle and writable and path.count() <= MAX_GUIDE_KNOTS,False)
    if path.compound():
        var step = (width+4)/4
        h.button(contour.SHOW,x,bottom-92,step-4,44,"Corners","",h.STYLE_TOOL,panel,paper,14)
        h.button(contour.OFFSET,x+step,bottom-92,step-4,44,"Offset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(contour.OFFSET,idle and writable and path.count() <= MAX_OFFSET_KNOTS,False)
        h.button(pts.SHOW,x+2*step,bottom-92,step-4,44,"Points","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(pts.SHOW,idle and writable,False)
        h.button(dist.SHOW,x+3*step,bottom-92,step-4,44,"Distort","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(dist.SHOW,idle and writable,False)
        step = (width+4)/Float32(3 if filled else 2)
        if filled:
            h.button(blade.SHOW,x+2*step,bottom-42,step-4,44,"Knife","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(blade.SHOW,idle and writable and path.closed and path.count() <= blade.MAX_SOURCE,False)
        h.button(REVERSE_LOOP,x,bottom-42,step-4,44,"Reverse loop","",h.STYLE_TOOL,panel,paper,14)
        h.button(BREAK_APART,x+step,bottom-42,step-4,44,"Break apart","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(contour.SHOW,idle and writable and path.count() < 4096,False)
        h.control_state(REVERSE_LOOP,idle and writable,False)
        h.control_state(BREAK_APART,idle and writable,False)
        step = (width+4)/4
        h.button(paint.SHOW,x,bottom+8,step-4,44,"Paint","",h.STYLE_TOOL,panel,paper,14)
        rule_button(path,x+step,bottom+8,step-4,idle and writable and filled,panel,paper)
        h.button(redraw.SHOW,x+2*step,bottom+8,step-4,44,"Warp","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(redraw.SHOW,idle and writable,False)
        h.button(DONE,x+3*step,bottom+8,step-4,44,"Done","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(paint.SHOW,idle and writable,False)
        h.control_state(DONE,idle,False)
        return
    var y = bottom-98
    var step = (width+4)/Float32(6 if filled else 7)
    var ready = idle and writable
    for i in range(4):
        var id = FREE+i
        var title = String("Free")
        if id == CORNER:
            title = "Corner"
        elif id == SMOOTH:
            title = "Smooth"
        elif id == SYMMETRIC:
            title = "Symmetric" if step >= 86 else "Mirror"
        var selected = id != CORNER and tangent == mode(id)
        h.button(Int32(id),x+step*Float32(i),y,step-4,44,title,"",h.STYLE_TOOL,
                 accent if selected else panel,chrome if selected else paper,14)
        h.control_state(Int32(id),ready,selected)
    h.button(contour.SHOW,x+4*step,y,step-4,44,"Corners" if step >= 72 else "Trim","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(contour.SHOW,ready and 3 <= path.count() < 4096,False)
    if not filled:
        h.button(dp.SHOW,x+5*step,y,step-4,44,"Dash","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(dp.SHOW,ready,False)
    h.button(pts.SHOW,x+width+4-step,y,step-4,44,"Points","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(pts.SHOW,ready,False)
    y = bottom-46
    step = (width+4)/6
    h.button(REVERSE,x,y,step-4,44,"Reverse" if step >= 68 else "Flip","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(REVERSE,ready,False)
    if filled:
        h.button(blade.SHOW,x+step,y,step-4,44,"Knife","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(blade.SHOW,ready and path.closed and path.count() <= blade.MAX_SOURCE,False)
    else:
        h.button(CUT,x+step,y,step-4,44,"Cut","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CUT,ready and (path.closed or 0 < vertex < path.count()-1),False)
    h.button(SMART,x+2*step,y,step-4,44,"Smart delete" if step >= 105 else "Smart","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(SMART,ready and path.count() > 2 and (path.closed or 0 < vertex < path.count()-1),False)
    h.button(simplify.SHOW,x+3*step,y,step-4,44,"Simplify" if step >= 68 else "Reduce","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(simplify.SHOW,ready and path.count() > (3 if path.closed else 2),False)
    h.button(paint.SHOW,x+4*step,y,step-4,44,"Paint","",h.STYLE_TOOL,panel,paper,14)
    h.button(redraw.SHOW,x+5*step,y,step-4,44,"Redraw" if step >= 64 else "Draw","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(redraw.SHOW,ready,False)
    h.control_state(paint.SHOW,ready,False)
    step = (width+4)/6
    y = bottom+8
    h.button(SEGMENT,x,y,step-4,44,"Line" if is_curve(path,vertex) else "Curve","",h.STYLE_TOOL,panel,paper,14)
    if filled:
        rule_button(path,x+step,y,step-4,ready,panel,paper)
    else:
        h.button(CLOSURE,x+step,y,step-4,44,"Open" if path.closed else "Close","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CLOSURE,ready,False)
    h.button(REMOVE,x+2*step,y,step-4,44,"Delete node" if step >= 102 else "Remove","",h.STYLE_TOOL,panel,0xFFBDB3FF,14)
    if not path.closed and not filled:
        h.button(wp.SHOW,x+3*step,y,step-4,44,"Width","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(wp.SHOW,ready,False)
    else:
        h.button(contour.OFFSET,x+3*step,y,step-4,44,"Offset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(contour.OFFSET,ready and path.closed and 2 <= path.count() <= MAX_OFFSET_KNOTS,False)
    h.button(pt.SHOW,x+4*step,y,step-4,44,"Type","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(pt.SHOW,ready,False)
    h.button(DONE,x+5*step,y,step-4,44,"Done","",h.STYLE_TOOL,accent,chrome,14)
    h.control_state(SEGMENT,ready,False)
    h.control_state(REMOVE,ready and path.count() > 2,False)
    h.control_state(DONE,idle,False)
