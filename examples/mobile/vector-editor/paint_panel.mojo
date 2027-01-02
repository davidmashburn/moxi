"""Preview one Pen object's paint in place with no writes during a scrub."""
from moxi import app_host as h
import sample_panel as sample_ui
from moxi import tool_icons as icons
from moxi_vector.appearance import borrow_paint
from moxi_vector.studio import Studio, PathPaint, RGB_MASK
from moxi_vector.gradient import Gradient, MAX_INTERIOR, STOP_GAP
from moxi_vector.bezier import bezier_fill_valid

comptime SHOW = 254
comptime FILL = 255
comptime STROKE = 256
comptime COLOR = 257
comptime WEIGHT = 258
comptime LIGHTER = 259
comptime HEAVIER = 260
comptime ALPHA = 261
comptime CANCEL = 262
comptime APPLY = 263
comptime BOTH = 377
comptime SWAP = 378
comptime LINEAR = 379
comptime START = 380
comptime END = 381
comptime REVERSE = 382
comptime RADIAL = 394
comptime ADD_STOP = 430
comptime NEXT_STOP = 431
comptime REMOVE_STOP = 432
comptime STOP_POSITION = 433
comptime STOP_OPACITY = 558


@fieldwise_init
struct Grip(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime FIRST = Self(1)
    comptime SECOND = Self(2)
    comptime DRAW = Self(3)
    comptime AXIS = Self(4)
    comptime STOP = Self(5)
    comptime CROSS_STOP = Self(6)
    comptime INSERT = Self(7)


struct PaintPanel(ImplicitlyCopyable):
    var slot: Int
    var value: PathPaint
    var original: PathPaint
    var editing_border: Bool
    var alternate: UInt32
    var fillable: Bool
    var default_ramp: Gradient
    var default_disk: Gradient
    var interior: Int
    var last: Bool
    var grip: Grip
    var pointer: Int
    var stylus: Bool
    var before: Gradient
    var origin_x: Float64
    var origin_y: Float64
    var insert_at: Float64

    def __init__(out self, book: Studio, slot: Int):
        self.slot = slot
        self.value = book.path_paint(slot)
        self.editing_border = False
        self.alternate = 0x182438FF if (self.value.color >> 24) > 127 else 0xFFFFFFFF
        self.original = self.value
        ref path = book.curves[Int(book.marks[slot].curve)]
        self.fillable = path.closed and bezier_fill_valid(path)
        var box = book.curve_info[Int(book.marks[slot].curve)].bounds
        var mid = (box.y0+box.y1)*0.5
        self.default_ramp = Gradient(self.alternate,box.x0,mid,box.x1,mid)
        self.default_disk = Gradient(self.alternate,(box.x0+box.x1)*0.5,mid,box.x1,mid,True,0,box.y1-mid)
        self.interior = -1
        self.last = False
        self.grip = Grip.NONE
        self.pointer = 0
        self.stylus = False
        self.before = Gradient()
        self.origin_x = 0
        self.origin_y = 0
        self.insert_at = 0

    def editing_ramp(self) -> Bool:
        return self.value.filled and not self.editing_border and self.value.ramp.end != 0

    def stop_slot(self) -> Int:
        return self.value.ramp.stops.count()+1 if self.last else self.interior+1

    def gap(self) -> Int:
        var stops = self.value.ramp.stops
        var n = stops.count()
        # Split the interval after the current color, or before the last color.
        # If that interval is full, use the next available interval.
        var start = n if self.last else self.interior+1
        for j in range(n+1):
            var i = (start+j)%(n+1)
            if stops.at(i)-stops.at(i-1) >= 2*STOP_GAP:
                return i
        return -1

    def move_stop(mut self, offset: Float64):
        var i = self.interior
        ref s = self.value.ramp.stops
        if i >= 0 and i < s.count():
            s.offsets[i] = max(s.at(i-1)+STOP_GAP,min(s.at(i+1)-STOP_GAP,offset))

    def add_sample(mut self, t: Float64):
        try:
            var first = self.value.color
            self.interior = self.value.ramp.insert_sample(first,t)
            self.last = False
        except:
            return

    def axis_hit(self, dx: Float64, dy: Float64, scale: Float64) -> Float64:
        # Resolve overlapping hit bands on a skewed disk by screen distance.
        var r = self.before
        var best = -1.0
        var radius = 10.0 if self.stylus else 16.0
        var limit = radius*radius
        for axis in range(2 if r.radial else 1):
            var ux = r.sx if axis else r.u-r.x
            var uy = r.sy if axis else r.v-r.y
            var t = (dx*ux+dy*uy)/(ux*ux+uy*uy)
            var ex = dx-t*ux
            var ey = dy-t*uy
            var dist = (ex*ex+ey*ey)*scale*scale
            if t > 0 and t < 1 and dist < limit:
                best = t
                limit = dist
        return best

    def drag(mut self, id: Int, stylus: Bool, begin: Bool, end: Bool, cancel: Bool,
             x: Float64, y: Float64, scale: Float64) -> Bool:
        if not self.editing_ramp():
            return False
        if begin:
            if self.grip != Grip.NONE:
                if not stylus or self.stylus:
                    return False
                self.value.ramp = self.before
            self.pointer = id
            self.stylus = stylus
            self.before = self.value.ramp
            self.origin_x = x
            self.origin_y = y
            var dx = x-self.before.x
            var dy = y-self.before.y
            var du = x-self.before.u
            var dv = y-self.before.v
            var a = dx*dx+dy*dy
            var b = du*du+dv*dv
            self.grip = Grip.DRAW
            var nearest = min(a,b)
            var hit = -1
            var cross = False
            for i in range(self.before.stops.count()):
                var t = self.before.stops.offsets[i]
                var hx = dx-t*(self.before.u-self.before.x)
                var hy = dy-t*(self.before.v-self.before.y)
                var dist = hx*hx+hy*hy
                if dist < nearest:
                    hit = i
                    nearest = dist
                    cross = False
                if self.before.radial:
                    hx = dx-t*self.before.sx
                    hy = dy-t*self.before.sy
                    dist = hx*hx+hy*hy
                    if dist < nearest:
                        hit = i
                        nearest = dist
                        cross = True
            if self.before.radial:
                var rx = dx-self.before.sx
                var ry = dy-self.before.sy
                var c = rx*rx+ry*ry
                if c < nearest and c*scale*scale <= 22*22:
                    self.interior = -1
                    self.last = True
                    self.grip = Grip.AXIS
                    return True
            if hit >= 0 and nearest*scale*scale <= 22*22:
                self.last = False
                self.interior = hit
                self.grip = Grip.CROSS_STOP if cross else Grip.STOP
            elif min(a,b)*scale*scale <= 22*22:
                self.interior = -1
                self.last = b < a
                self.grip = Grip.SECOND if self.last else Grip.FIRST
            elif self.before.stops.count() < MAX_INTERIOR:
                self.insert_at = self.axis_hit(dx,dy,scale)
                if self.insert_at > 0:
                    self.grip = Grip.INSERT
            return True
        if self.grip == Grip.NONE or id != self.pointer or stylus != self.stylus:
            return False
        var r = self.before
        if self.grip == Grip.INSERT:
            # A tap samples at contact. Once the gesture becomes a draw,
            # returning to the starting point cannot accidentally add a stop.
            var mx = x-self.origin_x
            var my = y-self.origin_y
            if cancel or (mx*mx+my*my)*scale*scale <= 25:
                if end and not cancel:
                    self.add_sample(self.insert_at)
                if end or cancel:
                    self.grip = Grip.NONE
                return True
            self.grip = Grip.DRAW
        if self.grip == Grip.STOP or self.grip == Grip.CROSS_STOP:
            self.value.ramp = self.before
            if not cancel:
                var ux = r.sx if self.grip == Grip.CROSS_STOP else r.u-r.x
                var uy = r.sy if self.grip == Grip.CROSS_STOP else r.v-r.y
                self.move_stop(r.stops.offsets[self.interior]+((x-self.origin_x)*ux+(y-self.origin_y)*uy)/(ux*ux+uy*uy))
            if end or cancel:
                self.grip = Grip.NONE
            return True
        if self.grip == Grip.FIRST:
            r.x += x-self.origin_x
            r.y += y-self.origin_y
            if r.radial:
                r.u += x-self.origin_x
                r.v += y-self.origin_y
        elif self.grip == Grip.AXIS:
            r.sx += x-self.origin_x
            r.sy += y-self.origin_y
        elif self.grip == Grip.SECOND:
            r.u += x-self.origin_x
            r.v += y-self.origin_y
            if r.radial:
                # Apply the primary handle's rotation and scale to both axes.
                var ax = self.before.u-r.x
                var ay = self.before.v-r.y
                var norm = ax*ax+ay*ay
                var a = ((r.u-r.x)*ax+(r.v-r.y)*ay)/norm
                var b = ((r.v-r.y)*ax-(r.u-r.x)*ay)/norm
                r.sx = a*self.before.sx-b*self.before.sy
                r.sy = b*self.before.sx+a*self.before.sy
        else:
            r.x = self.origin_x
            r.y = self.origin_y
            r.u = x
            r.v = y
            if r.radial:
                r.sx = r.y-y
                r.sy = x-r.x
        var dx = r.u-r.x
        var dy = r.v-r.y
        var usable = (dx*dx+dy*dy)*scale*scale >= 4
        if r.radial:
            var area = dx*r.sy-dy*r.sx
            usable = area*area*scale*scale >= 4*max(dx*dx+dy*dy,r.sx*r.sx+r.sy*r.sy)
        self.value.ramp = (r if not cancel and r.valid() and usable
                           else self.before)
        if end or cancel:
            self.grip = Grip.NONE
        return True

    def overlay(self, x: Float32, y: Float32, scale: Float32):
        if not self.editing_ramp():
            return
        var r = self.value.ramp
        var a = x+Float32(r.x)*scale
        var b = y+Float32(r.y)*scale
        var c = x+Float32(r.u)*scale
        var d = y+Float32(r.v)*scale
        h.line(a,b,c,d,3,0x182438FF)
        h.line(a,b,c,d,1,0xFFFFFFFF)
        if r.radial:
            var e = a+Float32(r.sx)*scale
            var f = b+Float32(r.sy)*scale
            h.line(a,b,e,f,3,0x182438FF)
            h.line(a,b,e,f,1,0xFFFFFFFF)
            h.ellipse(e-10,f-10,20,20,0x182438FF)
            h.ellipse(e-8,f-8,16,16,0xFFFFFFFF)
            h.ellipse(e-5,f-5,10,10,r.end)
        for i in range(r.stops.count()):
            var t = Float32(r.stops.offsets[i])
            for axis in range(2 if r.radial else 1):
                var u = a+(Float32(r.sx)*scale if axis else c-a)*t
                var v = b+(Float32(r.sy)*scale if axis else d-b)*t
                h.rect(u-9,v-9,18,18,3,UInt32(0x3160FFFF if self.interior == i else 0x182438FF))
                h.rect(u-6,v-6,12,12,2,0xFFFFFFFF)
                h.rect(u-4,v-4,8,8,1,r.stops.colors[i])
        h.rect(a-11,b-11,22,22,3,UInt32(0x182438FF if self.last or self.interior >= 0 else 0x3160FFFF))
        h.rect(a-8,b-8,16,16,2,0xFFFFFFFF)
        h.rect(a-6,b-6,12,12,1,self.value.color | 255)
        h.ellipse(c-11,d-11,22,22,UInt32(0x3160FFFF if self.last else 0x182438FF))
        h.ellipse(c-8,d-8,16,16,0xFFFFFFFF)
        h.ellipse(c-6,d-6,12,12,r.end)

    def color(self) -> UInt32:
        if self.editing_ramp() and self.interior >= 0:
            return (self.value.ramp.stops.colors[self.interior] & RGB_MASK) | (self.value.color & 255)
        if self.editing_ramp() and self.last:
            return self.value.ramp.second(self.value.color)
        return self.value.outline if self.editing_border else self.value.color

    def sample_style(mut self, book: Studio, source: Int) raises:
        self.replace_style(borrow_paint(book,source,self.slot))

    def replace_style(mut self, replacement: PathPaint):
        self.value = replacement
        self.editing_border = False
        self.interior = -1
        self.last = False
        self.grip = Grip.NONE

    def set_color(mut self, color: UInt32):
        if self.editing_border:
            self.value.outline = color
        elif self.editing_ramp() and self.interior >= 0:
            self.value.ramp.stops.colors[self.interior] = color | 255
            self.value.color = (self.value.color & RGB_MASK) | (color & 255)
        elif self.editing_ramp() and self.last:
            self.value.ramp.end = color | 255
            self.value.color = (self.value.color & RGB_MASK) | (color & 255)
        else:
            self.value.color = color

    def title(self) -> String:
        if not self.fillable:
            return String("Stroke · Close to fill")
        if self.editing_ramp():
            if self.interior >= 0:
                return String("Stop ",self.interior+1," · ",Int(100*self.value.ramp.stops.offsets[self.interior]+0.5),"%")
            return String("End" if self.last else "Start"," · Drag gradient")
        var target = "Fill" if self.value.filled and not self.editing_border else "Stroke"
        return String(target," · ",(Int(self.color() & 255)*100+127)//255,"%")

    def can_both(self) -> Bool:
        return self.fillable and (self.value.filled or (self.value.color & 255) != 0)

    def can_swap(self) -> Bool:
        return self.value.outline != 0 and (self.value.color & 255) != 0

    def action(mut self, id: Int, x: Float32):
        if self.grip != Grip.NONE:
            return
        if (id == LINEAR or id == RADIAL) and self.fillable and self.value.filled and not self.editing_border:
            if self.value.ramp.end:
                if self.value.ramp.radial:
                    self.default_disk = self.value.ramp
                else:
                    self.default_ramp = self.value.ramp
                self.value.color = self.color()
                self.value.ramp = Gradient()
                self.interior = -1
                self.last = False
            else:
                var choice = self.default_disk if id == RADIAL else self.default_ramp
                if not choice.valid():
                    return
                self.value.ramp = choice
                if (self.value.color | 255) == self.value.ramp.end:
                    self.value.ramp.end = 0x182438FF if (self.value.color >> 24) > 127 else 0xFFFFFFFF
                self.last = True
        elif (id == START or id == END) and self.editing_ramp():
            self.interior = -1
            self.last = id == END
        elif id == ADD_STOP and self.editing_ramp():
            var i = self.gap()
            var s = self.value.ramp.stops
            if i >= 0 and s.count() < MAX_INTERIOR:
                var t = (s.at(i-1)+s.at(i))*0.5
                self.add_sample(t)
        elif id == NEXT_STOP and self.editing_ramp():
            var n = self.value.ramp.stops.count()
            if n:
                self.interior = (self.interior+1)%n
                self.last = False
        elif id == REMOVE_STOP and self.editing_ramp() and self.interior >= 0:
            self.value.ramp.stops.remove(self.interior)
            self.interior = min(self.interior,self.value.ramp.stops.count()-1)
        elif id == STOP_OPACITY and self.editing_ramp() and x >= 0 and x <= 1:
            self.value.ramp.stops.set_alpha(self.stop_slot(),UInt32(x*255+0.5))
        elif id == STOP_POSITION and self.editing_ramp() and x >= 0 and x <= 1:
            self.move_stop(Float64(x))
        elif id == REVERSE and self.editing_ramp():
            var start = self.value.color
            self.value.color = self.value.ramp.second(start)
            self.value.ramp.end = start | 255
            self.value.ramp.stops = self.value.ramp.stops.reversed()
            if self.interior >= 0:
                self.interior = self.value.ramp.stops.count()-1-self.interior
        elif id == BOTH and self.can_both():
            # Show the other paint on entry. On exit keep the active one.
            if self.value.outline:
                self.alternate = self.value.color if self.editing_border else self.value.outline
                if self.editing_border:
                    self.value.color = self.value.outline
                self.value.filled = not self.editing_border
                if not self.value.filled:
                    self.value.ramp = Gradient()
                    self.interior = -1
                    self.last = False
                self.value.outline = 0
                self.editing_border = False
            else:
                self.editing_border = self.value.filled
                if self.value.filled:
                    self.value.outline = self.alternate if (self.alternate & 255) else 0x182438FF
                else:
                    self.value.outline = self.value.color
                    self.value.color = self.alternate
                self.value.filled = True
        elif id == SWAP and self.can_swap():
            swap(self.value.color,self.value.outline)
        elif id == STROKE or (id == FILL and self.fillable):
            if self.value.outline:
                self.editing_border = id == STROKE
            else:
                self.value.filled = id == FILL
                if not self.value.filled:
                    self.value.ramp = Gradient()
                    self.interior = -1
                    self.last = False
        elif id == COLOR and x >= 0 and x <= 16777215:
            self.set_color((UInt32(x) << 8) | (self.color() & 255))
        elif id == ALPHA and x >= 0 and x <= 1:
            self.set_color((self.color() & RGB_MASK) | UInt32(1+Int(254*x+0.5)))
        elif not self.value.filled or self.editing_border:
            if id == LIGHTER and self.value.width > 0.25:
                self.value.width = max(0.25,self.value.width-0.25)
            elif id == HEAVIER and self.value.width < 1e6:
                self.value.width = min(1e6,self.value.width+0.25)
            elif id == WEIGHT and x >= 0 and x <= 1:
                self.value.width = Float64(1+Int(x*255+0.5))/4

    def controls(self, x: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32, writable: Bool):
        var y = bottom-98
        var side = min(rail/4,Float32(84))
        h.rect(x-8,y-6,rail+16,108,12,chrome)
        h.button(COLOR,x,y,44,44,"Path color","",h.STYLE_COLOR_WELL,self.color() | 255,paper,0)
        var step = (rail-96)/4
        var fill_target = self.value.filled and not self.editing_border
        for i in range(2):
            var filled = i == 0
            var selected = fill_target == filled
            var id = Int32(FILL if filled else STROKE)
            h.button(id,x+50+Float32(i)*step,y,step-4,44,"Fill" if filled else "Stroke","",
                     h.STYLE_TOOL,accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,not filled or self.fillable,selected)
        var both = Bool(self.value.outline)
        h.button(BOTH,x+50+2*step,y,step-4,44,"Both","",h.STYLE_TOOL,
                 accent if both else panel,chrome if both else paper,14)
        h.control_state(BOTH,self.can_both(),both)
        h.button(SWAP,x+50+3*step,y,step-4,44,"Swap","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(SWAP,self.can_swap(),False)
        var raw = Int(self.color() & 255)
        h.button(sample_ui.SHOW,x+rail-44,y,44,44,"Eyedropper",icons.SAMPLE_COLOR,h.STYLE_TOOL,panel,paper,14)
        y = bottom-46
        if fill_target:
            if self.editing_ramp():
                var row = bottom-148
                var n = self.value.ramp.stops.count()
                var selected_stop = self.interior >= 0
                var label = String("Stop ",self.interior+1) if selected_stop else String("Stops")
                var key = min(Float32(84),(rail-64)/3)
                var opacity = self.value.ramp.stops.alpha(self.stop_slot())
                h.rect(x-8,row-56,rail+16,65,12,chrome)
                h.text(5,x,row-50,132,44,String("Stop opacity ",(Int(opacity)*100+127)//255,"%"),
                       14,align=h.ALIGN_CENTER,color=paper)
                h.slider(STOP_OPACITY,x+140,row-50,rail-140,44,"Stop opacity",Float32(opacity)/255,accent,panel)
                h.rect(x-8,row-6,rail+16,54,12,chrome)
                h.button(ADD_STOP,x,row,key-4,44,"Add stop","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(ADD_STOP,n < MAX_INTERIOR and self.gap() >= 0,False)
                h.button(NEXT_STOP,x+key,row,key-4,44,label,"",h.STYLE_TOOL,
                         accent if selected_stop else panel,chrome if selected_stop else paper,14)
                h.control_state(NEXT_STOP,n > 0,selected_stop)
                h.slider(STOP_POSITION,x+2*key,row,rail-3*key-4,44,"Stop position",
                         Float32(self.value.ramp.stops.at(self.interior)),accent,panel)
                h.control_state(STOP_POSITION,selected_stop,False)
                h.button(REMOVE_STOP,x+rail-key,row,key,44,"Remove","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(REMOVE_STOP,selected_stop,False)
                var cell = (rail-12)/4
                h.button(LINEAR,x,y,cell,44,"Solid","",h.STYLE_TOOL,panel,paper,14)
                for i in range(2):
                    var chosen = self.interior < 0 and self.last == (i == 1)
                    var id = Int32(START if i == 0 else END)
                    h.button(id,x+(cell+4)*Float32(i+1),y,cell,44,"Start" if i == 0 else "End","",
                             h.STYLE_TOOL,accent if chosen else panel,chrome if chosen else paper,14)
                    h.control_state(id,True,chosen)
                h.button(REVERSE,x+rail-cell,y,cell,44,"Reverse","",h.STYLE_TOOL,panel,paper,14)
            else:
                var half = (rail-4)/2
                h.button(LINEAR,x,y,half,44,"Linear gradient","",h.STYLE_TOOL,panel,paper,14)
                h.button(RADIAL,x+half+4,y,half,44,"Radial gradient","",h.STYLE_TOOL,panel,paper,14)
                h.control_state(RADIAL,self.fillable and self.default_disk.valid(),False)
                h.control_state(LINEAR,self.fillable and self.default_ramp.valid(),False)
        else:
            h.button(LIGHTER,x,y,44,44,"Thinner stroke",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
            h.control_state(LIGHTER,self.value.width > 0.25,False)
            h.button(HEAVIER,x+rail-44,y,44,44,"Thicker stroke",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
            h.control_state(HEAVIER,self.value.width < 1e6,False)
            h.text(5,x+46,y,72,44,String(Float32(self.value.width)),14,align=h.ALIGN_CENTER,color=paper)
            h.slider(WEIGHT,x+120,y,rail-172,44,"Stroke weight",
                     min(Float32(1),max(Float32(0),Float32(self.value.width*4-1)/255)),accent,panel)
        h.button(CANCEL,x,bottom+8,side,44,"Cancel","",h.STYLE_TOOL,panel,paper,14)
        h.slider(ALPHA,x+side+8,bottom+8,rail-2*side-16,44,"Object opacity",
                 Float32(max(0,raw-1))/254,accent,panel)
        h.button(APPLY,x+rail-side,bottom+8,side,44,"Apply","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(APPLY,writable and self.grip == Grip.NONE and self.value != self.original,False)
