"""Save a selection as a local preset. Only Place edits the drawing."""
from pattern_fill import PatternFill
import art_brush
from moxi_vector.ribbon import automatic_tiles, Ends, TileFit
from along import MAX_COPIES, MAX_MARKS
from moxi import tool_icons as icons
from moxi import app_host as h
from moxi import host_preferences as prefs
from moxi_vector.studio import Studio
from moxi_vector.visibility import InkBounds
from spray import Spray
from stamps import capture, Stamp, OBJECTS

comptime SHOW = 473
comptime FIRST = 474
comptime SAVE = FIRST+prefs.PRESETS
comptime REMOVE = SAVE+1
comptime ORIGINAL = REMOVE+1
comptime CENTER = ORIGINAL+1
comptime SIZE = CENTER+1
comptime ANGLE = SIZE+1
comptime DONE = ANGLE+1
comptime PLACE = DONE+1
comptime CONFIRM = PLACE+1
comptime BACK = CONFIRM+1
comptime QUARTER = BACK+1
comptime TRAIL = 502
comptime SPACING = TRAIL+1
comptime SCATTER = TRAIL+2
comptime FOLLOW = TRAIL+3
comptime SHUFFLE = TRAIL+4
comptime RESET = TRAIL+5
comptime SINGLE = TRAIL+6
comptime VARY = SINGLE+1
comptime PRESSURE = SINGLE+2
comptime SHRINK = SINGLE+3
comptime SPIN = SINGLE+4
comptime ART = 534
comptime REVERSE = ART+1
comptime FLIP = ART+2
comptime ENDS = ART+3
comptime LEFT_END = ART+4
comptime RIGHT_END = ART+5
comptime STRETCH = ART+6
comptime USE_PATH = 544
comptime REPLACE_GUIDE = 545
comptime PATTERN = 546
comptime ONCE = PATTERN+1
comptime FIT = PATTERN+2
comptime SPACE = PATTERN+3
comptime FEWER = PATTERN+4
comptime MORE = PATTERN+5
comptime AUTO = PATTERN+6
comptime FILL = 553
comptime GRID = FILL+1
comptime BRICK = FILL+2
comptime GAP = FILL+3
comptime PANEL = 200


