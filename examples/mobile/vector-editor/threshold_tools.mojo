"""Common threshold range controls for pixel adjustments and layer effects."""
from moxi import app_host as h
from moxi.pixel_threshold import ThresholdOptions, LUMA, VALUE, CHANNEL_COUNT
from moxi.pixel_levels import RED, GREEN, BLUE


comptime OPEN = 1527
comptime BACK = OPEN+1
comptime CHANNEL = BACK+1
comptime LOW = CHANNEL+CHANNEL_COUNT
comptime HIGH = LOW+1
comptime LESS = HIGH+1
comptime MORE = LESS+2
comptime LAST = MORE+1


def name(channel: Int) -> String:
    return ("Luma" if channel == LUMA else "Red" if channel == RED else "Green" if channel == GREEN
            else "Blue" if channel == BLUE else "Value" if channel == VALUE else "Alpha")


def summary(low: Int, spec: ThresholdOptions) -> String:
    return String(name(spec.channel)," ",low,"–",spec.upper)


def change(mut low: Int, mut spec: ThresholdOptions, id: Int32, x: Float32):
    if CHANNEL <= Int(id) < LOW:
        spec.channel = Int(id)-CHANNEL
        return
    if not LOW <= Int(id) <= LAST:
        return
    var upper = (Int(id)-LOW)%2 != 0
    var value = spec.upper if upper else low
    if id == LOW or id == HIGH:
        value = Int(h.clamp(x,0,1)*255+0.5)
    else:
        value += -1 if id < MORE else 1
    if upper:
        spec.upper = min(255,max(low,value))
    else:
        low = min(spec.upper,max(0,value))


def height(rail: Float32) -> Float32:
    return 144 if rail >= 420 else 194


def controls(low: Int, spec: ThresholdOptions, layer: Bool, idle: Bool,
             left: Float32, bottom: Float32, rail: Float32,
             chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
    var top = bottom-height(rail)
    var columns = CHANNEL_COUNT if rail >= 420 else 3
    var step = (rail+4)/Float32(columns)
    for i in range(CHANNEL_COUNT):
        var active = spec.channel == i
        var action = Int32(CHANNEL+i)
        h.button(action,left+Float32(i%columns)*step,top+50*Float32(i//columns),step-4,44,
                 name(i),"",h.STYLE_TOOL,accent if active else panel,chrome if active else paper,14)
        h.control_state(action,idle,active)
    for i in range(2):
        var value = spec.upper if i else low
        var y = bottom-94+Float32(i)*50
        var label = String("High " if i else "Cutoff ",value)
        h.text(Int32(5+i),left,y,82,44,label,14,color=paper)
        h.button(Int32(LESS+i),left+84,y,44,44,"−" if i else "−1","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(LESS+i),idle and value > (low if i else 0),False)
        h.button(Int32(MORE+i),left+rail-44,y,44,44,"+" if i else "+1","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(MORE+i),idle and value < (255 if i else spec.upper),False)
        var slider = "Threshold high" if i else "Effect amount" if layer else "Threshold low"
        h.slider(Int32(LOW+i),left+134,y,rail-184,44,slider,Float32(value)/255,accent,panel)
        h.control_state(Int32(LOW+i),idle,False)
