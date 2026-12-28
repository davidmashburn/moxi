"""Preview a replacement contour in place, with no document mutations."""
import marker_panel as mp
import dash_panel as dp
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.bezier import BezierPath
from moxi_vector.offset import MAX_OFFSET
from moxi_vector.boolean import curved
from moxi_vector.stroke_style import CapStyle, StrokeStyle, StrokeSide
from moxi_vector.parallel import JoinStyle, offset_contour
from moxi_vector.corners import CornerStyle, CornerSpec, MAX_CORNER_SIZE, ALL_CORNERS, corners, trimmed, CornerGrip, corner_grip
from moxi_vector.studio import Studio, MAX_PATH_KNOTS, measure_curve

comptime SHOW = 275
comptime ROUND = 276
comptime BEVEL = 277
comptime SINGLE = 278
comptime ALL = 279
comptime LESS = 280
comptime SLIDER = 281
comptime MORE = 282
comptime CANCEL = 283
comptime APPLY = 284
comptime COMPARE = 285


comptime INVERTED = 557
comptime CAPS = 561
comptime MAX_MITER = 16
comptime MITER = 560
comptime OFFSET = 307
comptime INSET = 308
comptime OUTSET = 309
comptime COPY = 310


@fieldwise_init
struct CornerDrag(ImplicitlyCopyable):
    var id: Int
    var stylus: Bool
    var vertex: Int
    var single: Bool
    var spec: CornerSpec
    var x: Float64
    var y: Float64
    var grip: CornerGrip


