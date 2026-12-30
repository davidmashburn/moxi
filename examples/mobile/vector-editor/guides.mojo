"""Opt-in snapping for precision tools. A missed deadline leaves input untouched."""
from std.time import perf_counter_ns
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.ink import InkSample, LiveInk
from moxi_vector.ring_detail import RingDetail
from moxi_vector.stroke_ring import StrokeRing, RingShape, MIN_RATIO
from moxi_vector.stroke_axis import Bearing, Perspective, StrokeAxis
from moxi_vector.studio import Studio
from moxi_vector.grid import DrawingGrid, GRID_MIN, GRID_MAX
from moxi_vector.visibility import InkBounds
from moxi_vector.rulers import GuideAction, Rulers, GuideLine
from moxi_vector.snap import SnapCursor
from nodes import Nodes, ANCHOR

comptime ART = 348
comptime GRID = 349
comptime FINER = 350
comptime COARSER = 351
comptime LINES = 385
comptime ADD_X = 386
comptime ADD_Y = 387
comptime MOVE_LINE = 388
comptime REMOVE_LINE = 389
comptime BACK = 390
comptime RULER = 759
comptime ANGLE = 760
comptime LESS = 761
comptime MORE = 762
comptime LEVEL = 763
comptime EXIT_RULER = 764
comptime POINT = 765
comptime PLACE_POINT = 766
comptime CENTER_POINT = 767
comptime CANCEL_POINT = 768
comptime RINGS = 769
comptime OVAL = 770
comptime RATIO = 771
comptime QUICK_RATIO = 772
comptime TALL = 773
comptime CLOSE_OVAL = 774
comptime TWO_POINT = 775
comptime LEFT_POINT = 776
comptime RIGHT_POINT = 777
comptime UP = 778
comptime RESET_PAIR = 779
comptime EXIT_PAIR = 780
comptime THREE_POINT = 781
comptime PARALLEL_UP = 782
comptime SNAP_INPUT_NS = 750_000
comptime SNAP_RADIUS = 10


