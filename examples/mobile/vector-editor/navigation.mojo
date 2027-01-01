"""Inspect a document without giving navigation contacts to the drawing tools."""
from moxi import tool_icons as icons
from moxi import app_host as h
from moxi_vector.visibility import InkBounds
from camera import Camera, Contact, MIN_SCALE, MAX_SCALE, zoom_label
import shortcuts

comptime PAN = 1424
comptime SMALLER = 1425
comptime LARGER = 1426
comptime FIT = 1427
comptime DONE = 1428
comptime ACTUAL = 1429

comptime PIXEL_GRID = 1430
comptime BOX = 1431
comptime PREVIOUS = 1432
comptime FIT_LAYER = 1435
comptime FIT_SELECTION = 1436
comptime FIT_DRAWING = 1437
comptime GRID_SCALE = Float32(8)
comptime GRID_LIMIT = 2048

comptime IDLE = 0
comptime MOUSE = 1
comptime TOUCH = 2
comptime PEN = 3


def on_page(area: InkBounds, width: Float32, height: Float32) -> InkBounds:
    var box = InkBounds(max(Float64(0),area.x0),max(Float64(0),area.y0),
                        min(Float64(width),area.x1),min(Float64(height),area.y1))
    if not area.valid() or box.x0 >= box.x1 or box.y0 >= box.y1:
        return InkBounds.empty()
    return box