struct ContourPanel(Movable):
    # A nonzero distance selects Offset. Corners has its own size and style.
    var stroke: Bool
    var closed: Bool
    var side: StrokeSide
    var markers: mp.MarkerPanel
    var ends: StrokeStyle
    var dashes: Optional[dp.DashPanel]
    var drag: Optional[CornerDrag]
    var samples: Int
    var join: JoinStyle
    var resolved: Bool
    var distance: Int
    var slot: Int
    var vertex: Int
    var single: Bool
    var spec: CornerSpec
    var original: Bool
    var available: Bool
    var limited: Int
    var changed: Int
    var path: BezierPath

    def __init__(out self, book: Studio, slot: Int, vertex: Int, offset: Bool, var dashes: Optional[dp.DashPanel] = None,
                 stroke: Bool = False):
        self.stroke = stroke
        self.side = StrokeSide.CENTER
        self.markers = mp.MarkerPanel()
        self.ends = StrokeStyle.round()
        self.closed = book.curves[Int(book.marks[slot].curve)].closed
        self.dashes = dashes^
        self.drag = None
        self.samples = 0
        self.join = JoinStyle.MITER
        self.resolved = False
        self.distance = 8 if offset else 0
        self.slot = slot
        self.vertex = vertex
        self.single = Bool(trimmed(book.curves[Int(book.marks[slot].curve)],vertex,CornerStyle.ROUND,16))
        self.spec = CornerSpec(vertex if self.single else ALL_CORNERS,CornerStyle.ROUND,16)
        self.original = False
        self.available = False
        self.limited = 0
        self.changed = 0
        self.path = BezierPath()
        self.preview(book)

    def expands(self) -> Bool:
        return self.stroke or Bool(self.dashes)

    def preview(mut self, book: Studio):
        self.original = False
        self.available = False
        ref source = book.curves[Int(book.marks[self.slot].curve)]
        try:
            var style = book.path_paint(self.slot)
            if self.dashes:
                ref draft = self.dashes.value()
                self.path = draft.guide.expand(style.width,draft.pattern(),self.ends)
            elif self.stroke:
                self.path = book.outline_stroke(self.slot,self.ends,self.side,self.markers.ends)
            elif self.distance:
                self.resolved = source.compound() or self.join != JoinStyle.MITER or curved(source)
                self.path = offset_contour(source,self.distance,self.join,MAX_PATH_KNOTS)
            else:
                self.path = corners(source,self.spec,self.limited,MAX_PATH_KNOTS)
            self.samples = measure_curve(self.path,style.width,style.filled or self.expands(),style.outline).sample_count()
            self.changed = self.path.count()-source.count()
            self.available = True
        except:
            self.changed = 0

    def overlay(self, book: Studio, x: Float32, y: Float32, scale: Float32):
        if self.original or self.distance or self.expands() or not self.single:
            return
        var g = corner_grip(book.curves[Int(book.marks[self.slot].curve)],self.vertex)
        if not g:
            return
        var grip = g.value()
        var r = Float32(grip.reach(self.spec.size,Float64(scale)))*scale
        var cx = x+Float32(grip.x)*scale
        var cy = y+Float32(grip.y)*scale
        var nx = Float32(grip.nx)
        var ny = Float32(grip.ny)
        var gx = cx+nx*r
        var gy = cy+ny*r
        h.line(cx+nx*5,cy+ny*5,gx,gy,3,0xFFFFFFFF)
        h.line(cx+nx*5,cy+ny*5,gx,gy,1,0x225DD8FF)
        h.ellipse(cx-5,cy-5,10,10,0xFFFFFFFF)
        h.ellipse(cx-3,cy-3,6,6,0x225DD8FF)
        h.ellipse(gx-9,gy-9,18,18,0xFFFFFFFF)
        h.ellipse(gx-7,gy-7,14,14,0x225DD8FF)

    def restore(mut self, book: Studio):
        var drag = self.drag.value()
        self.drag = None
        self.spec = drag.spec
        self.vertex = drag.vertex
        self.single = drag.single
        self.preview(book)

    def point(mut self, book: Studio, x: Float64, y: Float64, scale: Float64,
              id: Int, stylus: Bool, begin: Bool, end: Bool, cancel: Bool) -> Bool:
        if self.original or self.distance or self.expands():
            return False
        var changed = False
        if begin:
            if self.drag:
                if not stylus or self.drag.value().stylus:
                    return False
                self.restore(book)
                changed = True
            ref path = book.curves[Int(book.marks[self.slot].curve)]
            var g = corner_grip(path,self.vertex)
            var vertex = self.vertex
            var retarget = not g or not g.value().hit(x,y,self.spec.size,scale)
            if retarget:
                # Tapping a vertex selects One. Dragging the visible grip
                # instead keeps All in effect when it was requested.
                var distance = (22/scale)**2
                vertex = -1
                for i in range(path.count()):
                    var d = (x-path._knots[i].x)**2+(y-path._knots[i].y)**2
                    if d <= distance:
                        var candidate = corner_grip(path,i)
                        if candidate:
                            distance = d
                            vertex = i
                            g = candidate
                if vertex < 0:
                    return changed
                changed = True
            self.drag = CornerDrag(id,stylus,self.vertex,self.single,self.spec,x,y,g.value())
            if retarget:
                self.single = True
                self.vertex = vertex
                self.spec.vertex = vertex
                self.preview(book)
        if not self.drag or self.drag.value().id != id or self.drag.value().stylus != stylus:
            return changed
        if cancel:
            self.restore(book)
            return True
        var drag = self.drag.value()
        if end:
            self.drag = None
        var size = drag.grip.adjust(drag.spec.size,x-drag.x,y-drag.y)
        if self.spec.size != size:
            self.spec.size = size
            self.preview(book)
            return True
        return changed

    def adjust(mut self, id: Int, x: Float32, book: Studio):
        if id == COMPARE and self.available:
            self.original = not self.original
            return
        if self.expands():
            if self.stroke and not self.closed and (id == mp.SHOW or self.markers.editing):
                if not self.markers.change(id,x):
                    return
            elif CAPS <= id < CAPS+3:
                if self.dashes and self.dashes.value().has_dots() and id == CAPS:
                    return
                if self.stroke and self.closed:
                    self.side = StrokeSide(id-CAPS-1)
                else:
                    self.ends.cap = CapStyle(id-CAPS)
            elif id == MITER or id == ROUND or id == BEVEL:
                self.ends.join = JoinStyle.MITER if id == MITER else JoinStyle.ROUND if id == ROUND else JoinStyle.BEVEL
            elif self.dashes:
                if not self.dashes.value().change(id,x):
                    return
                if self.dashes.value().has_dots() and self.ends.cap == CapStyle.BUTT:
                    self.ends.cap = CapStyle.ROUND
            elif self.ends.join == JoinStyle.MITER and (id == LESS or id == MORE):
                self.ends.miter = Float64(max(1,min(MAX_MITER,Int(self.ends.miter)+(1 if id == MORE else -1))))
            elif self.ends.join == JoinStyle.MITER and id == SLIDER and x >= 0 and x <= 1:
                self.ends.miter = Float64(1+Int(x*Float32(MAX_MITER-1)+0.5))
            else:
                return
        elif self.distance:
            var size = abs(self.distance)
            var inward = self.distance < 0
            if id == INSET or id == OUTSET:
                inward = id == INSET
            elif id == MITER or id == ROUND or id == BEVEL:
                self.join = JoinStyle.MITER if id == MITER else JoinStyle.ROUND if id == ROUND else JoinStyle.BEVEL
            elif id == LESS or id == MORE:
                size = max(1,min(MAX_OFFSET,size+(1 if id == MORE else -1)))
            elif id == SLIDER and x >= 0 and x <= 1:
                size = 1+Int(x*Float32(MAX_OFFSET-1)+0.5)
            else:
                return
            self.distance = -size if inward else size
        elif id == ROUND or id == BEVEL or id == INVERTED:
            self.spec.style = CornerStyle.INVERTED if id == INVERTED else CornerStyle(id-ROUND)
        elif id == ALL or (id == SINGLE and self.single):
            self.spec.vertex = ALL_CORNERS if id == ALL else self.vertex
        elif id == LESS or id == MORE:
            self.spec.size = max(1,min(MAX_CORNER_SIZE,self.spec.size+(1 if id == MORE else -1)))
        elif id == SLIDER and x >= 0 and x <= 1:
            self.spec.size = 1+Int(x*Float32(MAX_CORNER_SIZE-1)+0.5)
        else:
            return
        self.preview(book)

    def title(self) -> String:
        if self.stroke:
            if not self.available:
                if self.markers.ends.active():
                    return String("Try a smaller arrow")
                return String("Cannot expand this style")
            if self.markers.editing:
                var m = self.markers.current()
                return String("Start" if self.markers.start else "End"," · ",m.percent,"%") if m.active() else String("Choose an arrow")
            if self.ends.join == JoinStyle.MITER:
                return String("Miter limit ",Int(self.ends.miter))
            return String("Expand stroke")
        if self.dashes:
            if not self.available:
                return String("Try a different interval")
            ref d = self.dashes.value()
            if len(d.pairs) > 1:
                return String("Dash pair ",d.active+1," of ",len(d.pairs))
            return String("Expand to outlines")
        if self.distance:
            var name = " · miter" if self.join == JoinStyle.MITER else " · round" if self.join == JoinStyle.ROUND else " · bevel"
            return String("Inset " if self.distance < 0 else "Outset ",abs(self.distance),
                          name if self.available else " · unavailable")
        if not self.available:
            return String("No usable line corners")
        var title = String("Radius " if self.spec.style != CornerStyle.BEVEL else "Inset ",self.spec.size)
        if self.limited:
            return String(title," · ",self.limited," limited")
        return String(title," · ",self.changed," corner" if self.changed == 1 else " corners")

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        if self.expands():
            var step = (rail+4)/3
            var miter = self.ends.join == JoinStyle.MITER
            var sides = self.closed and self.stroke
            var dots = Bool(self.dashes) and self.dashes.value().has_dots()
            var y = bottom-Float32(254 if self.markers.editing else 252 if self.dashes else 150)
            h.rect(x-8,y-6,rail+16,bottom-y+10,12,chrome)
            if self.markers.editing:
                self.markers.controls(x,bottom,rail,chrome,panel,paper,accent)
                self.footer(x,bottom,rail,chrome,panel,paper,accent,writable)
                return
            if self.dashes and self.dashes.value().editing:
                self.dashes.value().selectors(x,y,step,chrome,panel,paper,accent)
                self.dashes.value().controls(x,bottom,rail,chrome,panel,paper,accent)
                self.footer(x,bottom,rail,chrome,panel,paper,accent,writable)
                return
            for i in range(3):
                var id = CAPS+i
                var active = (self.side.value+1 if sides else self.ends.cap.value) == i
                var label = String("Butt" if not i else "Round cap" if i == 1 else "Square")
                if sides:
                    label = "Inside" if not i else "Center" if i == 1 else "Outside"
                h.button(Int32(id),x+Float32(i)*step,y,step-4,44,label,"",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(Int32(id),not dots or i != 0,active)
                id = MITER if not i else ROUND+i-1
                label = "Miter" if not i else "Round join" if i == 1 else "Bevel"
                active = self.ends.join.value == i
                h.button(Int32(id),x+Float32(i)*step,y+52,step-4,44,label,"",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(Int32(id),not dots or not self.dashes.value().only_dots(),active)
            if self.dashes:
                self.dashes.value().controls(x,bottom,rail,chrome,panel,paper,accent)
                self.footer(x,bottom,rail,chrome,panel,paper,accent,writable)
                return
            y = bottom-46
            var span = rail
            if not self.closed:
                span -= step
                var active = self.markers.ends.active()
                h.button(mp.SHOW,x+span+4,y,step-4,44,"Arrows","",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(mp.SHOW,True,active)
            h.button(LESS,x,y,44,44,"Lower miter limit",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
            h.button(MORE,x+span-44,y,44,44,"Raise miter limit",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
            h.control_state(LESS,miter and self.ends.miter > 1,False)
            h.control_state(MORE,miter and self.ends.miter < Float64(MAX_MITER),False)
            h.slider(SLIDER,x+50,y,span-100,44,"Miter limit",Float32(self.ends.miter-1)/Float32(MAX_MITER-1),accent,panel)
            h.control_state(SLIDER,miter,False)
            self.footer(x,bottom,rail,chrome,panel,paper,accent,writable)
            return
        var y = bottom-98
        h.rect(x-8,y-6,rail+16,108,12,chrome)
        var step = (rail+4)/5
        if self.distance:
            for i in range(5):
                var id = INSET+i if i < 2 else MITER if i == 2 else ROUND+i-3
                var label = String("Inset" if i == 0 else "Outset" if i == 1 else "Miter" if i == 2 else "Round" if i == 3 else "Bevel")
                var active = (self.distance < 0) == (i == 0) if i < 2 else self.join.value == i-2
                h.button(Int32(id),x+Float32(i)*step,y,step-4,44,label,"",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(Int32(id),True,active)
        for i in range(0 if self.distance else 5):
            var id = INVERTED if i == 2 else ROUND+i if i < 2 else SINGLE+i-3
            var label = String("Round" if id == ROUND else "Bevel" if id == BEVEL else "Invert")
            var active = i == self.spec.style.value
            if id == SINGLE or id == ALL:
                label = "One" if id == SINGLE else "All"
                active = (id == ALL) == (self.spec.vertex == ALL_CORNERS)
            h.button(Int32(id),x+Float32(i)*step,y,step-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(Int32(id),id != SINGLE or self.single,active)
        y = bottom-46
        var size = abs(self.distance) if self.distance else self.spec.size
        var limit = MAX_OFFSET if self.distance else MAX_CORNER_SIZE
        h.button(LESS,x,y,44,44,"Smaller offset" if self.distance else "Smaller corner",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
        h.button(MORE,x+rail-44,y,44,44,"Larger offset" if self.distance else "Larger corner",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
        h.control_state(LESS,size > 1,False)
        h.control_state(MORE,size < limit,False)
        h.slider(SLIDER,x+50,y,rail-100,44,"Offset distance" if self.distance else "Corner size",
                 Float32(size-1)/Float32(limit-1),accent,panel)
        self.footer(x,bottom,rail,chrome,panel,paper,accent,writable)

    def footer(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
               panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom+8
        var step = (rail+4)/Float32(4 if self.distance else 3)
        h.button(CANCEL,x,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.button(COMPARE,x+step,y,step-4,44,"Preview" if self.original else "Original","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(COMPARE,self.available,False)
        if self.distance:
            h.button(COPY,x+2*step,y,step-4,44,"Copy","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(COPY,writable and self.available and not self.original,False)
        h.button(APPLY,x+rail+4-step,y,step-4,44,"Expand" if self.expands() else "Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and self.available and not self.original,False)
