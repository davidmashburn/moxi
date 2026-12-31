"""Controls for one channel of a multi-channel Levels preview."""
from std.math import log10, pow
from moxi import app_host as h
from moxi.pixel_histogram import PixelHistogram, BINS, OPAQUE
import moxi.pixel_levels as levels


comptime CHANNEL = 970
comptime RESET = CHANNEL+levels.CHANNELS
comptime BLACK = RESET+1
comptime WHITE = BLACK+1
comptime GAMMA = WHITE+1
comptime LOW = GAMMA+1
comptime HIGH = LOW+1
comptime AUTO = 1050
comptime STRETCH = 1001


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
    h.rect(left,top,rail-162,44,8,panel)
    distribution(histogram,channel,left+6,top+5,rail-174,34,accent)
    h.text(10,left+rail-160,top,80,44,caption,14,align=h.ALIGN_CENTER,color=paper)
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
