"""The drag is transient. Only the final editable path enters history."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.arcs import ArcMode, arc_path
from std.math import sqrt
from moxi_vector.spiral import Spiral, SpiralMode, MAX_QUARTERS, MAX_OPENING, MIN_RETAIN, MAX_RETAIN
from moxi_vector.ink import InkSample
from moxi_vector.shapes import ShapeKind, shape_path, SHAPE_MAX_STAR_POINTS, MAX_SPOKE_TWIST
from moxi_vector.bezier import BezierPath
from letter_tool import LetterTool, TYPE
from pen import draw_path

comptime SHAPE_FIRST = 144
comptime SHAPE_COUNT = 4
comptime SHAPE_EQUAL = SHAPE_FIRST + SHAPE_COUNT
comptime SHAPE_FILL = SHAPE_EQUAL + 1
comptime SHAPE_POLYGON = 222
comptime FEWER = 223
comptime MORE = 224
comptime RATIO = 225
comptime RADIUS = 226
comptime SIDES = 227
comptime ARC_FIRST = 398
comptime ARC_START = ARC_FIRST+4
comptime ARC_SWEEP = ARC_START+1
comptime ARC_REVERSE = ARC_SWEEP+1
comptime SPIRAL = 786
comptime EVEN = SPIRAL+1
comptime COIL = SPIRAL+2
comptime WINDING = SPIRAL+3
comptime SPACING = SPIRAL+4
comptime LESS_TURN = SPIRAL+5
comptime MORE_TURN = SPIRAL+6
comptime QUARTERS = SPIRAL+7
comptime SPIRAL_LAST = QUARTERS
comptime ROUNDNESS = 1510
comptime TWIST = ROUNDNESS+1
comptime TWIST_LIMIT = Int(Float64(MAX_SPOKE_TWIST)*100)
comptime SHAPE_LAST = SIDES


def _snap_angle(degree: Int) -> Int:
    # Let a finger land on a common angle even on a short phone slider.
    var nearest = ((degree+22)//45)*45
    return nearest if 0 < nearest < 360 and abs(degree-nearest) <= 2 else degree


struct ShapeTool(Movable):
    var letters: LetterTool
    var winding: Bool
    var spiral: Spiral
    var kind: ShapeKind
    var equal: Bool
    var filled: Bool
    var sides: Int
    var tips: Int
    var ratio: Int
    var twist: Int
    var star_round: Int
    var polygon_round: Int
    var radius: Int
    var arc: ArcMode
    var start: Int
    var sweep: Int
    var reverse: Bool
    var narrow: Bool
    var active: Bool
    var origin: InkSample
    var path: BezierPath

    def __init__(out self):
        self.letters = LetterTool()
        self.winding = False
        self.spiral = Spiral()
        self.kind = ShapeKind.ELLIPSE
        self.equal = False
        self.filled = True
        self.sides = 6
        self.tips = 5
        self.ratio = 50
        self.twist = 0
        self.star_round = 0
        self.polygon_round = 0
        self.radius = 20
        self.arc = ArcMode.FULL
        self.start = 0
        self.sweep = 90
        self.reverse = False
        self.narrow = False
        self.active = False
        self.origin = InkSample(0,0,0)
        self.path = BezierPath()

    def begin(mut self, point: InkSample) -> Bool:
        self.origin = point
        self.path = BezierPath()
        self.active = True
        return True

    def update(mut self, point: InkSample, scale: Float32, end: Bool = False) raises:
        if self.letters.selected:
            self.origin = point
            if end:
                self.path = self.letters.line.placed(point.x,point.y,Float64(self.letters.size),self.letters.anchor)
            return
        var dx = abs(point.x-self.origin.x)
        var dy = abs(point.y-self.origin.y)
        if self.winding:
            if not point.valid() or sqrt(dx*dx+dy*dy)*Float64(scale) < 2:
                self.path = BezierPath()
            else:
                self.path = self.spiral.path(self.origin.x,self.origin.y,point.x,point.y,Float64(scale))
            return
        var side = max(dx,dy) if self.equal else min(dx,dy)
        if not point.valid() or side*Float64(scale) < 2:
            self.path = BezierPath()
            return
        if self.kind == ShapeKind.ELLIPSE and self.arc != ArcMode.FULL:
            self.path = arc_path(self.arc,self.origin.x,self.origin.y,point.x,point.y,
                                 self.equal,self.start,-self.sweep if self.reverse else self.sweep)
            return
        self.path = shape_path(self.kind, self.origin.x, self.origin.y, point.x, point.y,
                               self.equal, corner_radius=side*Float64(self.radius)/100,
                               star_points=self.tips, inner_ratio=Float64(self.ratio)/100,
                               polygon_sides=self.sides, spoke_twist=Float64(self.twist)/100,
                               roundness=Float64(self.roundness())/100)

    def roundness(self) -> Int:
        return self.star_round if self.kind == ShapeKind.STAR else self.polygon_round

    def cancel(mut self):
        self.active = False
        self.path = BezierPath()

    def preview(self, x: Float32, y: Float32, scale: Float32, color: UInt32, width: Float64):
        if self.letters.selected:
            var factor = scale*Float32(self.letters.size)/1000
            var anchor = self.letters.line.offset(self.letters.anchor)
            draw_path(self.letters.line.path,x+Float32(self.origin.x)*scale-Float32(anchor)*factor,
                      y+Float32(self.origin.y)*scale,factor,color,1,True)
            return
        draw_path(self.path, x, y, scale, color, width, self.use_fill())

    def open_arc(self) -> Bool:
        return self.kind == ShapeKind.ELLIPSE and self.arc == ArcMode.OPEN

    def use_fill(self) -> Bool:
        return self.letters.selected or (not self.winding and self.filled and not self.open_arc())

    def height(self) -> Float32:
        if self.letters.selected:
            return 105
        if self.winding:
            return 205 if self.narrow else 155
        var options = self.kind != ShapeKind.RECTANGLE
        var angles = self.kind == ShapeKind.ELLIPSE and self.arc != ArcMode.FULL
        var radial = self.kind == ShapeKind.STAR or self.kind == ShapeKind.POLYGON
        return 55+Float32(50 if options else 0)+Float32(50 if self.narrow else 0)+Float32(50 if angles or radial else 0)

    def action(mut self, id: Int, x: Float32):
        if id == SPIRAL:
            self.winding = True
        elif id == EVEN or id == COIL:
            self.spiral.mode = SpiralMode.EVEN if id == EVEN else SpiralMode.COIL
        elif id == WINDING:
            self.spiral.reverse = not self.spiral.reverse
        elif id == SPACING and x >= 0 and x <= 1:
            if self.spiral.mode == SpiralMode.EVEN:
                self.spiral.opening = Int(x*Float32(MAX_OPENING)+0.5)
            else:
                self.spiral.retain = MIN_RETAIN+Int(x*Float32(MAX_RETAIN-MIN_RETAIN)+0.5)
        elif id == QUARTERS and x >= 0 and x <= 1:
            self.spiral.quarters = 1+Int(x*Float32(MAX_QUARTERS-1)+0.5)
        elif id == LESS_TURN or id == MORE_TURN:
            self.spiral.quarters = max(1,min(MAX_QUARTERS,self.spiral.quarters+(1 if id == MORE_TURN else -1)))
        elif ARC_FIRST <= id < ARC_START:
            self.arc = ArcMode(id-ARC_FIRST)
        elif id == ARC_REVERSE:
            self.reverse = not self.reverse
        elif id == ARC_START and x >= 0 and x <= 1:
            self.start = _snap_angle(Int(x*359+0.5))
        elif id == ARC_SWEEP and x >= 0 and x <= 1:
            self.sweep = _snap_angle(1+Int(x*358+0.5))
        elif id == SHAPE_EQUAL and not self.winding:
            self.equal = not self.equal
        elif id == SHAPE_FILL and not self.winding and not self.open_arc():
            self.filled = not self.filled
        elif SHAPE_FIRST <= id < SHAPE_FIRST + SHAPE_COUNT:
            self.winding = False
            self.kind = ShapeKind(id - SHAPE_FIRST)

        elif id == SHAPE_POLYGON:
            self.winding = False
            self.kind = ShapeKind.POLYGON
        elif id == MORE or id == FEWER or id == SIDES:
            var n = self.sides if self.kind == ShapeKind.POLYGON else self.tips
            if id == SIDES:
                if not (x >= 0 and x <= 1):
                    return
                n = 3+Int(x*Float32(SHAPE_MAX_STAR_POINTS-3)+0.5)
            else:
                n = max(3,min(SHAPE_MAX_STAR_POINTS,n+(1 if id == MORE else -1)))
            if self.kind == ShapeKind.POLYGON:
                self.sides = n
            elif self.kind == ShapeKind.STAR:
                self.tips = n
        elif id == RATIO and x >= 0 and x <= 1:
            self.ratio = 5+Int(90*x+0.5)
        elif id == TWIST and self.kind == ShapeKind.STAR and x >= 0 and x <= 1:
            var amount = Int(x*Float32(2*TWIST_LIMIT)+0.5)-TWIST_LIMIT
            self.twist = 0 if abs(amount) <= 3 else amount
        elif id == ROUNDNESS and x >= 0 and x <= 1:
            var amount = Int(100*x+0.5)
            if self.kind == ShapeKind.STAR:
                self.star_round = amount
            elif self.kind == ShapeKind.POLYGON:
                self.polygon_round = amount
        elif id == RADIUS and x >= 0 and x <= 1:
            self.radius = Int(50*x+0.5)

    def controls(mut self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                 panel: UInt32, paper: UInt32, accent: UInt32, chrome: UInt32):
        var y = bottom-47
        if self.letters.selected:
            self.letters.controls(left,bottom,rail,idle,panel,paper,accent,chrome)
            return
        self.narrow = rail < 428
        h.rect(left-8, bottom-self.height(), rail+16, self.height()+7, 14, chrome)
        for i in range(9):
            var toggle = self.narrow and i >= 5
            var columns = (4 if toggle else 5) if self.narrow else 9
            var step = (rail+4)/Float32(columns)
            var x = left+Float32(i-5 if toggle else i)*step
            var id = SHAPE_FIRST+i if i < 4 else SHAPE_POLYGON if i == 4 else TYPE if i == 7 else SPIRAL if i == 8 else SHAPE_EQUAL+i-5
            var chosen = not self.winding and self.kind.value == i
            var name = String("Rectangle")
            var icon = String(icons.RECTANGLE)
            if i == ShapeKind.ROUNDED_RECTANGLE.value:
                name = "Rounded rectangle"
                icon = icons.ROUNDED_RECTANGLE
            elif i == ShapeKind.ELLIPSE.value:
                name = "Ellipse"
                icon = icons.ELLIPSE
            elif i == ShapeKind.STAR.value:
                name = "Star"
                icon = icons.STAR
            elif id == SHAPE_POLYGON:
                name = "Poly" if step < 70 else "Polygon"
                icon = ""
            elif id == SPIRAL:
                name = "Spiral"
                icon = ""
                chosen = self.winding
            elif id == TYPE:
                name = "Type"
                icon = ""
            elif id == SHAPE_EQUAL:
                name = "Equal sides"
                icon = icons.CONSTRAIN
                chosen = self.equal and not self.winding
            elif id == SHAPE_FILL:
                chosen = self.use_fill()
                name = "Filled shape" if chosen else "Outlined shape"
                icon = icons.FILLED if chosen else icons.OUTLINE
            var size = Float32(12 if id == SHAPE_POLYGON and step < 76 else 14)
            h.button(Int32(id), x, y-50 if toggle else y, step-4, 44, name, icon,
                     h.STYLE_TOOL, accent if chosen else panel, chrome if chosen else paper, size)
            var enabled = not (self.winding and (id == SHAPE_FILL or id == SHAPE_EQUAL))
            h.control_state(Int32(id), idle and enabled and (id != SHAPE_FILL or not self.open_arc()), chosen)

        var row = y-100 if self.narrow else y-50
        var right = left+rail
        if self.winding:
            var even = self.spiral.mode == SpiralMode.EVEN
            var wide = rail >= 420
            var cell = Float32(58 if wide else 48)
            var size = Float32(14 if wide else 12)
            for i in range(3):
                var chosen = even if i == 0 else not even if i == 1 else self.spiral.reverse
                var title = "Even" if i == 0 else "Coil" if i == 1 else "CCW" if self.spiral.reverse else "CW"
                h.button(Int32(EVEN+i),left+cell*Float32(i),row,cell-4,44,title,"",
                         h.STYLE_TOOL,accent if chosen else panel,chrome if chosen else paper,size)
                h.control_state(Int32(EVEN+i),idle,chosen)
            var label = Float32(102 if wide else 69)
            var start = left+3*cell
            var title = String("Opening " if wide else "Gap ",self.spiral.opening,"%") if even else String("Keep ",self.spiral.retain,"%")
            var pos = Float32(self.spiral.opening)/Float32(MAX_OPENING) if even else Float32(self.spiral.retain-MIN_RETAIN)/Float32(MAX_RETAIN-MIN_RETAIN)
            h.text(10,start,row,label,44,title,size,color=paper,align=h.ALIGN_CENTER)
            h.slider(SPACING,start+label,row,right-start-label,44,"Center opening" if even else "Radius retained",pos,accent,panel)
            h.control_state(SPACING,idle,False)
            var n = self.spiral.quarters
            var part = n%4
            var suffix = "" if not part else ".25" if part == 1 else ".5" if part == 2 else ".75"
            h.text(11,left,row-50,86,44,String(n//4,suffix," turn" if n == 4 else " turns"),size,color=paper)
            h.button(LESS_TURN,left+86,row-50,44,44,"Fewer turns",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
            h.button(MORE_TURN,left+134,row-50,44,44,"More turns",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
            h.control_state(LESS_TURN,idle and n>1,False)
            h.control_state(MORE_TURN,idle and n<MAX_QUARTERS,False)
            h.slider(QUARTERS,left+186,row-50,rail-186,44,"Spiral turns",Float32(n-1)/Float32(MAX_QUARTERS-1),accent,panel)
            h.control_state(QUARTERS,idle,False)
            return
        if self.kind == ShapeKind.ELLIPSE:
            var partial = self.arc != ArcMode.FULL
            var cell = (rail+4)/Float32(5 if partial else 4)
            for i in range(4):
                var active = self.arc.value == i
                var title = "Full" if i == 0 else "Arc" if i == 1 else "Pie" if i == 2 else "Chord"
                h.button(Int32(ARC_FIRST+i),left+cell*Float32(i),row,cell-4,44,title,"",
                         h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
                h.control_state(Int32(ARC_FIRST+i),idle,active)
            if partial:
                h.button(ARC_REVERSE,left+4*cell,row,cell-4,44,"CCW" if self.reverse else "CW","",
                         h.STYLE_TOOL,panel,paper,14)
                h.control_state(ARC_REVERSE,idle,self.reverse)
                var half = rail/2
                var label = Float32(86 if rail >= 440 else 68)
                var size = Float32(14 if rail >= 440 else 12)
                h.text(10,left,row-50,label,44,String("Start ",self.start,"°"),size,color=paper)
                h.slider(ARC_START,left+label,row-50,half-label-8,44,"Arc start",Float32(self.start)/359,accent,panel)
                h.control_state(ARC_START,idle,False)
                h.text(11,left+half,row-50,label,44,String("Span ",self.sweep,"°"),size,color=paper)
                h.slider(ARC_SWEEP,left+half+label,row-50,half-label,44,"Arc span",Float32(self.sweep-1)/358,accent,panel)
                h.control_state(ARC_SWEEP,idle,False)
        if self.kind == ShapeKind.ROUNDED_RECTANGLE:
            h.text(10,left,row,112,44,String("Radius ",self.radius,"%"),14,color=paper)
            h.slider(RADIUS,left+112,row,rail-112,44,"Corner radius",Float32(self.radius)/50,accent,panel)
            h.control_state(RADIUS,idle,False)
        elif self.kind == ShapeKind.POLYGON or self.kind == ShapeKind.STAR:
            var polygon = self.kind == ShapeKind.POLYGON
            var span = rail if polygon else rail/2
            var label = Float32(94 if rail >= 440 else 76)
            var size = Float32(14 if rail >= 440 else 12)
            h.text(12,left,row-50,label,44,String("Round ",self.roundness(),"%"),size,color=paper)
            h.slider(ROUNDNESS,left+label,row-50,span-label-Float32(0 if polygon else 8),44,
                     "Shape roundness",Float32(self.roundness())/100,accent,panel)
            h.control_state(ROUNDNESS,idle,False)
            if not polygon:
                h.text(13,left+span,row-50,label,44,String("Twist ",self.twist,"%"),size,color=paper)
                h.slider(TWIST,left+span+label,row-50,span-label,44,"Star twist",
                         Float32(self.twist+TWIST_LIMIT)/Float32(2*TWIST_LIMIT),accent,panel)
                h.control_state(TWIST,idle,False)
            var n = self.sides if polygon else self.tips
            h.text(10,left,row,70,44,String(n," sides" if polygon else " tips"),14,color=paper)
            h.button(FEWER,left+70,row,44,44,"Fewer sides" if polygon else "Fewer tips",
                     icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
            h.button(MORE,left+118,row,44,44,"More sides" if polygon else "More tips",
                     icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
            h.control_state(FEWER,idle and n>3,False)
            h.control_state(MORE,idle and n<SHAPE_MAX_STAR_POINTS,False)
            if polygon:
                h.slider(SIDES,left+170,row,rail-170,44,"Polygon sides",
                         Float32(n-3)/Float32(SHAPE_MAX_STAR_POINTS-3),accent,panel)
                h.control_state(SIDES,idle,False)
            else:
                h.slider(RATIO,left+170,row,rail-222,44,"Star inner radius",Float32(self.ratio-5)/90,accent,panel)
                h.control_state(RATIO,idle,False)
                h.text(11,right-50,row,50,44,String(self.ratio,"%"),14,align=h.ALIGN_CENTER,color=paper)