@fieldwise_init
struct Pending(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime REPLACE = Self(1)
    comptime CLEAR = Self(2)


struct StampPanel(Movable):
    var title: String
    var slot: Int
    var readable: Bool
    var pending: Pending
    var data: List[UInt8]
    var item: Optional[Stamp]
    var batch: Studio
    var bounds: InkBounds
    var center_x: Float64
    var center_y: Float64
    var x: Float64
    var y: Float64
    var scale: Int
    var varying: Bool
    var fill: Optional[PatternFill]
    var trail: Optional[Spray]
    var angle: Int
    var art: Bool
    var reverse: Bool
    var flip: Bool
    var zoom: Float64
    var ends: Ends
    var from_path: Bool
    var replacing: Bool
    var pattern: Bool
    var fit: TileFit
    var copies: Int
    var estimated: Int
    var guides: Bool

    def __init__(out self, slot: Int, x: Float64, y: Float64, zoom: Float64):
        self.fill = None
        self.estimated = 1
        self.title = String()
        self.slot = slot
        self.readable = False
        self.pending = Pending.NONE
        self.data = List[UInt8]()
        self.item = None
        self.batch = Studio()
        self.bounds = InkBounds.empty()
        self.center_x = x
        self.center_y = y
        self.x = x
        self.y = y
        self.scale = 100
        self.angle = 0
        self.varying = False
        self.trail = None
        self.art = False
        self.reverse = False
        self.flip = False
        self.zoom = zoom
        self.ends = Ends(0,0)
        self.from_path = False
        self.replacing = False
        self.guides = False
        self.pattern = False
        self.fit = TileFit.SINGLE
        self.copies = 0
        self.open(slot)

    def open(mut self, slot: Int):
        self.slot = slot
        self.pending = Pending.NONE
        self.item = None
        self.batch = Studio()
        self.data = List[UInt8]()
        self.readable = False
        self.x = self.center_x
        self.y = self.center_y
        self.scale = 100
        self.angle = 0
        try:
            self.data = prefs.read_preset(slot)
            self.readable = True
            if not len(self.data):
                self.title = String("Stamp ",slot+1," · Empty")
                return
            self.item = Stamp(self.data)
            self.preview()
        except:
            self.title = "Cannot read stamp"

    def ready(self) -> Bool:
        return (self.pending == Pending.NONE and len(self.batch.marks) > 0 and
                (not self.trail or not (self.trail.value().active or self.trail.value().dirty)))

    def refresh(mut self):
        if self.trail and self.trail.value().dirty:
            self.preview()

    def spray_preview(mut self):
        ref trail = self.trail.value()
        trail.dirty = False
        if trail.failed:
            self.title = "Draw a shorter trail"
        elif self.art:
            if trail.active or len(trail.guide._samples) < 2:
                self.title = "Art brush · Draw a trail"
            else:
                try:
                    var width = Float64(self.scale)/100
                    self.batch = art_brush.stage(self.item.value(),trail,width,
                                                 self.zoom,self.reverse,self.flip,self.ends,self.fit,self.copies)
                    if self.fit == TileFit.SINGLE:
                        self.title = "Art brush · Ready"
                    else:
                        var n = self.tile_count()
                        self.title = String("Pattern · ",n," tiles" if n != 1 else " tile")
                except err:
                    self.title = String(err)
                    if self.fit != TileFit.SINGLE and not self.copies:
                        try:
                            var box = art_brush.art_bounds(self.item.value())
                            var span = (box.x1-box.x0)*Float64(self.scale)/100
                            self.estimated = automatic_tiles(self.fit,trail.guide.length,span,self.tile_limit())
                        except:
                            pass
        elif not len(trail.guide._samples):
            self.title = "Spray · Draw a trail"
        else:
            try:
                ref stamp = self.item.value()
                self.batch = trail.stage(stamp,Float64(self.scale)/100,Float64(self.angle))
                var n = len(self.batch.marks)//len(stamp.slots)
                self.title = String("Spray · ",n," stamps" if n != 1 else " stamp")
            except:
                self.title = "Increase gap or shorten trail"

    def tile_limit(self) -> Int:
        return min(MAX_COPIES,MAX_MARKS//len(self.item.value().slots))

    def tile_count(self) -> Int:
        if self.copies:
            return self.copies
        return max(self.estimated,len(self.batch.marks)//len(self.item.value().slots))

    def preview(mut self):
        self.estimated = 1
        self.batch = Studio()
        if self.fill:
            try:
                ref stamp = self.item.value()
                self.batch = self.fill.value().stage(stamp,self.x,self.y,Float64(self.scale)/100,Float64(self.angle))
                var n = len(self.batch.marks)//len(stamp.slots)
                self.title = String("Pattern fill · ",n," tiles" if n != 1 else " tile")
            except err:
                self.title = String(err)
        elif self.trail:
            self.spray_preview()
        elif self.item:
            try:
                self.batch = self.item.value().place(self.x,self.y,Float64(self.scale)/100,Float64(self.angle))
                self.bounds = InkBounds.empty()
                for i in range(len(self.batch.marks)):
                    self.bounds = self.bounds.union(self.batch.bounds(i))
                self.title = String("Stamp ",self.slot+1," · Tap to position")
            except:
                self.title = "Try a smaller stamp"

    def position(mut self, x: Float64, y: Float64):
        if self.item and self.pending == Pending.NONE:
            self.x = x
            self.y = y
            self.preview()

    def store(mut self, book: Studio, slots: List[Int], clear: Bool):
        self.pending = Pending.NONE
        var replacement = List[UInt8]()
        if not clear:
            try:
                replacement = capture(book,slots)
            except:
                self.title = "Select simpler artwork"
                return
        try:
            if prefs.read_preset(self.slot) != self.data:
                self.open(self.slot)
                self.title = "Stamp changed · Check again"
                return
            prefs.write_preset(self.slot,replacement)
        except:
            self.title = "Cannot save stamps"
            return
        self.open(self.slot)
        if self.readable and self.data == replacement:
            if clear:
                self.title = "Stamp cleared"
            elif self.item:
                self.title = String("Saved stamp ",self.slot+1)

    def center_fill(mut self):
        var box = self.fill.value().box
        self.x = (box.x0+box.x1)/2
        self.y = (box.y0+box.y1)/2

    def rotate(mut self, id: Int, x: Float32):
        if id == QUARTER:
            self.angle += 90
            if self.angle > 180:
                self.angle -= 360
        elif id == ANGLE and x >= 0 and x <= 1:
            self.angle = Int(x*360+0.5)-180
            if abs(self.angle) <= 3:
                self.angle = 0

    def adjust(mut self, id: Int, x: Float32, book: Studio, slots: List[Int]):
        if self.pending != Pending.NONE:
            if id == CONFIRM:
                var clear = self.pending == Pending.CLEAR
                self.store(book,slots,clear)
            elif id == BACK:
                self.pending = Pending.NONE
                self.title = String("Stamp ",self.slot+1)
            return
        if self.fill:
            if id == SINGLE:
                self.fill = None
            elif id == GRID or id == BRICK:
                self.fill.value().brick = id == BRICK
            elif id == GAP and x >= 0 and x <= 1:
                self.fill.value().gap = Int(x*200+0.5)
            elif id == CENTER:
                self.center_fill()
            elif id == SIZE and x >= 0 and x <= 1:
                self.resize(x)
            elif id == ANGLE or id == QUARTER:
                self.rotate(id,x)
            else:
                return
            self.preview()
            return
        if self.trail:
            ref t = self.trail.value()
            if t.active:
                return
            if id == SINGLE:
                self.trail = None
                self.from_path = False
                self.replacing = False
            elif id == REPLACE_GUIDE and self.from_path:
                self.replacing = not self.replacing
                return
            elif id == PATTERN and self.art:
                self.pattern = not self.pattern
                if not self.pattern or self.fit != TileFit.SINGLE:
                    return
                self.fit = TileFit.STRETCH
            elif ONCE <= id <= AUTO and self.art and self.pattern:
                if id == ONCE:
                    self.fit = TileFit.SINGLE
                    self.copies = 0
                elif id == FIT or id == SPACE:
                    self.fit = TileFit.STRETCH if id == FIT else TileFit.SPACE
                elif self.fit == TileFit.SINGLE:
                    return
                elif id == AUTO:
                    self.copies = 0
                else:
                    var change = -1 if id == FEWER else 1
                    self.copies = min(self.tile_limit(),max(1,self.tile_count()+change))
            elif id == ENDS and self.art:
                self.guides = not self.guides
                return
            elif id == LEFT_END and self.art and x >= 0 and x <= 1:
                self.ends.left = Int(x*45+0.5)
            elif id == RIGHT_END and self.art and x >= 0 and x <= 1:
                self.ends.right = Int(x*45+0.5)
            elif id == STRETCH and self.art:
                self.ends = Ends(0,0)
            elif id == REVERSE and self.art:
                self.reverse = not self.reverse
            elif id == FLIP and self.art:
                self.flip = not self.flip
            elif id == USE_PATH and len(slots) == 1:
                try:
                    t.use_path(book,slots[0])
                    self.from_path = True
                except err:
                    self.title = String(err)
                    return
            elif id == RESET:
                t.clear()
                self.from_path = False
                self.replacing = False
            elif id == VARY:
                self.varying = not self.varying
                return
            elif id == PRESSURE:
                t.pressure = not t.pressure
            elif id == SPIN and x >= 0 and x <= 1:
                t.spin = Int(x*180+0.5)
            elif id == SHRINK and x >= 0 and x <= 1:
                t.shrink = Int(x*75+0.5)
            elif id == FOLLOW:
                t.follow = not t.follow
            elif id == SHUFFLE:
                t.seed += 71
            elif id == SPACING and x >= 0 and x <= 1:
                t.spacing = 25+Int(x*275+0.5)
                if abs(t.spacing-100) <= 3:
                    t.spacing = 100
            elif id == SCATTER and x >= 0 and x <= 1:
                t.scatter = Int(x*200+0.5)
            elif id == SIZE and x >= 0 and x <= 1:
                self.resize(x)
            else:
                return
            self.preview()
            return
        if FIRST <= id < SAVE:
            self.open(id-FIRST)
        elif id == SAVE and self.readable and 0 < len(slots) <= OBJECTS:
            if len(self.data):
                self.pending = Pending.REPLACE
                self.title = String("Replace stamp ",self.slot+1,"?")
            else:
                self.store(book,slots,False)
        elif id == REMOVE and self.readable and len(self.data):
            self.pending = Pending.CLEAR
            self.title = String("Clear stamp ",self.slot+1,"?")
        elif self.item:
            if id == FILL and len(slots) == 1:
                try:
                    self.fill = PatternFill(book,slots[0],self.item.value())
                    self.center_fill()
                except:
                    self.title = "Select one unclipped closed path"
                    return
            elif id == TRAIL or id == ART:
                if id == ART:
                    try:
                        _ = art_brush.art_bounds(self.item.value())
                    except err:
                        self.title = String(err)
                        return
                self.art = id == ART
                self.guides = False
                self.pattern = False
                self.varying = False
                self.trail = Spray()
            elif id == ORIGINAL:
                self.x = self.item.value().cx
                self.y = self.item.value().cy
                self.scale = 100
                self.angle = 0
            elif id == CENTER:
                self.x = self.center_x
                self.y = self.center_y
            elif id == SIZE and x >= 0 and x <= 1:
                self.resize(x)
            elif id == ANGLE or id == QUARTER:
                self.rotate(id,x)
            else:
                return
            self.preview()

    def resize(mut self, x: Float32):
        self.scale = 25+Int(x*175+0.5)
        if abs(self.scale-100) <= 3:
            self.scale = 100

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        if self.art and self.trail and self.trail.value().active:
            ref points = self.trail.value().guide._samples
            var step = max(1,(len(points)+255)//256)
            for i in range(0,len(points)-1,step):
                var a = points[i]
                var b = points[min(i+step,len(points)-1)]
                h.line(x+scale*Float32(a.x),y+scale*Float32(a.y),
                       x+scale*Float32(b.x),y+scale*Float32(b.y),2.5,0x225DD8FF)
        if self.trail or self.fill or not len(self.batch.marks):
            return
        var b = self.bounds
        var left = x+scale*Float32(b.x0)-4
        var top = y+scale*Float32(b.y0)-4
        var w = scale*Float32(b.x1-b.x0)+8
        var height = scale*Float32(b.y1-b.y0)+8
        var cx = x+scale*Float32(self.x)
        var cy = y+scale*Float32(self.y)
        for i in range(2):
            var color = UInt32(0xFFFFFFEE if i == 0 else 0x225DD8FF)
            var weight = Float32(3.0 if i == 0 else 1.25)
            h.stroke_rounded_rect(left,top,w,height,4,weight,color)
            h.line(cx-6,cy,cx+6,cy,weight,color)
            h.line(cx,cy-6,cx,cy+6,weight,color)

    def controls(self, left: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, count: Int, writable: Bool):
        var y = bottom-PANEL
        var step = (rail+4)/4
        h.rect(left-8,y-6,rail+16,PANEL+64,12,chrome)
        if self.fill:
            ref fill = self.fill.value()
            for i in range(2):
                var on = fill.brick == Bool(i)
                h.button(Int32(GRID+i),left+Float32(i)*2*step,y,2*step-4,44,
                         "Brick rows" if i else "Grid","",h.STYLE_TOOL,accent if on else panel,chrome if on else paper,14)
                h.control_state(Int32(GRID+i),True,on)
            y += 50
            h.text(5,left,y,96,44,String("Size ",self.scale,"%"),14,color=paper)
            h.slider(SIZE,left+96,y,rail-96,44,"Tile size",Float32(self.scale-25)/175,accent,panel)
            h.text(6,left,y+50,96,44,String("Gap ",fill.gap,"%"),14,color=paper)
            h.slider(GAP,left+96,y+50,rail-96,44,"Tile gap",Float32(fill.gap)/200,accent,panel)
            h.text(7,left,y+100,96,44,String("Turn ",self.angle,"°"),14,color=paper)
            h.slider(ANGLE,left+96,y+100,rail-144,44,"Tile angle",Float32(self.angle+180)/360,accent,panel)
            h.button(QUARTER,left+rail-44,y+100,44,44,"Rotate pattern 90°",icons.ROTATE_RIGHT,h.STYLE_TOOL,panel,paper,14)
            y = bottom+8
            h.button(DONE,left,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
            h.button(SINGLE,left+step,y,step-4,44,"Single","",h.STYLE_TOOL,panel,paper,14)
            h.button(CENTER,left+step*2,y,step-4,44,"Center","",h.STYLE_TOOL,panel,paper,14)
            h.button(PLACE,left+3*step,y,step-4,44,"Place","",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(PLACE,writable and self.ready(),False)
            return
        if self.trail:
            ref t = self.trail.value()
            if self.art and self.pattern:
                var col = (rail+4)/3
                var on = self.fit != TileFit.SINGLE
                var count_now = self.tile_count()
                for i in range(3):
                    var chosen = self.fit.value == i
                    var name = String("Once" if not i else ("Stretch" if i == 1 else "Space"))
                    h.button(Int32(ONCE+i),left+col*Float32(i),y,col-4,44,name,"",h.STYLE_TOOL,
                             accent if chosen else panel,chrome if chosen else paper,14)
                    h.control_state(Int32(ONCE+i),not t.active,chosen)
                h.button(FEWER,left,y+50,col-4,44,"Fewer tiles","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(FEWER,not t.active and on and count_now > 1,False)
                var known = self.copies or len(self.batch.marks)
                var label = String(count_now) if known or not on else String("Auto")
                h.text(5,left+col,y+50,col-4,44,label,16,color=paper,align=h.ALIGN_CENTER)
                h.button(MORE,left+2*col,y+50,col-4,44,"More tiles","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(MORE,not t.active and on and count_now < self.tile_limit(),False)
                var auto = on and not self.copies
                h.button(AUTO,left,y+100,rail,44,"Automatic count","",h.STYLE_TOOL,
                         accent if auto else panel,chrome if auto else paper,14)
                h.control_state(AUTO,not t.active and on,auto)
                h.button(PATTERN,left,y+150,rail,44,"Width and direction","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(PATTERN,not t.active,False)
            elif self.art and self.guides:
                h.text(5,left,y,104,44,String("Left ",self.ends.left,"%"),14,color=paper)
                h.slider(LEFT_END,left+104,y,rail-104,44,"Protect left end",Float32(self.ends.left)/45,accent,panel)
                h.text(6,left,y+50,104,44,String("Right ",self.ends.right,"%"),14,color=paper)
                h.slider(RIGHT_END,left+104,y+50,rail-104,44,"Protect right end",Float32(self.ends.right)/45,accent,panel)
                h.button(STRETCH,left,y+100,rail,44,"Stretch entire stamp","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(STRETCH,not t.active and (self.ends.left > 0 or self.ends.right > 0),False)
                h.button(ENDS,left,y+150,rail,44,"Width and direction","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(ENDS,not t.active,False)
            elif self.art:
                h.text(5,left,y,104,44,String("Width ",self.scale,"%"),14,color=paper)
                h.slider(SIZE,left+104,y,rail-104,44,"Art brush width",Float32(self.scale-25)/175,accent,panel)
                h.button(PRESSURE,left,y+50,rail,44,"Pen pressure varies width","",h.STYLE_TOOL,
                         accent if t.pressure else panel,chrome if t.pressure else paper,14)
                h.control_state(PRESSURE,not t.active,t.pressure)
                var half = (rail+4)/2
                h.button(REVERSE,left,y+100,half-4,44,"Reverse","",h.STYLE_TOOL,
                         accent if self.reverse else panel,chrome if self.reverse else paper,14)
                h.control_state(REVERSE,not t.active,self.reverse)
                h.button(FLIP,left+half,y+100,half-4,44,"Flip","",h.STYLE_TOOL,
                         accent if self.flip else panel,chrome if self.flip else paper,14)
                h.control_state(FLIP,not t.active,self.flip)
                var protected = self.ends.left > 0 or self.ends.right > 0
                h.button(ENDS,left,y+150,2*step-4,44,"Protect ends","",h.STYLE_TOOL,
                         accent if protected else panel,chrome if protected else paper,14)
                h.control_state(ENDS,not t.active,protected)
                var repeated = self.fit != TileFit.SINGLE
                h.button(PATTERN,left+2*step,y+150,2*step-4,44,"Pattern","",h.STYLE_TOOL,
                         accent if repeated else panel,chrome if repeated else paper,14)
                h.control_state(PATTERN,not t.active,repeated)
            elif self.varying:
                h.text(5,left,y,104,44,String("Spin ±",t.spin,"°"),14,color=paper)
                h.slider(SPIN,left+104,y,rail-104,44,"Random rotation",Float32(t.spin)/180,accent,panel)
                h.text(6,left,y+50,104,44,String("Shrink ",t.shrink,"%"),14,color=paper)
                h.slider(SHRINK,left+104,y+50,rail-104,44,"Random shrink",Float32(t.shrink)/75,accent,panel)
                h.button(PRESSURE,left,y+100,rail,44,"Pen pressure sizes stamps","",h.STYLE_TOOL,
                         accent if t.pressure else panel,chrome if t.pressure else paper,14)
                h.control_state(PRESSURE,not t.active,t.pressure)
            else:
                h.text(5,left,y,104,44,String("Size ",self.scale,"%"),14,color=paper)
                h.slider(SIZE,left+104,y,rail-104,44,"Stamp size",Float32(self.scale-25)/175,accent,panel)
                h.text(6,left,y+50,104,44,String("Gap ",t.spacing,"%"),14,color=paper)
                h.slider(SPACING,left+104,y+50,rail-104,44,"Stamp spacing",Float32(t.spacing-25)/275,accent,panel)
                h.text(7,left,y+100,104,44,String("Scatter ",t.scatter,"%"),14,color=paper)
                h.slider(SCATTER,left+104,y+100,rail-104,44,"Stamp scatter",Float32(t.scatter)/200,accent,panel)
            if not self.art:
                y += 150
                var col = (rail+4)/3
                h.button(FOLLOW,left,y,col-4,44,"Follow trail","",h.STYLE_TOOL,
                         accent if t.follow else panel,chrome if t.follow else paper,14)
                h.control_state(FOLLOW,not t.active,t.follow)
                h.button(SHUFFLE,left+col,y,col-4,44,"Shuffle","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(SHUFFLE,not t.active and (t.scatter > 0 or t.spin > 0 or t.shrink > 0),False)
                h.button(VARY,left+2*col,y,col-4,44,"Spacing" if self.varying else "Vary","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(VARY,not t.active,False)
            y = bottom+8
            h.button(DONE,left,y,step-4,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
            if self.from_path:
                h.button(REPLACE_GUIDE,left+step,y,step-4,44,"Replace","",h.STYLE_TOOL,
                         accent if self.replacing else panel,chrome if self.replacing else paper,14)
                h.control_state(REPLACE_GUIDE,True,self.replacing)
            else:
                h.button(SINGLE,left+step,y,step-4,44,"Single","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(SINGLE,not t.active,False)
            if count == 1 and not len(t.guide._samples) and not t.failed:
                h.button(USE_PATH,left+2*step,y,step-4,44,"Use path","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(USE_PATH,not t.active,False)
            else:
                h.button(RESET,left+2*step,y,step-4,44,"Clear","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(RESET,not t.active and (t.failed or len(t.guide._samples) > 0),False)
            h.button(PLACE,left+3*step,y,step-4,44,"Place","",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(PLACE,writable and self.ready(),False)
            return
        for i in range(prefs.PRESETS):
            var on = i == self.slot
            var label = String("Stamp ",i+1)
            h.button(Int32(FIRST+i),left+Float32(i)*step,y,step-4,44,label,"",h.STYLE_TOOL,
                     accent if on else panel,chrome if on else paper,14)
            h.control_state(Int32(FIRST+i),self.pending == Pending.NONE,on)
        y += 50
        var ready = Bool(self.item)
        if self.pending != Pending.NONE:
            h.text(5,left,y,rail,44,"This changes the local preset.",14,color=paper,align=h.ALIGN_CENTER)
            h.text(6,left,y+46,rail,44,"Placed copies stay in the drawing.",14,color=paper,align=h.ALIGN_CENTER)
            h.button(BACK,left,bottom+8,step*2-4,44,"Keep stamp","",h.STYLE_TOOL,panel,paper,14)
            h.button(CONFIRM,left+step*2,bottom+8,step*2-4,44,
                     "Replace stamp" if self.pending == Pending.REPLACE else "Clear stamp","",h.STYLE_TOOL,accent,chrome,14)
            return
        var label = String("Replace with selection" if len(self.data) and step >= 100 else "Save selection")
        h.button(SAVE,left,y,step*2-4,44,label,"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(SAVE,self.readable and 0 < count <= OBJECTS,False)
        h.button(REMOVE,left+step*2,y,step-4,44,"Clear slot","",h.STYLE_TOOL,panel,paper,14)
        h.button(TRAIL,left+step*3,y,step-4,44,"Spray","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(TRAIL,ready,False)
        h.control_state(REMOVE,self.readable and len(self.data) > 0,False)
        y += 50
        if ready:
            h.text(5,left,y,96,44,String("Size ",self.scale,"%"),14,color=paper)
            h.slider(SIZE,left+96,y,rail-188,44,"Stamp size",Float32(self.scale-25)/175,accent,panel)
            h.button(ART,left+rail-88,y,88,44,"Art brush","",h.STYLE_TOOL,panel,paper,14)
            h.text(6,left,y+50,96,44,String("Turn ",self.angle,"°"),14,color=paper)
            h.slider(ANGLE,left+96,y+50,rail-236,44,"Stamp angle",Float32(self.angle+180)/360,accent,panel)
            h.button(QUARTER,left+rail-136,y+50,44,44,"Rotate stamp 90°",icons.ROTATE_RIGHT,h.STYLE_TOOL,panel,paper,14)
            h.button(FILL,left+rail-88,y+50,88,44,"Pattern fill","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(FILL,count == 1,False)
        else:
            h.text(5,left,y,rail,44,"Save a selection to use it in any drawing.",14,color=paper,align=h.ALIGN_CENTER)
            h.text(6,left,y+46,rail,44,"Stored locally. Keep your original.",14,color=paper,align=h.ALIGN_CENTER)
        y = bottom+8
        h.button(DONE,left,y,step-4,44,"Done","",h.STYLE_TOOL,panel,paper,14)
        h.button(CENTER,left+step,y,step-4,44,"Center","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CENTER,ready,False)
        h.button(ORIGINAL,left+2*step,y,step-4,44,"In place","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(ORIGINAL,ready,False)
        h.button(PLACE,left+3*step,y,step-4,44,"Place","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(PLACE,writable and len(self.batch.marks) > 0,False)
