"""Box, lasso and move anchors on a single editable path."""
from moxi import app_host as h
from moxi_vector.arrange import Alignment
from moxi_vector.handle_pull import HandlePull, HandleScope
from handle_guides import guides
from moxi_vector.point_corners import SelectedCorners
from moxi_vector.bezier import BezierPath
import point_corner_panel as pc
import point_transform as turn
from moxi_vector.point_shape import PointShape, shape_points
from moxi_vector.point_insert import MAX_EDGE_PARTS, Insertion, insert_points
from moxi_vector.anchor_set import AnchorSet, AnchorTransform, PointSelection
from moxi_vector.ink import InkSample, InkVertex
from moxi_vector.lasso import Lasso
from moxi_vector.studio import Studio

comptime SHOW = 602
comptime BOX = 603
comptime LOOP = 604
comptime ADD = 605
comptime ALL = 606
comptime CLEAR = 607
comptime MOVE = 608
comptime MEAN_X = 609
comptime MEAN_Y = 610
comptime BOTH = 611
comptime RESET = 612
comptime CANCEL = 613
comptime APPLY = 614
comptime ALIGN = 615
comptime LEFT = 616
comptime RIGHT = 617
comptime SPACE_X = 618
comptime TOP = 619
comptime BOTTOM = 620
comptime SPACE_Y = 621
comptime SCULPT = 622
comptime INSERT = 635
comptime MID = 636
comptime AT_LEFT = 637
comptime AT_RIGHT = 638
comptime AT_TOP = 639
comptime AT_BOTTOM = 640
comptime NEW_ONLY = 641
comptime DIVIDE = 1495
comptime FEWER = 1496
comptime MORE = 1497
comptime HANDLES = 645
comptime CORNER = 646
comptime SMOOTH = 647
comptime SYMMETRIC = 648
comptime LINE = 649
comptime CURVE = 650
comptime AUTO = 1509
comptime SCOPE = 651
comptime SELECT = 657
comptime GROW = 658
comptime SHRINK = GROW+PointSelection.SHRINK.value
comptime PREVIOUS = GROW+PointSelection.PREVIOUS.value
comptime NEXT = GROW+PointSelection.NEXT.value
comptime CONTOUR = GROW+PointSelection.CONTOUR.value
comptime INVERT = GROW+PointSelection.INVERT.value
comptime INVERT_ALL = GROW+PointSelection.INVERT_ALL.value
comptime GUIDE = UInt32(0x6333D8FF)
comptime WHITE = UInt32(0xFFFFFFFF)
comptime REGION_LIMIT = 256


def reshapes_point(id: Int) -> Bool:
    return CORNER <= id <= CURVE or id == AUTO


def inserts_point(id: Int) -> Bool:
    return MID <= id <= AT_BOTTOM or id == DIVIDE


def control(column: Int, upper: Bool, section: Int) -> Int:
    if upper:
        if section == HANDLES:
            return pc.SHOW if column == 6 else CORNER+column
        if section == INSERT:
            if column == 1:
                return DIVIDE
            return MID if column == 0 else MID+column-1
        if section == SELECT:
            return GROW+column
        if section == ALIGN:
            return SELECT if column == 6 else LEFT+column
        return SCULPT if column == 6 else BOX+column
    if section == HANDLES and column == 1:
        return AUTO
    if section == INSERT and column < 2:
        return FEWER if column == 0 else MORE
    if section != SHOW and column < 3:
        if column == 0:
            return HANDLES
        return turn.SHOW if column == 1 else INSERT
    if column < 3:
        return MEAN_X+column
    if column == 3:
        return ALIGN
    return RESET+column-4


