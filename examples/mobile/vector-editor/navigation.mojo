"""Inspect a document without giving navigation contacts to the drawing tools."""
from moxi import app_host as h
from camera import Camera, Contact, MIN_SCALE, MAX_SCALE, zoom_label
import shortcuts

comptime PAN = 1424
comptime SMALLER = 1425
comptime LARGER = 1426
comptime FIT = 1427
comptime DONE = 1428
comptime ACTUAL = 1429

comptime IDLE = 0
comptime MOUSE = 1
comptime TOUCH = 2
comptime PEN = 3


struct Hand(ImplicitlyCopyable):
    var active: Bool
    var source: Int

    def __init__(out self):
        self.active = False
        self.source = IDLE

    def enter(mut self, mut camera: Camera):
        self.active = True
        self.release(camera)

    def release(mut self, mut camera: Camera):
        self.source = IDLE
        camera.tracking = False
        camera.navigating = False

    def point(mut self, mut camera: Camera, contact: Contact, source: Int,
              begin: Bool, end: Bool, cancel: Bool):
        if begin:
            if self.source == IDLE:
                self.source = source
                camera.first = contact
            elif (source == TOUCH and self.source == TOUCH and not camera.navigating
                  and contact.id != camera.first.id):
                camera.begin(contact)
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
                camera = Camera()
            elif id == ACTUAL:
                camera.set_scale(1)
            elif id == SMALLER:
                camera.set_scale(max(MIN_SCALE,min(MAX_SCALE,scale/2)))
            elif id == LARGER:
                camera.set_scale(min(MAX_SCALE,scale*2))

    def controls(self, scale: Float32, width: Float32, top: Float32, bottom: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var idle = self.source == IDLE
        var keys = 1 << (shortcuts.KEY_ESCAPE-1)
        if idle:
            keys |= 1 << (shortcuts.KEY_FIT-1)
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
        h.text(2,left+4,bottom+8,rail-80,44,"Pan · Drag the canvas",15,color=paper)
        h.button(ACTUAL,right-68,bottom+8,68,44,"1:1","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(ACTUAL,idle,False)
