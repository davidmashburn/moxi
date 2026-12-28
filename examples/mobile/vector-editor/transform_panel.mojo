"""Rotate or scale a copy around the selection center. Drafting is read-only."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.studio import Studio
from moxi_vector.visibility import InkBounds
from moxi_vector.bezier import BezierKind
from radial import MIN_TOTAL, MAX_TOTAL, radial_matrix
from transform import Similarity, WidthPolicy, selection_bounds

comptime SHOW = 159
comptime ANGLE = 160
comptime SCALE = 161
comptime WIDTH = 162
comptime CANCEL = 163
comptime COPY = 164
comptime LEFT = 165
comptime RIGHT = 166
comptime HALF = 167
comptime DOUBLE = 168
comptime SINGLE = 170
comptime RADIAL = 171
comptime TOTAL = 172
comptime FEWER = 173
comptime MORE = 174
comptime GHOST = UInt32(0x255EDCFF)
comptime PREVIEW_POINTS = 2048
comptime PREVIEW_MARKS = 128


struct TransformPanel(Movable):
    var slots: List[Int]
    var box: InkBounds
    var revision: UInt64
    var degrees: Int
    var percent: Int
    var widths: Bool
    var vertices: Int
    var radial: Bool
    var total: Int

    def __init__(out self, source: Studio, var slots: List[Int]) raises:
        self.box = selection_bounds(source, slots)
        self.revision = source.revision
        self.degrees = 90
        self.percent = 100
        self.widths = True
        var vertices = 0
        if len(slots) <= PREVIEW_MARKS:
            for slot in slots:
                ref mark = source.marks[slot]
                vertices += source.curves[Int(mark.curve)].count() if mark.curve >= 0 else len(mark.points)
        self.vertices = vertices
        self.radial = False
        self.total = 8
        self.slots = slots^

    def matrix(self) raises -> Similarity:
        return Similarity(Float64(self.degrees), Float64(self.percent)/100,
            (self.box.x0+self.box.x1)/2, (self.box.y0+self.box.y1)/2,
            WidthPolicy.SCALE if self.widths else WidthPolicy.KEEP)

    def action(mut self, id: Int32, x: Float32):
        if id == RADIAL or id == SINGLE:
            self.radial = id == RADIAL
        elif self.radial:
            if id == TOTAL and x >= 0 and x <= 1:
                self.total = MIN_TOTAL+Int(x*Float32(MAX_TOTAL-MIN_TOTAL)+0.5)
            elif id == FEWER:
                self.total = max(MIN_TOTAL, self.total-1)
            elif id == MORE:
                self.total = min(MAX_TOTAL, self.total+1)
        elif id == ANGLE and x >= 0 and x <= 1:
            self.degrees = Int(x*360+0.5)-180
        elif id == SCALE and x >= 0 and x <= 1:
            self.percent = 25+Int(x*175+0.5)
        elif id == WIDTH:
            self.widths = not self.widths
        elif id == LEFT or id == RIGHT:
            self.degrees += 90 if id == RIGHT else -90
            if self.degrees > 180:
                self.degrees -= 360
            if self.degrees < -180:
                self.degrees += 360
        elif id == HALF:
            self.percent = max(25, (self.percent+1)//2)
        elif id == DOUBLE:
            self.percent = min(200, self.percent*2)

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, busy: Bool):
        var side = min(Float32(138), (rail-24)*0.28)
        var right = x+rail
        h.button(CANCEL,x,bottom+8,side,44,"Cancel","",h.STYLE_TOOL,panel,paper,15)
        if busy:
            h.text(10,x+side+12,bottom+8,rail-side-12,44,"Creating copies…",15,color=paper)
            return
        var y0 = bottom-92 if self.radial else bottom-142
        h.rect(x-8,y0-7,rail+16,bottom-y0+9,14,chrome)
        for i in range(2):
            var chosen = self.radial == (i == 1)
            var mode = Int32(SINGLE if i == 0 else RADIAL)
            h.button(mode,x+Float32(i)*(rail+6)/2,y0,(rail-6)/2,44,
                     "Rotate & scale" if i == 0 else "Radial","",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,15)
            h.control_state(mode,True,chosen)
        h.button(COPY,right-side,bottom+8,side,44,"Copy","",h.STYLE_TOOL,accent,chrome,15)
        h.control_state(COPY,self.radial or self.degrees != 0 or self.percent != 100,False)
        if self.radial:
            var count_y = bottom-42
            h.text(10,x+2,count_y,70,44,String(self.total," total"),15,weight=h.WEIGHT_BOLD,color=paper)
            h.slider(TOTAL,x+73,count_y,rail-176,44,"Total including original",
                     Float32(self.total-MIN_TOTAL)/Float32(MAX_TOTAL-MIN_TOTAL),accent,panel)
            h.button(FEWER,right-92,count_y,44,44,"Fewer repeats",icons.DECREASE,h.STYLE_TOOL,panel,paper,15)
            h.button(MORE,right-44,count_y,44,44,"More repeats",icons.INCREASE,h.STYLE_TOOL,panel,paper,15)
            h.control_state(FEWER,self.total > MIN_TOTAL,False)
            h.control_state(MORE,self.total < MAX_TOTAL,False)
            h.text(11,x+side+5,bottom+8,rail-2*side-10,44,"Page center",14,align=h.ALIGN_CENTER,color=paper)
            return
        for row in range(2):
            var rotation = row == 0
            var y = bottom-92+50*Float32(row)
            var label = String(self.degrees,"°") if rotation else String(self.percent,"%")
            h.text(Int32(10+row),x+2,y,58,44,label,16,weight=h.WEIGHT_BOLD,color=paper)
            var value = Float32(self.degrees+180)/360 if rotation else Float32(self.percent-25)/175
            h.slider(Int32(ANGLE if rotation else SCALE),x+61,y,rail-164,44,
                     "Rotation in degrees" if rotation else "Scale in percent",value,accent,panel)
            h.button(Int32(LEFT if rotation else HALF),right-92,y,44,44,
                     "Rotate left 90 degrees" if rotation else "½×",icons.ROTATE_LEFT if rotation else "",
                     h.STYLE_TOOL,panel,paper,15)
            h.button(Int32(RIGHT if rotation else DOUBLE),right-44,y,44,44,
                     "Rotate right 90 degrees" if rotation else "2×",icons.ROTATE_RIGHT if rotation else "",
                     h.STYLE_TOOL,panel,paper,15)
        h.button(WIDTH,x+side+5,bottom+8,rail-2*side-10,44,
                 "Scale strokes" if self.widths else "Keep widths","",h.STYLE_TOOL,
                 accent if self.widths else panel,chrome if self.widths else paper,14)
        h.control_state(WIDTH,True,self.widths)


    def overlay(self, source: Studio, x: Float32, y: Float32, zoom: Float32,
                width: Float64, height: Float64):
        if self.revision != source.revision:
            return
        var count = self.total-1 if self.radial else 1
        var detail = len(self.slots)*count <= PREVIEW_MARKS and self.vertices*count <= PREVIEW_POINTS
        try:
            for i in range(count):
                var t = radial_matrix(i+1,self.total,width/2,height/2) if self.radial else self.matrix()
                self.ghost(source,x,y,zoom,t,detail)
                if i == 0:
                    var cx = x+zoom*Float32(t.pivot_x)
                    var cy = y+zoom*Float32(t.pivot_y)
                    h.ellipse(cx-5,cy-5,10,10,0xFFFFFFFF)
                    h.ellipse(cx-3,cy-3,6,6,GHOST)
        except:
            return

    def ghost(self, source: Studio, x: Float32, y: Float32, zoom: Float32, t: Similarity, detail: Bool):
        if not self.radial or not detail:
            h.path_begin()
            for i in range(4):
                var corner = t.point(self.box.x1 if i == 1 or i == 2 else self.box.x0,
                                     self.box.y1 if i >= 2 else self.box.y0)
                var cx = x+zoom*Float32(corner.x)
                var cy = y+zoom*Float32(corner.y)
                if i == 0:
                    h.path_move(cx,cy)
                else:
                    h.path_line(cx,cy)
            h.path_close()
            h.path_paint(0,0,GHOST,1,0.75)
        if not detail:
            return
        # Trace centerlines and fill edges only. Keep the original paint visible.
        h.path_begin()
        for slot in self.slots:
            ref mark = source.marks[slot]
            var d = source.offset(slot)
            if mark.curve >= 0:
                ref curve = source.curves[Int(mark.curve)]
                var p = t.point(curve._knots[0].x+d.x,curve._knots[0].y+d.y)
                h.path_move(x+zoom*Float32(p.x),y+zoom*Float32(p.y))
                for i in range(curve.segment_count()):
                    var a = curve._knots[i]
                    var b = curve._knots[(i+1)%curve.count()]
                    var q = t.point(b.x+d.x,b.y+d.y)
                    if a.outgoing == BezierKind.CUBIC:
                        var u = t.point(a.out_x+d.x,a.out_y+d.y)
                        var v = t.point(b.in_x+d.x,b.in_y+d.y)
                        h.path_cubic(x+zoom*Float32(u.x),y+zoom*Float32(u.y),
                                     x+zoom*Float32(v.x),y+zoom*Float32(v.y),
                                     x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                    else:
                        h.path_line(x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                if curve.closed:
                    h.path_close()
            else:
                for i in range(len(mark.points)):
                    var v = mark.points[i]
                    var q = t.point(v.x+d.x,v.y+d.y)
                    if i:
                        h.path_line(x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                    else:
                        h.path_move(x+zoom*Float32(q.x),y+zoom*Float32(q.y))
                if mark.filled:
                    h.path_close()
        h.path_paint(0,0,GHOST,2,0.95)