def label(id: Int, compact: Bool, parts: Int = 2) -> String:
    if id == pc.SHOW:
        return "Round" if compact else "Corners"
    if id == SELECT:
        return "Select"
    if id == GROW:
        return "Grow"
    if id == SHRINK:
        return "Shrink"
    if id == PREVIOUS:
        return "Prev" if compact else "Previous"
    if id == NEXT:
        return "Next"
    if id == CONTOUR:
        return "Path" if compact else "Contour"
    if id == INVERT:
        return "Invert"
    if id == INVERT_ALL:
        return "Inv all" if compact else "Invert all"
    if id == BOX:
        return "Box"
    if id == LOOP:
        return "Lasso"
    if id == ADD:
        return "Add"
    if id == ALL:
        return "All"
    if id == CLEAR:
        return "Clear"
    if id == MOVE:
        return "Move"
    if id == HANDLES:
        return "Nodes" if compact else "Handles"
    if id == AUTO:
        return "Auto"
    if id == CORNER:
        return "Corner"
    if id == SMOOTH:
        return "Smooth"
    if id == SYMMETRIC:
        return "Equal" if compact else "Symmetric"
    if id == LINE:
        return "Line"
    if id == CURVE:
        return "Curve"
    if id == INSERT:
        return "Insert"
    if id == MID:
        return "Mid" if compact else "Midpoint"
    if id == FEWER:
        return "− part" if compact else "Fewer parts"
    if id == MORE:
        return "+ part" if compact else "More parts"
    if id == DIVIDE:
        if parts > 2:
            return String("÷ ",parts) if compact else String(parts," parts")
        return "Half" if compact else "Half length"
    if id == NEW_ONLY:
        return "New" if compact else "New only"
    if AT_LEFT <= id <= AT_BOTTOM:
        if id == AT_LEFT or id == AT_RIGHT:
            return "Left" if id == AT_LEFT else "Right"
        return "Top" if id == AT_TOP else "Bottom"
    if id == turn.SHOW:
        return "Turn" if compact else "Transform"
    if id == SCULPT:
        return "Sculpt"
    if id == MEAN_X:
        return "Avg X" if compact else "Average X"
    if id == MEAN_Y:
        return "Avg Y" if compact else "Average Y"
    if id == BOTH:
        return "Both" if compact else "Average both"
    if id == ALIGN:
        return "Align"
    if id == LEFT:
        return "Left"
    if id == RIGHT:
        return "Right"
    if id == SPACE_X:
        return "Gap X" if compact else "Space X"
    if id == TOP:
        return "Top"
    if id == BOTTOM:
        return "Bottom"
    if id == SPACE_Y:
        return "Gap Y" if compact else "Space Y"
    if id == RESET:
        return "Reset"
    return "Cancel" if id == CANCEL else "Apply"