def focus_controls(left: Float32, y: Float32, rail: Float32, idle: Bool, layer: Bool,
                   drawing: Bool, pixels: Bool, selection: Bool, panel: UInt32, paper: UInt32):
    var step = (rail+4)/Float32(4 if pixels else 3)
    h.button(FIT,left,y,step-4,44,"Fit page","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(FIT,idle,False)
    h.button(FIT_LAYER,left+step,y,step-4,44,"Fit layer","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(FIT_LAYER,idle and layer,False)
    h.button(FIT_DRAWING,left+2*step,y,step-4,44,"Fit drawing",icons.EXPAND if step < 95 else "",
             h.STYLE_TOOL,panel,paper,14)
    h.control_state(FIT_DRAWING,idle and drawing,False)
    if pixels:
        h.button(FIT_SELECTION,left+3*step,y,step-4,44,"Fit selection",icons.TARGET if step < 100 else "",
                 h.STYLE_TOOL,panel,paper,14)
        h.control_state(FIT_SELECTION,idle and selection,False)


def available(scale: Float32) -> Int:
    var keys = Int(shortcuts.NAVIGATION)
    if scale <= MIN_SCALE:
        keys &= ~(1 << (shortcuts.KEY_SMALLER-1))
    if scale >= MAX_SCALE:
        keys &= ~(1 << (shortcuts.KEY_LARGER-1))
    return keys


struct Hand(ImplicitlyCopyable):
    var active: Bool
    var box: Bool
    var width: Float32
    var top: Float32
    var bottom: Float32
    var grid: Bool
    var source: Int

    def __init__(out self):
        self.box = False
        self.width = 0
        self.top = 0
        self.bottom = 0
        self.grid = False
        self.active = False
        self.source = IDLE

    def layout(mut self, mut camera: Camera, width: Float32, top: Float32, bottom: Float32):
        if self.width != width or self.top != top or self.bottom != bottom:
            if self.active or self.top != top or self.bottom != bottom:
                self.release(camera)
            self.width = width
            self.top = top
            self.bottom = bottom

    def clipped(self, contact: Contact) -> Contact:
        return Contact(contact.id,min(self.width,max(Float32(0),contact.x)),
                       min(self.bottom,max(self.top,contact.y)))

    def enter(mut self, mut camera: Camera):
        self.active = True
        self.release(camera)

    def release(mut self, mut camera: Camera):
        self.source = IDLE
        self.box = False
        camera.tracking = False
        camera.navigating = False

    def point(mut self, mut camera: Camera, contact: Contact, source: Int,
              begin: Bool, end: Bool, cancel: Bool):
        if begin:
            if self.source == IDLE:
                camera.remember()
                self.source = source
                camera.first = contact
                if self.box:
                    # Reserve the second slot for the fixed corner. Keep
                    # the first finger live in case a pinch takes over.
                    camera.second = self.clipped(contact)
            elif (source == TOUCH and self.source == TOUCH and not camera.navigating
                  and contact.id != camera.first.id):
                self.box = False
                camera.begin(contact,continuing=True)
            return
        if self.source != source:
            return
        var first = contact.id == camera.first.id
        if not first and not (camera.navigating and contact.id == camera.second.id):
            return
        if cancel:
            self.release(camera)
            return
        if camera.navigating:
            camera.move(contact)
            if end:
                # The remaining finger can keep dragging without a jump.
                if first:
                    camera.first = camera.second
                camera.navigating = False
            return
        if self.box:
            camera.first = contact
            if end:
                var start = camera.second
                var finish = self.clipped(contact)
                camera.zoom_box(start,finish,self.width,self.bottom-self.top)
                self.release(camera)
            return
        camera.dx += contact.x-camera.first.x
        camera.dy += contact.y-camera.first.y
        camera.first = contact
        if end:
            self.release(camera)

    def action(mut self, mut camera: Camera, scale: Float32, id: Int32):
        if id == DONE:
            self.release(camera)
            self.active = False
        elif self.source == IDLE:
            if id == FIT:
                camera.reset()
            elif id == PREVIOUS:
                self.box = False
                camera.revert()
            elif id == ACTUAL:
                camera.set_scale(1)
            elif id == BOX:
                self.box = not self.box
            elif id == PIXEL_GRID:
                self.grid = not self.grid
            elif id == SMALLER:
                camera.set_scale(max(MIN_SCALE,min(MAX_SCALE,scale/2)))
            elif id == LARGER:
                camera.set_scale(min(MAX_SCALE,scale*2))

    def preview(self, camera: Camera, paper: UInt32, chrome: UInt32):
        if not self.box or self.source == IDLE:
            return
        var tip = self.clipped(camera.first)
        var x = min(tip.x,camera.second.x)
        var y = min(tip.y,camera.second.y)
        var w = abs(tip.x-camera.second.x)
        var height = abs(tip.y-camera.second.y)
        h.clip(0,self.top,self.width,self.bottom-self.top,0)
        h.rect(x,y,w,height,0,0x4488FF29)
        for i in range(2):
            var color = chrome if i == 0 else paper
            var stroke = Float32(3 if i == 0 else 1)
            h.line(x,y,x+w,y,stroke,color)
            h.line(x,y+height,x+w,y+height,stroke,color)
            h.line(x,y,x,y+height,stroke,color)
            h.line(x+w,y,x+w,y+height,stroke,color)
        h.pop_clip()

    def draw_grid(self, view: InkBounds, left: Float32, top: Float32, scale: Float32):
        # The clipped page starts at (0,0). Visit only visible integer edges.
        if not self.grid or scale < GRID_SCALE:
            return
        var x0 = Int(view.x0)
        var y0 = Int(view.y0)
        var x1 = Int(view.x1)
        var y1 = Int(view.y1)
        if x1-x0+y1-y0+2 > GRID_LIMIT:
            return
        var low = top+Float32(view.y0)*scale
        var high = top+Float32(view.y1)*scale
        for col in range(x0,x1+1):
            var x = left+Float32(col)*scale
            h.line(x-0.5,low,x-0.5,high,1,0xFFFFFF42)
            h.line(x+0.5,low,x+0.5,high,1,0x00000030)
        low = left+Float32(view.x0)*scale
        high = left+Float32(view.x1)*scale
        for row in range(y0,y1+1):
            var y = top+Float32(row)*scale
            h.line(low,y-0.5,high,y-0.5,1,0xFFFFFF42)
            h.line(low,y+0.5,high,y+0.5,1,0x00000030)

    def shortcut(mut self, mut camera: Camera, scale: Float32, key: Int32):
        if self.active and key == shortcuts.KEY_ESCAPE:
            if self.box:
                self.release(camera)
            else:
                self.action(camera,scale,DONE)
        elif self.source == IDLE:
            if key == shortcuts.KEY_HAND:
                if self.active:
                    self.action(camera,scale,DONE)
                else:
                    self.enter(camera)
            elif key == shortcuts.KEY_FIT:
                self.action(camera,scale,FIT)
            elif key == shortcuts.KEY_ACTUAL:
                self.action(camera,scale,ACTUAL)
            elif key == shortcuts.KEY_LARGER:
                self.action(camera,scale,LARGER)
            elif key == shortcuts.KEY_SMALLER:
                self.action(camera,scale,SMALLER)

    def controls(self, previous: Bool, pixels: Bool, held: Bool, scale: Float32, width: Float32, top: Float32, bottom: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var idle = self.source == IDLE
        var keys = 1 << (shortcuts.KEY_ESCAPE-1)
        if idle and not held:
            keys |= available(scale) | (1 << (shortcuts.KEY_FIT-1))
        shortcuts.publish(keys)
        var rail = min(width-16,Float32(460))
        var left = (width-rail)/2
        var right = left+rail
        h.button(SMALLER,left,top,44,44,"−","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(SMALLER,idle and scale > MIN_SCALE,False)
        h.text(1,left+44,top,rail-218,44,String(zoom_label(scale),"%"),15,
               weight=h.WEIGHT_BOLD,align=h.ALIGN_CENTER,color=paper)
        h.button(LARGER,right-174,top,44,44,"+","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(LARGER,idle and scale < MAX_SCALE,False)
        h.button(FIT,right-126,top,52,44,"Fit","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(FIT,idle,False)
        h.button(DONE,right-70,top,70,44,"Done","",h.STYLE_TOOL,accent,chrome,14)
        h.control_state(DONE,idle,False)
        var narrow = pixels and rail < 380
        var box = Float32(82 if narrow else 100)
        var back = Float32(72 if narrow else 94)
        var actual = Float32(44 if narrow else 68)
        h.button(BOX,left,bottom+8,box,44,"Cancel box" if self.box else "Box zoom","",h.STYLE_TOOL,
                 accent if self.box else panel,chrome if self.box else paper,13)
        h.control_state(BOX,idle,self.box)
        h.button(PREVIOUS,left+box+4,bottom+8,back,44,"Previous","",h.STYLE_TOOL,panel,paper,13)
        h.control_state(PREVIOUS,idle and previous,False)
        if pixels:
            var start = left+box+back+8
            h.button(PIXEL_GRID,start,bottom+8,right-actual-4-start,44,
                     "Grid at 800%+" if self.grid and scale < GRID_SCALE else "Pixel grid","",h.STYLE_TOOL,
                     accent if self.grid else panel,chrome if self.grid else paper,13)
            h.control_state(PIXEL_GRID,idle,self.grid)
        elif rail >= 392:
            h.text(2,left+210,bottom+8,rail-286,44,"Drag a box" if self.box else "Drag to pan",14,
                   color=paper,align=h.ALIGN_CENTER)
        h.button(ACTUAL,right-actual,bottom+8,actual,44,"1:1","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(ACTUAL,idle,False)
