"""Whole-layer scale, rotation, shear and perspective controls. Keep original samples until Apply."""
from moxi import app_host as h
from moxi.pixel_scale import ScaleAnchor, MIN_PERCENT, MAX_PERCENT, scaled, valid_dimension
from scale_handles import ScaleHandles
from moxi_vector.ink import InkSample
from moxi_vector.studio import PixelOrigin
from warp_tools import WarpHandles, WARP
from moxi.pixel_tiles import MAX_SIDE


comptime LINK = 980
comptime ORIGINAL = LINK+1
comptime SMOOTH = ORIGINAL+1
comptime NEAREST = SMOOTH+1
comptime WIDTH = NEAREST+1
comptime HEIGHT = WIDTH+1


comptime ROTATE = 1081
comptime ANGLE = ROTATE+1
comptime DECREASE = ANGLE+1
comptime INCREASE = DECREASE+1
comptime PRESET = INCREASE+1
comptime HALF_TURN = 180
comptime SHEAR = 1095
comptime AXIS_X = SHEAR+1
comptime AXIS_Y = AXIS_X+1
comptime ZERO = AXIS_Y+1
comptime DISPLACEMENT = ZERO+1


comptime WIDTH_PX = 1433
comptime HEIGHT_PX = 1434
comptime DRAG_SIZE = 1438
comptime PIN = 1450
comptime PIN_FIRST = PIN+1


def _pin_label(index: Int) -> String:
    if index < 3:
        return "Top left" if index == 0 else "Top" if index == 1 else "Top right"
    if index < 6:
        return "Left" if index == 3 else "Center" if index == 4 else "Right"
    return "Bottom left" if index == 6 else "Bottom" if index == 7 else "Bottom right"


def _pixels(text: String) -> Int:
    if text.byte_length() > 7:
        return 0
    var size = 0
    for digit in text.as_bytes():
        if digit < 48 or digit > 57:
            return 0
        size = size*10+Int(digit)-48
    return size