struct Guides(Movable):
    var enabled: Bool
    var mode: Int
    var angle: Int
    var axis: StrokeAxis
    var detail: RingDetail
    var ring: StrokeRing
    var oval_panel: Bool
    var ratio: Int
    var tall: Bool
    var pair: Perspective
    var focus: InkSample
    var draft: InkSample
    var placing: Bool
    var dragging: Bool
    var rulers: Rulers
    var grid: DrawingGrid
    var showing: Bool
    var x: Float64
    var y: Float64
    var dx: Float64
    var dy: Float64

    def __init__(out self):
        self.mode = ART
        self.angle = 0
        self.axis = StrokeAxis()
        self.ring = StrokeRing()
        self.detail = RingDetail()
        self.oval_panel = False
        self.ratio = 100
        self.tall = False
        self.pair = Perspective()
        self.focus = InkSample(-1,0,0)
        self.draft = self.focus
        self.placing = False
        self.dragging = False
        self.rulers = Rulers()
        self.grid = DrawingGrid()
        self.enabled = False
        self.showing = False
        self.x = 0
        self.y = 0
        self.dx = 0
        self.dy = 0

    def target(mut self, studio: Studio, var point: InkSample, scale: Float64,
               exclude: Int = -1) -> InkSample:
        self.showing = False
        self.dx = 0
        self.dy = 0
        if not self.enabled or self.assisting():
            return point
        if self.mode == GRID or self.mode == LINES:
            var x = point.x
            var y = point.y
            var hit = (self.grid.snap(point,SNAP_RADIUS) if self.mode == GRID else
                       self.rulers.snap(point,scale,SNAP_RADIUS))
            if hit:
                self.showing = True
                self.x = point.x
                self.y = point.y
                self.dx = point.x-x
                self.dy = point.y-y
            return point
        var start = perf_counter_ns()
        try:
            var cursor = SnapCursor(studio, point.x, point.y, scale, SNAP_RADIUS,
                                    include_locked=True, exclude_slot=exclude)
            for _ in range(512):
                if cursor.advance(studio, 512):
                    var hit = cursor.result()
                    if hit.complete and hit.found:
                        self.showing = True
                        self.x = hit.x
                        self.y = hit.y
                        self.dx = hit.x-point.x
                        self.dy = hit.y-point.y
                        point.x = hit.x
                        point.y = hit.y
                    break
                if perf_counter_ns()-start >= SNAP_INPUT_NS:
                    break
        except:
            return point
        return point

    def adjusted(self, var point: InkSample) -> InkSample:
        # Move the entire tangent gesture, so a snapped tap stays a corner.
        point.x += self.dx
        point.y += self.dy
        return point

    def drag(mut self, studio: Studio, node: Nodes, point: InkSample) -> InkSample:
        self.showing = False
        if not self.enabled or node.slot < 0 or node.resizing or node.grip != ANCHOR:
            return point
        var dx = point.x-node.origin.x
        var dy = point.y-node.origin.y
        if (dx*dx+dy*dy)*node.scale*node.scale < 4:
            return point
        var offset = studio.offset(node.slot)
        var curve = studio.marks[node.slot].curve >= 0
        var x = (node.knot.x if curve else node.initial.x)+offset.x+dx
        var y = (node.knot.y if curve else node.initial.y)+offset.y+dy
        _ = self.target(studio, InkSample(point.id, x, y), node.scale, node.slot)
        return self.adjusted(point)

    def armed(self) -> Bool:
        return self.enabled and self.mode == LINES and self.rulers.tool != GuideAction.NONE

    def action(mut self, id: Int) -> String:
        if id == ART or id == GRID or id == LINES or id == BACK:
            self.rulers.cancel()
            self.mode = ART if id == BACK else id
        elif self.mode == GRID and id == FINER:
            self.grid.spacing = max(GRID_MIN,self.grid.spacing//2)
        elif self.mode == GRID and id == COARSER:
            self.grid.spacing = min(GRID_MAX,self.grid.spacing*2)
        elif self.mode == LINES and ADD_X <= id <= REMOVE_LINE:
            self.rulers.arm(GuideAction(id-ADD_X+1))
            if self.rulers.tool == GuideAction.VERTICAL:
                return "Drag a vertical guide"
            if self.rulers.tool == GuideAction.HORIZONTAL:
                return "Drag a horizontal guide"
            if self.rulers.tool == GuideAction.MOVE:
                return "Drag a guide"
            if self.rulers.tool == GuideAction.REMOVE:
                return "Tap a guide to remove it"
        return "Snap to guides" if self.mode == LINES else "Snap to grid" if self.mode == GRID else "Snap to artwork"

    def assisting(self) -> Bool:
        return self.mode == RULER or self.mode == POINT or self.mode == RINGS or self.mode == TWO_POINT

    def cancel_point(mut self):
        self.placing = False
        self.dragging = False

    def placement_prompt(self) -> String:
        if self.mode == TWO_POINT:
            if self.pair.bearing == Bearing.UP:
                return "Place third point"
            return "Place left point" if self.pair.bearing == Bearing.LEFT else "Place right point"
        return "Place ring center" if self.mode == RINGS else "Place vanishing point"

    def place(mut self, var sample: InkSample, width: Float32, height: Float32,
              scale: Float32, end: Bool):
        if self.mode != TWO_POINT:
            sample.x = max(0.0,min(sample.x,Float64(width)))
            sample.y = max(0.0,min(sample.y,Float64(height)))
        self.draft = sample
        if end:
            if self.mode == TWO_POINT:
                self.pair = self.pair.moved(sample,Float64(scale))
            else:
                self.focus = sample
            self.cancel_point()

    def begin_stroke(mut self, contact: InkSample, pressure: Bool, scale: Float64):
        self.axis = StrokeAxis()
        self.detail.reset()
        self.ring = StrokeRing()
        if not pressure or not self.enabled:
            return
        if self.mode == TWO_POINT:
            self.axis = self.pair.axis(contact,scale)
        elif self.mode == POINT:
            self.axis = StrokeAxis.toward(contact,self.focus,scale)
        elif self.mode == RULER:
            self.axis = StrokeAxis.parallel(contact,self.angle)
        elif self.mode == RINGS:
            self.ring = StrokeRing.through(contact,self.focus,scale,self.shape())

    def project(self, sample: InkSample, ink: LiveInk, predicted: Bool = False) -> InkSample:
        if self.ring.enabled():
            return self.ring.project(sample,ink,predicted)
        return self.axis.project(sample)

    def shape(self) -> RingShape:
        return RingShape(self.ratio,self.tall,self.angle)

    def accepts(self, id: Int) -> Bool:
        if self.mode == ART:
            return id == RULER or id == POINT
        if self.mode == RINGS and self.oval_panel:
            return RATIO <= id <= CLOSE_OVAL or id == LEVEL
        if self.mode == TWO_POINT:
            return (LEFT_POINT <= id <= RESET_PAIR
                    or (id == EXIT_PAIR and not self.pair.three_point)
                    or (id == PARALLEL_UP and self.pair.three_point)
                    or (id == THREE_POINT and self.pair.parallel_up())
                    or (id == PLACE_POINT and not self.pair.parallel_up()))
        if self.mode == POINT and id == TWO_POINT:
            return True
        if self.mode == RINGS and id == OVAL:
            return True
        if self.mode == POINT or self.mode == RINGS:
            return (id == PLACE_POINT or id == CENTER_POINT or id == EXIT_RULER
                    or id == RULER or id == RINGS or id == POINT)
        return self.mode == RULER and ANGLE <= id <= EXIT_RULER

    def ruler_action(mut self, id: Int, value: Float32, width: Float32, height: Float32) -> String:
        if id == TWO_POINT or self.mode == TWO_POINT:
            if id == EXIT_PAIR:
                self.mode = POINT
                return "Vanishing point"
            self.mode = TWO_POINT
            if id == RESET_PAIR or self.pair.left == self.pair.right:
                var keep_third = self.pair.three_point
                self.pair = Perspective(Float64(width),Float64(height))
                self.pair.three_point = keep_third
            if id == THREE_POINT or id == PARALLEL_UP:
                self.pair.verticals(id == THREE_POINT)
            elif LEFT_POINT <= id <= UP:
                self.pair.bearing = Bearing(id-LEFT_POINT)
            self.placing = id == PLACE_POINT and not self.pair.parallel_up()
            return "Three-point perspective" if self.pair.three_point else "Two-point perspective"
        if self.mode == RINGS and (id == OVAL or self.oval_panel):
            if id == OVAL or id == CLOSE_OVAL:
                self.oval_panel = id == OVAL
            elif id == RATIO:
                self.ratio = MIN_RATIO+Int(h.clamp(value,0,1)*Float32(100-MIN_RATIO)+0.5)
            elif id == QUICK_RATIO:
                self.ratio = 50 if self.ratio == 100 else 100
            elif id == TALL:
                self.tall = not self.tall
            elif id == LEVEL:
                self.angle = 0
            return String("Ring ratio ",self.ratio,"%")
        self.oval_panel = False
        if id == EXIT_RULER:
            self.mode = ART
            return "Snap to artwork"
        if id == RULER:
            self.mode = RULER
        elif id == POINT or id == RINGS or id == CENTER_POINT or id == PLACE_POINT:
            if id == POINT or id == RINGS:
                self.mode = id
            if id == CENTER_POINT or self.focus.id < 0:
                self.focus = InkSample(0,Float64(width)/2,Float64(height)/2)
            self.placing = id == PLACE_POINT
            return "Concentric rings" if self.mode == RINGS else "Vanishing point"
        elif self.mode == RULER:
            if id == ANGLE:
                self.angle = Int(h.clamp(value,0,1)*180+0.5)-90
            elif id == LESS:
                self.angle = max(-90,self.angle-15)
            elif id == MORE:
                self.angle = min(90,self.angle+15)
            elif id == LEVEL:
                self.angle = 0
        return String("Ruler ",self.angle,"°")

    def draw_axis(self, view: InkBounds, left: Float32, top: Float32, scale: Float32, live: Bool):
        if not self.enabled or not self.assisting():
            return
        if self.mode == TWO_POINT:
            self.draw_pair(view,left,top,scale,live)
            if live and not self.axis.enabled:
                return
            if not live and not self.pair.parallel_up():
                return
        elif self.mode == POINT or self.mode == RINGS:
            self.draw_point(view,left,top,scale,live)
            if self.mode == RINGS or not live or not self.axis.enabled:
                return
        var center = InkSample(0,(view.x0+view.x1)/2,(view.y0+view.y1)/2)
        var angle = 90 if self.mode == TWO_POINT else self.angle
        var line = self.axis if live else StrokeAxis.parallel(center,angle)
        var span = Float32((view.x1-view.x0)+(view.y1-view.y0))*scale
        var dx = Float32(line.dx)
        var dy = Float32(line.dy)
        # The enclosing page clip trims these segments even in a rotated view.
        var count = 0 if live else 2
        for i in range(-count,count+1):
            var offset = Float32(i)*48
            var x = left+Float32(line.x)*scale-dy*offset
            var y = top+Float32(line.y)*scale+dx*offset
            h.line(x-span*dx,y-span*dy,x+span*dx,y+span*dy,1,
                   UInt32(0x2262D8B0) if live else UInt32(0x2262D855))

    def draw_pair(self, view: InkBounds, left: Float32, top: Float32, scale: Float32, live: Bool):
        var pair = self.pair.moved(self.draft,Float64(scale)) if self.dragging else self.pair
        var y = top+Float32(pair.horizon)*scale
        h.line(left+Float32(view.x0)*scale,y,left+Float32(view.x1)*scale,y,1,0x2262D88C)
        for i in range(3 if pair.three_point else 2):
            var side = Bearing(i)
            var target = pair.focus(side)
            var x = left+Float32(target.x)*scale
            y = top+Float32(target.y)*scale
            if pair.bearing == side:
                if not live:
                    self.fan(target,view,x,y,scale)
                self.crosshair(x,y)
            else:
                h.stroke_ellipse(x-5,y-5,10,10,3,0xFFFFFFFF)
                h.stroke_ellipse(x-5,y-5,10,10,1,0x2262D8B0)

    def draw_point(self, view: InkBounds, left: Float32, top: Float32, scale: Float32, live: Bool):
        var target = self.draft if self.dragging else self.focus
        var x = left+Float32(target.x)*scale
        var y = top+Float32(target.y)*scale
        if self.mode == RINGS:
            var oval = self.ring.shape if live else self.shape()
            var c = Float32(oval.c)
            var s = Float32(oval.s)
            # Rotate the unscaled ellipse so its outline stays one point thick.
            h.push_transform(c,s,-s,c,x,y)
            if live:
                if self.ring.enabled():
                    var r = Float32(self.ring.radius)*scale
                    var b = r*Float32(oval.ratio)
                    h.stroke_ellipse(-r,-b,2*r,2*b,1,0x2262D8B0)
            else:
                for i in range(1,6):
                    var r = Float32(i)*48
                    var b = r*Float32(oval.ratio)
                    h.stroke_ellipse(-r,-b,2*r,2*b,1,0x2262D855)
            h.pop_transform()
        elif not live:
            self.fan(target,view,x,y,scale)
        self.crosshair(x,y)

    def fan(self, target: InkSample, view: InkBounds, x: Float32, y: Float32, scale: Float32):
        # Covers the visible page even when the focus is off screen.
        var span = Float32(max(abs(view.x1-target.x),abs(view.x0-target.x))
                           +max(abs(view.y1-target.y),abs(view.y0-target.y)))*scale
        for angle in range(-90,90,15):
            var line = StrokeAxis.parallel(target,angle)
            var dx = span*Float32(line.dx)
            var dy = span*Float32(line.dy)
            h.line(x-dx,y-dy,x+dx,y+dy,1,0x2262D84D)

    def crosshair(self, x: Float32, y: Float32):
        var color = UInt32(0xA22AA2FF) if self.placing else UInt32(0x2262D8FF)
        h.stroke_ellipse(x-8,y-8,16,16,4,0xFFFFFFFF)
        h.stroke_ellipse(x-8,y-8,16,16,2,color)
        h.line(x-12,y,x+12,y,1,color)
        h.line(x,y-12,x,y+12,1,color)

    def controls(self, x: Float32, y: Float32, rail: Float32, idle: Bool, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, pressure: Bool):
        if self.mode == RINGS and self.oval_panel:
            var edge = x+rail
            h.button(TALL,x,y,54,44,"Tall" if self.tall else "Wide","",h.STYLE_TOOL,panel,paper,14)
            h.slider(RATIO,x+58,y,rail-226,44,"Ring ratio",Float32(self.ratio-MIN_RATIO)/Float32(100-MIN_RATIO),accent,panel)
            h.button(QUICK_RATIO,edge-164,y,54,44,String(self.ratio,"%"),"",h.STYLE_TOOL,panel,paper,14)
            h.button(LEVEL,edge-106,y,52,44,String(self.angle,"°"),"",h.STYLE_TOOL,panel,paper,14)
            h.button(CLOSE_OVAL,edge-50,y,50,44,"Done","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(TALL,idle,self.tall)
            h.control_state(RATIO,idle,False)
            h.control_state(QUICK_RATIO,idle,False)
            h.control_state(LEVEL,idle,False)
            h.control_state(CLOSE_OVAL,idle,False)
            return
        if self.mode == TWO_POINT:
            var cell = (rail+4)/6
            for i in range(6):
                var key = Int32(LEFT_POINT+i)
                var label = String("Left")
                var chosen = i == self.pair.bearing.value
                if i == 1:
                    label = "Right"
                elif i == 2:
                    label = "Third" if self.pair.three_point else "Up"
                elif i == 3:
                    key = THREE_POINT if self.pair.parallel_up() else PLACE_POINT
                    label = "3-pt" if self.pair.parallel_up() else "Move"
                elif i == 4:
                    key = RESET_PAIR
                    label = "Reset"
                elif i == 5:
                    key = PARALLEL_UP if self.pair.three_point else EXIT_PAIR
                    label = "2-pt" if self.pair.three_point else "Back"
                h.button(key,x+cell*Float32(i),y,cell-4,44,label,"",h.STYLE_TOOL,
                         accent if chosen else panel,chrome if chosen else paper,14)
                h.control_state(key,idle and self.accepts(Int(key)),chosen)
            return
        if self.mode == POINT or self.mode == RINGS:
            var count = 6
            var cell = (rail+4)/Float32(count)
            for i in range(count):
                var key = Int32(EXIT_RULER)
                var label = String("Back")
                if i == 0:
                    key = PLACE_POINT
                    label = "Move point" if cell >= 90 else "Move"
                elif i == 1:
                    key = CENTER_POINT
                    label = "Center"
                elif i == 2:
                    key = POINT if self.mode == RINGS else RINGS
                    label = "Point" if self.mode == RINGS else "Rings"
                elif i == 3:
                    key = RULER
                    label = "Ruler"
                elif i == 4:
                    key = OVAL if self.mode == RINGS else TWO_POINT
                    label = "Oval" if self.mode == RINGS else "2-pt"
                h.button(key,x+cell*Float32(i),y,cell-4,44,label,"",h.STYLE_TOOL,panel,paper,14)
                h.control_state(key,idle,False)
            return
        if self.mode == RULER:
            var edge = x+rail
            h.button(LESS,x,y,44,44,"−15°","",h.STYLE_TOOL,panel,paper,14)
            h.slider(ANGLE,x+48,y,rail-212,44,"Ruler angle",Float32(self.angle+90)/180,accent,panel)
            h.button(MORE,edge-160,y,44,44,"+15°","",h.STYLE_TOOL,panel,paper,14)
            h.button(LEVEL,edge-112,y,52,44,String(self.angle,"°"),"",h.STYLE_TOOL,accent,chrome,14)
            h.button(EXIT_RULER,edge-56,y,56,44,"Back","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(LESS,idle and self.angle > -90,False)
            h.control_state(MORE,idle and self.angle < 90,False)
            h.control_state(ANGLE,idle,False)
            h.control_state(LEVEL,idle,True)
            h.control_state(EXIT_RULER,idle,False)
            return
        if self.mode == LINES:
            var cell = (rail+4)/5
            for i in range(5):
                var tool = GuideAction(i+1)
                var chosen = i < 4 and self.rulers.tool == tool
                var key = Int32(ADD_X+i)
                var name = String("Back")
                if i == 0:
                    name = "Vertical" if cell >= 82 else "+ V"
                elif i == 1:
                    name = "Horizontal" if cell >= 96 else "+ H"
                elif i == 2:
                    name = "Move"
                elif i == 3:
                    name = "Remove" if cell >= 82 else "Del"
                h.button(key,x+cell*Float32(i),y,cell-4,44,name,"",h.STYLE_TOOL,
                         accent if chosen else panel,chrome if chosen else paper,14)
                h.control_state(key,idle and (i == 4 or self.rulers.can_use(tool)),chosen)
            return
        var offer = pressure and self.mode == ART
        var step = (rail+4)/5 if offer else (rail-146)/3
        for i in range(3):
            var key = Int32(ART if i == 0 else GRID if i == 1 else LINES)
            var chosen = self.mode == Int(key)
            var caption = String("Guides" if i == 2 else "Grid" if i else "Artwork" if step > 78 else "Art")
            h.button(key,x+step*Float32(i),y,step-4,44,caption,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,13)
            h.control_state(key,idle,chosen)
        var edge = x+rail
        if self.mode == GRID:
            h.button(FINER,edge-146,y,44,44,"Finer grid",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
            h.button(COARSER,edge-44,y,44,44,"Coarser grid",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
            h.control_state(FINER,idle and self.grid.spacing>GRID_MIN,False)
            h.control_state(COARSER,idle and self.grid.spacing<GRID_MAX,False)
            var text = String(self.grid.pitch)
            if self.grid.pitch != self.grid.spacing:
                text = String(self.grid.spacing,"→",self.grid.pitch)
            h.text(5,edge-102,y,58,44,text,13,align=h.ALIGN_CENTER,color=paper)
        elif offer:
            h.button(RULER,x+step*3,y,step-4,44,"Ruler","",h.STYLE_TOOL,panel,paper,13)
            h.button(POINT,x+step*4,y,step-4,44,"Point","",h.STYLE_TOOL,panel,paper,13)
            h.control_state(POINT,idle,False)
            h.control_state(RULER,idle,False)
        else:
            h.text(5,edge-146,y,146,44,"Anchors + centers",14,align=h.ALIGN_CENTER,color=paper)

    def draw_grid(mut self, view: InkBounds, left: Float32, top: Float32, scale: Float32):
        if not self.enabled or self.mode != GRID:
            return
        self.grid.fit(view,Float64(scale))
        for i in range(self.grid.columns):
            var index = self.grid.first_x+i
            var x = left+Float32(index*self.grid.pitch)*scale
            h.line(x,top+Float32(view.y0)*scale,x,top+Float32(view.y1)*scale,1,
                   UInt32(0x405AB160) if index%4 == 0 else UInt32(0x405AB130))
        for j in range(self.grid.rows):
            var index = self.grid.first_y+j
            var y = top+Float32(index*self.grid.pitch)*scale
            h.line(left+Float32(view.x0)*scale,y,left+Float32(view.x1)*scale,y,1,
                   UInt32(0x405AB160) if index%4 == 0 else UInt32(0x405AB130))

    def draw_lines(mut self, view: InkBounds, left: Float32, top: Float32, scale: Float32):
        if not self.enabled or self.mode != LINES:
            return
        self.rulers.view = view
        for i in range(len(self.rulers.lines)):
            if self.rulers.active and i == self.rulers.index:
                continue
            var line = self.rulers.lines[i]
            if line.visible(view):
                draw_line(line,view,left,top,scale,1,0x007FAFCC)
        if self.rulers.active:
            var removing = self.rulers.tool == GuideAction.REMOVE
            draw_line(self.rulers.draft,view,left,top,scale,2,UInt32(0xE43D35FF) if removing else UInt32(0xA22AA2FF))

    def overlay(self, left: Float32, top: Float32, scale: Float32):
        if not self.showing:
            return
        var x = left + Float32(self.x)*scale
        var y = top + Float32(self.y)*scale
        h.stroke_ellipse(x-12, y-12, 24, 24, 5, 0xFFFFFFFF)
        h.stroke_ellipse(x-12, y-12, 24, 24, 2, 0xA22AA2FF)
        h.line(x-18, y, x+18, y, 1, 0xA22AA2FF)
        h.line(x, y-18, x, y+18, 1, 0xA22AA2FF)


def draw_line(line: GuideLine, view: InkBounds, left: Float32, top: Float32,
              scale: Float32, width: Float32, color: UInt32):
    if line.vertical:
        var x = left+Float32(line.position)*scale
        h.line(x,top+Float32(view.y0)*scale,x,top+Float32(view.y1)*scale,width,color)
    else:
        var y = top+Float32(line.position)*scale
        h.line(left+Float32(view.x0)*scale,y,left+Float32(view.x1)*scale,y,width,color)