struct PointsPanel(Movable):
    var slot: Int
    var first: Int
    var edit: AnchorSet
    var turning: Optional[AnchorTransform]
    var rounding: Optional[SelectedCorners]
    var old_size: Int
    var old_pivot: InkVertex
    var mode: Int
    var pulling: Optional[HandlePull]
    var scope: HandleScope
    var section: Int
    var parts: Int
    var new_only: Bool
    var add: Bool
    var active: Bool
    var grip: Int
    var pressure: Float64
    var pointer: Int
    var stylus: Bool
    var start: InkVertex
    var last: InkVertex
    var loop: Lasso
    var dragged: Bool
    var message: String

    def __init__(out self, book: Studio, slot: Int, first: Int) raises:
        self.slot = slot
        self.first = first
        self.edit = AnchorSet(book.curves[Int(book.marks[slot].curve)],first)
        self.turning = None
        self.rounding = None
        self.old_size = 0
        self.old_pivot = InkVertex(0,0,0)
        self.mode = BOX
        self.pulling = None
        self.scope = HandleScope.SINGLE
        self.section = SHOW
        self.parts = 2
        self.new_only = False
        self.add = False
        self.active = False
        self.grip = -1
        self.pressure = 0.5
        self.pointer = 0
        self.stylus = False
        self.start = InkVertex(0,0,0)
        self.last = InkVertex(0,0,0)
        self.loop = Lasso(REGION_LIMIT)
        self.dragged = False
        self.message = ""

    def title(self) -> String:
        if self.message:
            return self.message.copy()
        if self.rounding:
            ref d = self.rounding.value()
            return String(d.size," · ",len(d.sites)," corner" if len(d.sites) == 1 else " corners",
                          " · ",d.limited," limited")
        if self.turning:
            return "Tap or drag to set pivot"
        if self.section == SELECT:
            return String(self.edit.count," of ",self.edit.path.count()," · Select along path")
        if self.section == HANDLES:
            return String(self.edit.count," of ",self.edit.path.count()," · Drag a round handle")
        if self.section == INSERT:
            return String(self.edit.count," of ",self.edit.path.count()," · Insert on selected edges")
        if self.mode == SCULPT:
            return String(self.edit.count," of ",self.edit.path.count()," · Pull a selected point")
        return String(self.edit.count," of ",self.edit.path.count(),
                      " · Drag to move" if self.mode == MOVE else " · Tap or drag to select")

    def shown(self) -> ref[origin_of(self.edit.path,self.rounding.value().path)] BezierPath:
        if self.rounding and self.rounding.value().ready:
            return self.rounding.value().path
        return self.edit.path

    def update_corners(mut self, book: Studio):
        self.message = ""
        try:
            self.rounding.value().preview(self.edit,book,self.slot)
        except:
            self.message = "Try a smaller corner"

    def update_turn(mut self, book: Studio):
        self.message = ""
        try:
            self.turning.value().preview(self.edit,book,self.slot)
        except:
            self.message = "Cannot transform these points"

    def action(mut self, book: Studio, id: Int, value: Float32 = 0):
        if self.active:
            return
        self.message = ""
        ref source = book.curves[Int(book.marks[self.slot].curve)]
        if self.turning:
            if id == turn.BACK:
                self.turning.value().restore(self.edit)
                self.turning = None
            elif id == turn.SET and self.turning.value().ready:
                self.turning.value().accept(self.edit,source)
                self.turning = None
            elif turn.ANGLE <= id <= turn.FLIP_Y:
                turn.adjust(self.turning.value(),id,value)
                self.update_turn(book)
            return
        if self.rounding:
            if id == pc.BACK:
                self.rounding = None
            elif id == pc.SET and self.rounding.value().ready:
                self.rounding.value().accept(self.edit)
                self.rounding = None
            elif pc.ROUND <= id <= pc.SLIDER:
                pc.adjust(self.rounding.value(),id,value)
                self.update_corners(book)
            return
        if id == pc.SHOW and self.section == HANDLES:
            try:
                self.rounding = SelectedCorners(self.edit)
                self.update_corners(book)
            except error:
                self.message = String(error)
            return
        if id == turn.SHOW:
            try:
                self.turning = AnchorTransform(self.edit)
            except:
                self.message = "Select a point first"
            return
        if id == BOX or id == LOOP or ((id == MOVE or id == SCULPT) and self.edit.count):
            self.mode = id
        elif id == ALIGN:
            self.section = ALIGN if self.section == SHOW else SHOW
        elif id == INSERT or id == HANDLES or id == SELECT:
            self.section = ALIGN if self.section == id else id
            self.mode = BOX
        elif GROW <= id <= INVERT_ALL and self.section == SELECT:
            self.edit.step(PointSelection(id-GROW))
        elif id == SCOPE:
            if self.scope == HandleScope.SINGLE:
                self.scope = HandleScope.SIDE
            elif self.scope == HandleScope.SIDE:
                self.scope = HandleScope.BOTH
            else:
                self.scope = HandleScope.SINGLE
        elif reshapes_point(id) and self.section == HANDLES:
            try:
                var shape = PointShape.AUTO if id == AUTO else PointShape(id-CORNER)
                if not shape_points(self.edit,book,self.slot,shape):
                    self.message = "No edge changed" if LINE <= id <= CURVE else "No handle changed"
            except:
                self.message = "Cannot reshape these points"
        elif (id == MORE or id == FEWER) and self.section == INSERT:
            self.parts = min(MAX_EDGE_PARTS,max(2,self.parts+(1 if id == MORE else -1)))
            self.message = String("Divide each edge into ",self.parts," equal parts")
        elif id == NEW_ONLY:
            self.new_only = not self.new_only
        elif inserts_point(id) and self.section == INSERT:
            try:
                var mode = Insertion.EQUAL_LENGTH if id == DIVIDE else Insertion(id-MID)
                var count = insert_points(self.edit,book,self.slot,mode,self.new_only,self.parts if id == DIVIDE else 2)
                if not count:
                    self.message = "No selected edge to split" if id == MID or id == DIVIDE else "No new extremum on selected edges"
                else:
                    self.message = String("Added ",count," · ",self.edit.count," of ",self.edit.path.count()," selected")
            except:
                self.message = "Cannot insert · Try fewer points"
        elif id == ADD:
            self.add = not self.add
            if self.mode == MOVE or self.mode == SCULPT:
                self.mode = BOX
        elif id == ALL or id == CLEAR:
            self.edit.select(id == ALL)
            if id == CLEAR and (self.mode == MOVE or self.mode == SCULPT):
                self.mode = BOX
        elif id == RESET:
            try:
                self.edit = AnchorSet(source,self.first)
                self.mode = BOX
                self.scope = HandleScope.SINGLE
                self.section = SHOW
                self.parts = 2
                self.new_only = False
                self.add = False
            except:
                self.message = "Select the path again"
        elif (MEAN_X <= id <= BOTH or LEFT <= id <= SPACE_Y) and self.edit.count >= 2:
            if (id == SPACE_X or id == SPACE_Y) and self.edit.count < 3:
                return
            try:
                if id <= BOTH:
                    self.edit.average(source,id != MEAN_Y,id != MEAN_X)
                else:
                    var kind = Alignment.START
                    if id == RIGHT or id == BOTTOM:
                        kind = Alignment.END
                    elif id == SPACE_X or id == SPACE_Y:
                        kind = Alignment.CENTERS
                    self.edit.arrange(source,id >= TOP,kind)
                self.edit.finish(book,self.slot)
            except:
                self.rollback(book)
                self.message = "Cannot collapse or overstretch path"

    def rollback(mut self, book: Studio):
        try:
            if len(self.edit._before):
                self.edit.finish(book,self.slot,True)
        except:
            self.message = "Select the path again"

    def cancel_drag(mut self, book: Studio) -> Bool:
        # A resize and a cancelled pointer restore the same snapshot.
        if not self.active:
            return False
        self.active = False
        if self.rounding:
            if self.old_size == self.rounding.value().size:
                return False
            self.rounding.value().size = self.old_size
            self.update_corners(book)
            return True
        if self.turning:
            self.turning.value().pivot = self.old_pivot
            self.update_turn(book)
            return True
        if self.pulling:
            self.pulling.value().restore(self.edit)
            self.pulling = None
            return True
        self.rollback(book)
        return self.mode == MOVE or self.mode == SCULPT

    def sample(mut self, book: Studio, p: InkSample, scale: Float64, stylus: Bool,
               begin: Bool, end: Bool, cancel: Bool, measured: Bool = False) -> Bool:
        var delta = book.offset(self.slot)
        var v = InkVertex(p.x-delta.x,p.y-delta.y,0)
        if begin:
            if self.active or cancel or not p.valid():
                return False
            self.pointer = p.id
            self.stylus = stylus
            self.start = v
            self.last = v
            self.active = True
            self.dragged = False
            self.message = ""
            self.loop.clear()
            if self.rounding:
                self.grip = pc.grip_at(self.rounding.value(),v.x,v.y,scale)
                self.old_size = self.rounding.value().size
                self.active = self.grip >= 0
                return False
            if self.turning:
                self.old_pivot = self.turning.value().pivot
                self.turning.value().pivot = v
                self.update_turn(book)
                return True
            if self.section == HANDLES:
                var hit = guides[False](self.edit,scale,v.x,v.y)
                if hit.knot >= 0:
                    try:
                        self.pulling = HandlePull(self.edit,hit,self.scope)
                    except:
                        self.active = False
                        self.message = "Choose a longer handle"
                    return False
            if self.mode == MOVE:
                self.edit.begin()
            elif self.mode == SCULPT:
                self.grip = self.edit.closest(v.x,v.y,22/scale,True)
                if self.grip < 0:
                    self.active = False
                    self.message = "Start on a selected point"
                    return False
                self.pressure = min(Float64(1),max(Float64(0),p.pressure)) if stylus and measured else Float64(0.5)
                self.edit.sculpt(self.grip)
            elif self.mode == LOOP and not self.loop.append(v.x,v.y):
                self.active = False
            return False
        if not self.active or p.id != self.pointer or stylus != self.stylus:
            return False
        if cancel or not p.valid():
            return self.cancel_drag(book)
        self.active = not end
        if self.rounding:
            var g = self.rounding.value().sites[self.grip].grip
            var size = g.adjust(self.old_size,v.x-self.start.x,v.y-self.start.y)
            if size == self.rounding.value().size:
                return False
            self.rounding.value().size = size
            self.update_corners(book)
            return True
        if self.turning:
            self.turning.value().pivot = v
            self.update_turn(book)
            return True
        if self.pulling:
            var dx = v.x-self.start.x
            var dy = v.y-self.start.y
            self.dragged = self.dragged or (dx*dx+dy*dy)*scale*scale >= 9
            if self.dragged:
                try:
                    self.pulling.value().preview(self.edit,dx,dy)
                    if end:
                        self.pulling.value().finish(self.edit,book,self.slot)
                except:
                    self.active = False
                    self.message = "Cannot stretch these handles"
            if not self.active:
                self.pulling = None
            return True
        var dx = v.x-self.start.x
        var dy = v.y-self.start.y
        self.dragged = self.dragged or (dx*dx+dy*dy)*scale*scale >= 9
        if self.mode == MOVE or self.mode == SCULPT:
            if stylus and measured and not end:
                self.pressure = min(Float64(1),max(Float64(0),p.pressure))
            ref source = book.curves[Int(book.marks[self.slot].curve)]
            try:
                if self.dragged:
                    self.edit.translate(source,dx,dy,self.mode == SCULPT,self.pressure)
                if end:
                    self.edit.finish(book,self.slot,not self.dragged)
            except:
                self.active = False
                self.rollback(book)
                self.message = "Cannot collapse or overstretch path"
            return True
        if self.mode == LOOP:
            var a = self.loop.vertex(self.loop.count()-1)
            if end or ((a.x-v.x)**2+(a.y-v.y)**2)*scale*scale >= 9:
                if not self.loop.append(v.x,v.y):
                    self.active = False
                    self.message = "Lasso too long · Try a shorter loop"
                    return False
        self.last = v
        if end:
            if not self.dragged:
                self.edit.toggle(v.x,v.y,14/scale)
            elif self.mode == LOOP and not self.loop.valid():
                self.message = "Draw around the points"
            else:
                self.edit.region(self.start.x,self.start.y,v.x,v.y,self.loop,self.mode == LOOP,self.add)
        return False

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        if self.rounding:
            pc.overlay(self.rounding.value(),x,y,scale)
            return
        if self.section == HANDLES and not self.turning:
            _ = guides[True](self.edit,Float64(scale),Float64(x),Float64(y))
        var selected = 0
        var other = 0
        var step = max(1,(self.edit.count+255)//256)
        var skip = max(1,(self.edit.path.count()-self.edit.count+255)//256)
        for pass_index in range(2):
            for i in range(self.edit.path.count()):
                var on = self.edit.chosen[i]
                if on != Bool(pass_index):
                    continue
                if on:
                    selected += 1
                    if (selected-1)%step:
                        continue
                else:
                    other += 1
                    if (other-1)%skip:
                        continue
                var k = self.edit.path._knots[i]
                var px = x+scale*Float32(k.x)
                var py = y+scale*Float32(k.y)
                if on:
                    h.rect(px-7,py-7,14,14,4,WHITE)
                    h.rect(px-5,py-5,10,10,3,GUIDE)
                else:
                    h.rect(px-4,py-4,8,8,2,GUIDE)
                    h.rect(px-2,py-2,4,4,1,WHITE)
        if self.turning:
            turn.overlay(self.turning.value(),x,y,scale)
            return
        if not self.active or self.mode == MOVE or self.pulling:
            return
        if self.mode == SCULPT:
            var focus = self.edit.path._knots[self.grip]
            var cx = x+scale*Float32(focus.x)
            var cy = y+scale*Float32(focus.y)
            h.rect(cx-10,cy-10,20,20,10,WHITE)
            h.rect(cx-8,cy-8,16,16,8,GUIDE)
            h.rect(cx-4,cy-4,8,8,4,WHITE)
            return
        var a = x+scale*Float32(self.start.x)
        var b = y+scale*Float32(self.start.y)
        var c = x+scale*Float32(self.last.x)
        var d = y+scale*Float32(self.last.y)
        if self.mode == BOX:
            h.rect(min(a,c),min(b,d),abs(c-a),abs(d-b),0,0x7744E62B)
            h.line(a,b,c,b,2,GUIDE)
            h.line(c,b,c,d,2,GUIDE)
            h.line(c,d,a,d,2,GUIDE)
            h.line(a,d,a,b,2,GUIDE)
        elif self.loop.count() >= 2:
            for i in range(self.loop.count()):
                var p = self.loop.vertex(i)
                var q = self.loop.vertex((i+1)%self.loop.count())
                h.line(x+scale*Float32(p.x),y+scale*Float32(p.y),
                       x+scale*Float32(q.x),y+scale*Float32(q.y),2,GUIDE)

    def controls(self, x: Float32, bottom: Float32, width: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        if self.rounding:
            pc.controls(self.rounding.value(),x,bottom,width,chrome,panel,paper,accent,self.active)
            return
        if self.turning:
            turn.controls(self.turning.value(),x,bottom,width,chrome,panel,paper,accent,self.active)
            return
        h.rect(x-8,bottom-54,width+16,114,12,chrome)
        # Fit seven 44-point targets even at 320 wide, borrowing at
        # most five points from each side of the panel's eight-point inset.
        var extra = min(Float32(5),max(Float32(0),(314-width)/2))
        var gap = Float32(1 if width < 332 else 4)
        var step = (width+2*extra+gap)/7
        for i in range(14):
            var upper = i < 7
            var column = i%7
            var id = control(column,upper,self.section)
            var enabled = not self.active or id == CANCEL
            if MEAN_X <= id <= BOTH or LEFT <= id <= SPACE_Y or inserts_point(id) or id == LINE or id == CURVE:
                enabled = enabled and self.edit.count >= 2
            if id == SPACE_X or id == SPACE_Y:
                enabled = enabled and self.edit.count >= 3
            if (id == MOVE or id == SCULPT or id == turn.SHOW or id == pc.SHOW
                    or CORNER <= id <= SYMMETRIC or id == AUTO):
                enabled = enabled and self.edit.count > 0
            if GROW <= id <= INVERT_ALL:
                enabled = enabled and self.edit.can_step(PointSelection(id-GROW))
            if id == FEWER or id == MORE:
                enabled = enabled and (self.parts > 2 if id == FEWER else self.parts < MAX_EDGE_PARTS)
            if id == APPLY:
                enabled = enabled and self.edit.changed > 0 and writable
            var chosen = (self.mode == id or (id == ADD and self.add and self.mode != MOVE and self.mode != SCULPT)
                          or (id == ALIGN and self.section != SHOW) or id == self.section
                          or (id == NEW_ONLY and self.new_only))
            var caption = label(id,step < 90,self.parts)
            if id == SCOPE:
                chosen = self.scope != HandleScope.SINGLE
                caption = "Single"
                if chosen:
                    caption = "Side" if self.scope == HandleScope.SIDE else "Both"
            var lit = chosen or id == APPLY
            h.button(Int32(id),x-extra+Float32(column)*step,bottom+8-Float32(54 if upper else 0),step-gap,44,
                     caption^,"",h.STYLE_TOOL,accent if lit else panel,chrome if lit else paper,
                     14)
            h.control_state(Int32(id),enabled,chosen)