def _percent(source: Int, target: Int) -> Int:
    return (target*100+source//2)//source


def _caption(label: String, percent: Int) -> String:
    if not percent:
        return String(label," <1%")
    if percent > 9999:
        return String(label," >9999%")
    return String(label," ",percent,"%")


def _range(label: String) -> String:
    return String(label," · 1–",MAX_SIDE," px")


def _limit(width: Int, height: Int, axis: Int) -> Int:
    if axis == AXIS_X:
        return min(height,MAX_SIDE-width)
    return min(width,MAX_SIDE-height)


def _preset(i: Int) -> Int:
    return -45 if i == 0 else 0 if i == 1 else 45 if i == 2 else HALF_TURN


struct ResampleSettings(Movable):
    var handles: WarpHandles
    var choosing_pin: Bool
    var grips: ScaleHandles
    var target_width: Int
    var target_height: Int
    # Width can round to one pixel at many distinct scales. Keep the
    # paired height so toggling Link doesn't discard the intended ratio.
    var linked_height: Int
    var linked_percent: Int
    var width_text: String
    var height_text: String
    var preview_error: String
    var warning: String
    var horizontal: Int
    var vertical: Int
    var linked: Bool
    var nearest: Bool
    var mode: Int
    var axis: Int
    var amount: Int
    var limit: Int

    def __init__(out self, width: Int, height: Int, mode: Int):
        self.handles = WarpHandles(width,height)
        self.choosing_pin = False
        self.grips = ScaleHandles()
        self.mode = mode
        self.axis = AXIS_X if width < MAX_SIDE else AXIS_Y
        self.amount = 0
        self.limit = _limit(width,height,self.axis) if mode == SHEAR else HALF_TURN
        self.horizontal = 200 if width == 1 and height == 1 else 50
        self.vertical = self.horizontal
        self.target_width = scaled(width,self.horizontal)
        self.target_height = scaled(height,self.vertical)
        self.linked_height = self.target_height
        self.linked_percent = self.vertical
        self.width_text = String(self.target_width)
        self.height_text = String(self.target_height)
        self.preview_error = String()
        self.warning = String()
        self.linked = True
        self.nearest = False

    def input(mut self, id: Int32, text: String, width: Int, height: Int) -> Bool:
        """Keep incomplete text editable without applying a stale preview."""
        if (self.choosing_pin or self.grips.dragging or self.mode == WARP
                or self.mode == ROTATE or self.mode == SHEAR):
            return False
        if id == WIDTH_PX:
            self.width_text = text if text.byte_length() <= 32 else String()
        elif id == HEIGHT_PX:
            self.height_text = text if text.byte_length() <= 32 else String()
        else:
            return False
        var w = _pixels(self.width_text)
        var h = _pixels(self.height_text)
        if self.linked:
            if id == WIDTH_PX and valid_dimension(width,w):
                h = max(1,(height*w+width//2)//width)
                self.height_text = String(h)
            elif id == HEIGHT_PX and valid_dimension(height,h):
                w = max(1,(width*h+height//2)//height)
                self.width_text = String(w)
        if not valid_dimension(width,w):
            self.warning = _range("Width")
            return False
        if not valid_dimension(height,h):
            self.warning = _range("Height")
            return False
        return self._set_size(w,h,width,height,self.linked or id == WIDTH_PX,self.linked or id == HEIGHT_PX)

    def _set_size(mut self, w: Int, h: Int, width: Int, height: Int, set_width: Bool, set_height: Bool) -> Bool:
        self.warning = String()
        var changed = self.target_width != w or self.target_height != h
        self.target_width = w
        self.target_height = h
        if set_width:
            self.horizontal = _percent(width,w)
            self.linked_height = h if self.linked else max(1,(height*w+width//2)//width)
            self.linked_percent = _percent(height,self.linked_height)
        if set_height:
            self.vertical = _percent(height,h)
        return changed

    def drag(mut self, point: InkSample, scale: Float64, origin: PixelOrigin, width: Int, height: Int,
             pen: Bool, begin: Bool, end: Bool, cancel: Bool) -> Bool:
        if self.mode == WARP:
            return self.handles.drag(point,scale,origin,width,height,pen,begin,end,cancel)
        if self.choosing_pin or self.warning or not self.grips.drag(point,scale,origin,width,height,
                self.target_width,self.target_height,self.linked,pen,begin,end,cancel):
            return False
        var w = self.grips.trial_width
        var h = self.grips.trial_height
        self.width_text = String(w)
        self.height_text = String(h)
        return self._set_size(w,h,width,height,self.linked or w != self.target_width,
                              self.linked or h != self.target_height)

    def change(mut self, id: Int32, value: Float32, width: Int, height: Int) -> Bool:
        """Return whether to replace the current preview."""
        if self.mode == WARP:
            if self.handles.dragging:
                return False
            if id == SMOOTH or id == NEAREST:
                var changed = self.nearest != (id == NEAREST)
                self.nearest = id == NEAREST
                return changed
            return self.handles.change(id,width,height)
        if self.mode == ROTATE or self.mode == SHEAR:
            var before = self.amount
            if id == SMOOTH or id == NEAREST:
                var changed = self.nearest != (id == NEAREST)
                self.nearest = id == NEAREST
                return changed and before != 0
            if self.mode == SHEAR and (id == AXIS_X or id == AXIS_Y):
                if self.axis == Int(id):
                    return False
                self.axis = Int(id)
                self.limit = _limit(width,height,self.axis)
                self.amount = max(-self.limit,min(self.limit,before))
                return before != 0
            if (id == ANGLE and self.mode == ROTATE) or (id == DISPLACEMENT and self.mode == SHEAR):
                self.amount = Int(h.clamp(value,0,1)*Float32(2*self.limit)+0.5)-self.limit
            elif id == DECREASE or id == INCREASE:
                self.amount = max(-self.limit,min(self.limit,before+(1 if id == INCREASE else -1)))
            elif self.mode == SHEAR and id == ZERO:
                self.amount = 0
            elif self.mode == ROTATE and PRESET <= Int(id) < PRESET+4:
                self.amount = _preset(Int(id)-PRESET)
            return before != self.amount
        if self.grips.dragging:
            return False
        if self.choosing_pin:
            if PIN_FIRST <= Int(id) < PIN_FIRST+ScaleAnchor.COUNT:
                self.grips.pin = ScaleAnchor(Int(id)-PIN_FIRST)
                self.choosing_pin = False
            return False
        if id == PIN:
            self.choosing_pin = True
            return False
        if id == DRAG_SIZE:
            self.grips.enabled = not self.grips.enabled
            return False
        if id == NEAREST or id == SMOOTH:
            var changed = self.nearest != (id == NEAREST)
            self.nearest = id == NEAREST
            return changed and (self.target_width != width or self.target_height != height)
        var w = self.target_width
        var hgt = self.target_height
        if id == LINK:
            self.linked = not self.linked
            if self.linked:
                if self.linked_height > MAX_SIDE:
                    self.linked_height = MAX_SIDE
                    self.linked_percent = _percent(height,MAX_SIDE)
                    w = max(1,(width*MAX_SIDE+height//2)//height)
                    self.horizontal = _percent(width,w)
                hgt = self.linked_height
                self.vertical = self.linked_percent
        elif id == ORIGINAL:
            self.horizontal = 100
            self.vertical = 100
            self.linked_height = height
            self.linked_percent = 100
            w = width
            hgt = height
        elif id == WIDTH or id == HEIGHT:
            var percent = MIN_PERCENT + Int(h.clamp(value,0,1)*(MAX_PERCENT-MIN_PERCENT)+0.5)
            if self.linked or id == WIDTH:
                percent = min(percent,(100*MAX_SIDE+49)//width)
            if self.linked or id == HEIGHT:
                percent = min(percent,(100*MAX_SIDE+49)//height)
            if self.linked or id == WIDTH:
                self.horizontal = percent
                self.linked_height = scaled(height,percent)
                self.linked_percent = percent
                w = scaled(width,percent)
            if self.linked or id == HEIGHT:
                self.vertical = percent
                hgt = scaled(height,percent)
        else:
            return False
        var changed = self.target_width != w or self.target_height != hgt
        self.warning = String()
        self.target_width = w
        self.target_height = hgt
        self.width_text = String(w)
        self.height_text = String(hgt)
        return changed

    def controls(self, left: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var top = bottom-144
        h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
        if self.mode == WARP:
            self.handles.controls(left,top,rail,panel,paper,accent,chrome)
            var half = (rail+4)/2
            for i in range(2):
                var id = Int32(NEAREST if i else SMOOTH)
                var active = self.nearest == Bool(i)
                h.button(id,left+Float32(i)*half,top+100,half-4,44,"Nearest" if i else "Smooth","",
                         h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
                h.control_state(id,not self.handles.dragging,active)
            return
        var span = (rail+4)/4
        if self.mode == ROTATE or self.mode == SHEAR:
            var shear = self.mode == SHEAR
            if shear:
                var third = (rail+4)/3
                for i in range(3):
                    var id = Int32(AXIS_X+i)
                    var active = self.axis == Int(id)
                    var label = "Shear X" if id == AXIS_X else "Shear Y" if id == AXIS_Y else "0 px"
                    h.button(id,left+Float32(i)*third,top,third-4,44,label,"",h.STYLE_TOOL,
                             accent if active else panel,chrome if active else paper,14)
                    h.control_state(id,True,active)
            for i in range(4):
                var x = left+Float32(i)*span
                if not shear:
                    var preset = Int32(PRESET+i)
                    var selected = self.amount == _preset(i)
                    h.button(preset,x,top,span-4,44,String(_preset(i),"°"),"",h.STYLE_TOOL,
                             accent if selected else panel,chrome if selected else paper,14)
                    h.control_state(preset,True,selected)
                var id = Int32(DECREASE if i == 0 else INCREASE if i == 1 else SMOOTH if i == 2 else NEAREST)
                var active = (id == SMOOTH and not self.nearest) or (id == NEAREST and self.nearest)
                var enabled = ((id != DECREASE or self.amount > -self.limit)
                               and (id != INCREASE or self.amount < self.limit))
                var label = (("−1 px" if shear else "−1°") if i == 0 else ("+1 px" if shear else "+1°")
                             if i == 1 else "Smooth" if i == 2 else "Nearest")
                h.button(id,x,top+100,span-4,44,label,"",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(id,enabled,active)
            var caption = String(self.amount," px") if shear else String("Angle ",self.amount,"°")
            h.text(5,left+4,top+50,104,44,caption,14,color=paper)
            var control = Int32(DISPLACEMENT if shear else ANGLE)
            var value = Float32(self.amount+self.limit)/Float32(2*self.limit) if self.limit else Float32(0.5)
            h.slider(control,left+108,top+50,rail-108,44,"Shear distance" if shear else "Angle",value,accent,panel)
            h.control_state(control,self.limit > 0,False)
            return
        if self.choosing_pin:
            span = (rail+4)/3
            for i in range(ScaleAnchor.COUNT):
                var active = self.grips.pin.index == i
                var id = Int32(PIN_FIRST+i)
                h.button(id,left+Float32(i%3)*span,top+50*Float32(i//3),span-4,44,_pin_label(i),"",
                         h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
                h.control_state(id,True,active)
            return
        # Leave the longer sampler names room on narrow screens.
        span = (rail+4-20)/6
        var idle = not self.grips.dragging
        var x = left
        for i in range(6):
            var id = Int32(PIN if i == 5 else DRAG_SIZE if i == 4 else LINK+i)
            var slot = span+10 if id == SMOOTH or id == NEAREST else span
            var active = (self.linked if id == LINK else self.nearest if id == NEAREST
                          else not self.nearest if id == SMOOTH else self.grips.enabled if id == DRAG_SIZE
                          else id == PIN and self.grips.pin.index != ScaleAnchor.CENTER)
            var label = ("Link" if id == LINK else "100%" if id == ORIGINAL else "Drag" if id == DRAG_SIZE
                         else "Smooth" if id == SMOOTH else "Pin" if id == PIN else "Nearest")
            h.button(id,x,top,slot-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(id,idle,active)
            x += slot
        for i in range(2):
            var y = top+50*Float32(i+1)
            var id = Int32(WIDTH+i)
            var label = String("Width" if id == WIDTH else "Height")
            var percent = self.horizontal if id == WIDTH else self.vertical
            var thumb = max(MIN_PERCENT,min(MAX_PERCENT,percent))
            var value = Float32(thumb-MIN_PERCENT)/(MAX_PERCENT-MIN_PERCENT)
            var tag = Int32(WIDTH_PX+i)
            var text = self.width_text if i == 0 else self.height_text
            h.text(Int32(5+i),left+4,y,98,44,_caption(label,percent),13,color=paper)
            h.slider(id,left+102,y,rail-218,44,label,value,accent,panel)
            h.control_state(id,idle,False)
            h.text_field(tag,left+rail-110,y,86,44,text,"Pixels",String(label," in pixels"),16,
                         paper,chrome,accent)
            h.control_state(tag,idle,False)
            h.text(Int32(7+i),left+rail-20,y,20,44,"px",13,color=paper)
