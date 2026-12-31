"""Whole-layer scale, rotation, shear and perspective controls. Keep original samples until Apply."""
from moxi import app_host as h
from moxi.pixel_scale import MIN_PERCENT, MAX_PERCENT, scaled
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


def _limit(width: Int, height: Int, axis: Int) -> Int:
    if axis == AXIS_X:
        return min(height,MAX_SIDE-width)
    return min(width,MAX_SIDE-height)


def _preset(i: Int) -> Int:
    return -45 if i == 0 else 0 if i == 1 else 45 if i == 2 else HALF_TURN


struct ResampleSettings(ImplicitlyCopyable):
    var handles: WarpHandles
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
        self.mode = mode
        self.axis = AXIS_X if width < MAX_SIDE else AXIS_Y
        self.amount = 0
        self.limit = _limit(width,height,self.axis) if mode == SHEAR else HALF_TURN
        self.horizontal = 200 if width == 1 and height == 1 else 50
        self.vertical = self.horizontal
        self.linked = True
        self.nearest = False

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
        var x = self.horizontal
        var y = self.vertical
        var nearest = self.nearest
        if id == LINK:
            self.linked = not self.linked
            if self.linked:
                y = x
        elif id == ORIGINAL:
            x = 100
            y = 100
        elif id == NEAREST or id == SMOOTH:
            nearest = id == NEAREST
        elif id == WIDTH or id == HEIGHT:
            var percent = MIN_PERCENT + Int(h.clamp(value,0,1)*(MAX_PERCENT-MIN_PERCENT)+0.5)
            if self.linked or id == WIDTH:
                x = percent
            if self.linked or id == HEIGHT:
                y = percent
        else:
            return False
        # When relinking, respect the larger original side's limit too.
        var max_x = min(MAX_PERCENT,(100*MAX_SIDE+49)//width)
        var max_y = min(MAX_PERCENT,(100*MAX_SIDE+49)//height)
        x = min(x,min(max_x,max_y) if self.linked else max_x)
        y = min(y,min(max_x,max_y) if self.linked else max_y)
        var changed = (nearest != self.nearest or scaled(width,x) != scaled(width,self.horizontal)
                       or scaled(height,y) != scaled(height,self.vertical))
        self.horizontal = x
        self.vertical = y
        self.nearest = nearest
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
        for i in range(4):
            var id = Int32(LINK+i)
            var active = (self.linked if id == LINK else self.nearest if id == NEAREST
                          else not self.nearest if id == SMOOTH else False)
            var label = ("Link" if id == LINK else "100%" if id == ORIGINAL
                         else "Smooth" if id == SMOOTH else "Nearest")
            h.button(id,left+Float32(i)*span,top,span-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(id,True,active)
        for i in range(2):
            var y = top+50*Float32(i+1)
            var id = Int32(WIDTH+i)
            var label = String("Width" if id == WIDTH else "Height")
            var percent = self.horizontal if id == WIDTH else self.vertical
            var value = Float32(percent-MIN_PERCENT)/(MAX_PERCENT-MIN_PERCENT)
            h.text(Int32(5+i),left+4,y,104,44,String(label," ",percent,"%"),14,color=paper)
            h.slider(id,left+108,y,rail-108,44,label,value,accent,panel)
            h.control_state(id,True,False)
