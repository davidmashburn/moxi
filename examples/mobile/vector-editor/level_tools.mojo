"""Levels controls and canvas sampling for Levels and Curves."""
from std.math import log10, pow
from moxi import app_host as h
from moxi.pixel_histogram import PixelHistogram, BINS, OPAQUE
import moxi.pixel_levels as levels
import navigation as nav


comptime CHANNEL = 970
comptime RESET = CHANNEL+levels.CHANNELS
comptime BLACK = RESET+1
comptime WHITE = BLACK+1
comptime GAMMA = WHITE+1
comptime LOW = GAMMA+1
comptime HIGH = LOW+1
comptime AUTO = 1050
comptime STRETCH = 1001
comptime PICK = 1559
comptime POINT = PICK+1
comptime BACK = POINT+3


struct TonePicker(ImplicitlyCopyable):
    var curve_channel: Optional[Int]
    var mode: levels.LevelPoint
    var retry: Bool
    var _source: Int
    var _id: Int

    def __init__(out self, curve_channel: Optional[Int] = None):
        self.curve_channel = curve_channel
        self.mode = levels.LevelPoint.BLACK
        self.retry = False
        self._source = nav.IDLE
        self._id = 0

    def cancel(mut self):
        self._source = nav.IDLE

    def choose(mut self, id: Int32):
        if self.curve_channel:
            if CHANNEL <= Int(id) < RESET:
                self.cancel()
                self.curve_channel = Int(id)-CHANNEL
                self.retry = False
        elif POINT <= Int(id) < BACK:
            self.cancel()
            self.mode = levels.LevelPoint(Int(id)-POINT)
            self.retry = False

    def released(mut self, id: Int, source: Int, inside: Bool,
                 begin: Bool, end: Bool, cancel: Bool) -> Bool:
        if begin and inside and not cancel and self._source == nav.IDLE:
            self._source = source
            self._id = id
        if self._source == nav.IDLE or self._id != id:
            return False
        # Mouse and touch share one cancel event, separate from pen.
        if source != self._source and not (cancel and source != nav.PEN and self._source != nav.PEN):
            return False
        if cancel or end:
            self.cancel()
            return end and not cancel and inside
        return False

    def title(self) -> String:
        if self.curve_channel:
            if self.retry:
                return "Try a pixel with color"
            return String("Pick an input · ",name(self.curve_channel.value()))
        if self.retry:
            return "Try another pixel inside the range"
        return ("Pick black point" if self.mode == levels.LevelPoint.BLACK else
                "Pick white point" if self.mode == levels.LevelPoint.WHITE else "Pick neutral gray")

    def controls(self, left: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(left-8,bottom,rail+16,60,12,chrome)
        if self.curve_channel:
            var cell = (rail+4)/Float32(levels.CHANNELS+1)
            for i in range(levels.CHANNELS+1):
                var id = Int32(BACK if i == levels.CHANNELS else CHANNEL+i)
                var active = self.curve_channel.value() == i
                h.button(id,left+Float32(i)*cell,bottom+8,cell-4,44,"Back" if id == BACK else name(i),
                         "",h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
                h.control_state(id,True,active)
            return
        var stride = (rail+4)/4
        for i in range(4):
            var id = Int32(POINT+i)
            var active = self.mode.value == i
            var label = String("Black" if i == 0 else "Gray" if i == 1 else "White" if i == 2 else "Back")
            h.button(id,left+Float32(i)*stride,bottom+8,stride-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(id,True,active)


def name(channel: Int) -> String:
    return ("Red" if channel == levels.RED else "Green" if channel == levels.GREEN
            else "Blue" if channel == levels.BLUE else "RGB")


def change(mut spec: levels.PixelLevels, channel: Int, id: Int32, value: Float32,
           histogram: PixelHistogram) -> Bool:
    if id == AUTO:
        return histogram.balance(spec)
    var v = h.clamp(value,0,1)
    var byte = Int(v*255+0.5)
    var curve = spec[channel]
    if id == BLACK:
        curve.black = min(byte,curve.white-1)
    elif id == WHITE:
        curve.white = max(byte,curve.black+1)
    elif id == GAMMA:
        # A logarithmic scale keeps unity at the center of the slider.
        curve.gamma = Int(100*pow(Float64(10),2*Float64(v)-1)+0.5)
    elif id == LOW:
        curve.low = byte
    elif id == HIGH:
        curve.high = byte
    elif id == STRETCH:
        var low, high, peak = histogram.span(channel)
        if not peak or low >= high:
            return False
        curve.black = low
        curve.white = high
    elif id == RESET:
        curve = levels.LevelRange()
    else:
        return False
    if curve == spec[channel]:
        return False
    spec[channel] = curve
    return True


def distribution(histogram: PixelHistogram, channel: Int, x: Float32, y: Float32,
                 width: Float32, height: Float32, color: UInt32):
    """Plot all nonempty bins in one path. Scale by effective pixel count."""
    var low, high, peak = histogram.span(channel)
    if not peak:
        return
    var scale = height/Float32(log10(Float64(1)+Float64(peak)/OPAQUE))
    var base = y+height
    var step = width/BINS
    h.path_begin()
    for i in range(low,high+1):
        var weight = histogram.weight(channel,i)
        if not weight:
            continue
        var rise = scale*Float32(log10(Float64(1)+Float64(weight)/OPAQUE))
        var top = base-max(Float32(1),rise)
        var left = x+Float32(i)*step
        h.path_move(left,base)
        h.path_line(left,top)
        h.path_line(left+step,top)
        h.path_line(left+step,base)
        h.path_close()
    h.path_paint_rgba(color)


def controls(spec: levels.PixelLevels, channel: Int, histogram: PixelHistogram, idle: Bool,
             left: Float32, bottom: Float32, rail: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var wide = rail >= 490
    var top = bottom-Float32(244 if wide else 344)
    h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
    var span = (rail+4)/Float32(levels.CHANNELS+2)
    for i in range(levels.CHANNELS+1):
        var id = Int32(CHANNEL+i)
        var active = i == channel
        h.button(id,left+Float32(i)*span,top,span-4,44,"Reset" if id == RESET else name(i),
                 "",h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
        h.control_state(id,idle,active)
    var balanced = spec
    h.button(AUTO,left+rail-span+4,top,span-4,44,"Auto","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(AUTO,idle and histogram.balance(balanced),False)
    top += 50
    var low, high, peak = histogram.span(channel)
    var caption = String("Reading…" if not histogram.ready else "Empty" if not peak else
                         String(low) if low == high else String(low,"–",high))
    h.rect(left,top,rail-222,44,8,panel)
    distribution(histogram,channel,left+6,top+5,rail-234,34,accent)
    h.text(10,left+rail-220,top,80,44,caption,14,align=h.ALIGN_CENTER,color=paper)
    h.button(PICK,left+rail-138,top,54,44,"Pick","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(PICK,idle,False)
    h.button(STRETCH,left+rail-78,top,78,44,"Stretch","",h.STYLE_TOOL,panel,paper,14)
    h.control_state(STRETCH,idle and low < high,False)
    var curve = spec[channel]
    for i in range(HIGH-BLACK+1):
        var id = Int32(BLACK+i)
        var x = left
        var y = top+Float32(1+i)*50
        var width = rail
        if wide:
            y = top+Float32(1 if id <= WHITE else 2 if id == GAMMA else 3)*50
            if id != GAMMA:
                width = (rail-12)/2
                if id == WHITE or id == HIGH:
                    x += width+12
        var label = String("Input black" if id == BLACK else "Input white" if id == WHITE
                           else "Gamma" if id == GAMMA else "Output black" if id == LOW else "Output white")
        var byte = (curve.black if id == BLACK else curve.white if id == WHITE
                    else curve.low if id == LOW else curve.high)
        var value = Float32(byte)/255
        var amount = String(byte)
        if id == GAMMA:
            var gamma = curve.gamma
            value = Float32(0.5+0.5*log10(Float64(gamma)/100))
            amount = String(gamma//100,".",(gamma//10)%10,gamma%10)
        h.text(Int32(5+i),x+4,y,126,44,String(label," ",amount),14,color=paper)
        h.slider(id,x+132,y,width-132,44,label,value,accent,panel)
        h.control_state(id,idle,False)
