"""Brush favorites must reject damage before any setting reaches the canvas."""
from moxi.host_preferences import preference_checksum
from moxi.pixel_fade import BrushFade, BOTH, TRIANGLE
from moxi_vector.pixel_angle import NibSettings, FOLLOW
from moxi_vector.pixel_symmetry import SizePressure, OpacityPressure
from moxi_vector.wire import append_unsigned, append_float64
import pixel_favorites as slots
from style_panel import State
from swatches import Mode
from pixel_preset import BYTES, PAYLOAD, PixelPreset, Spray


def reject(data: List[UInt8]):
    try:
        _ = PixelPreset.decode(data)
    except:
        return
    assert False, "Bad brush record accepted"


def damaged(var data: List[UInt8], index: Int, value: UInt8):
    data[index] = value
    # With a correct checksum, the reader must still check all domains.
    for _ in range(4):
        _ = data.pop()
    append_unsigned(data,UInt64(preference_checksum(data,PAYLOAD)),4)
    reject(data)


def main() raises:
    var favorite = PixelPreset(256,True,91,128,200,32,SizePressure(75,30,-0.64),
                               OpacityPressure(51),200,NibSettings(FOLLOW,20,180),
                               BrushFade(BOTH,4096,TRIANGLE,True),Spray.MOVING,100,60)
    var data = favorite.encode()
    var brush = PixelPreset.decode(data)
    assert len(data) == 34 and brush.encode() == data
    assert brush.diameter == 256 and brush.pencil and brush.hardness == 91 and brush.alpha == 128
    assert brush.spacing == 200 and brush.steady == 32 and brush.jitter == 200
    assert brush.size.speed == -0.64 and brush.size.minimum == 30 and brush.size.midpoint == 75
    assert brush.opacity.minimum == 51 and brush.shape.mode == FOLLOW
    assert brush.shape.roundness == 20 and brush.shape.angle == 180
    assert brush.fade.reverse and brush.fade.repeat == TRIANGLE and brush.fade.length == 4096
    assert brush.fade.target == BOTH and brush.spray == Spray.MOVING and brush.flow == 100 and brush.rate == 60
    var simple = PixelPreset(1,False,0,1,0,0,SizePressure(),OpacityPressure(),0,
                             NibSettings(),BrushFade(),Spray.OFF,1,1)
    assert PixelPreset.decode(simple.encode()).encode() == simple.encode()
    var short = List[UInt8]()
    for i in range(BYTES):
        reject(short)
        short.append(data[i])
        var broken = data.copy()
        broken[i] ^= 1
        reject(broken)
    short.append(0)
    reject(short)
    for i in [0,1,3,4,6,7,8,9,10,11,12,13,14,15,17,18,19,20,21]:
        damaged(data.copy(),i,255)
    for i in [3,5,8,13,17,20,21]:
        damaged(data.copy(),i,0)
    for speed in [Float64("nan"),Float64("inf"),Float64(-1.01),Float64(1.01)]:
        var bytes = List[UInt8]()
        for i in range(22):
            bytes.append(data[i])
        append_float64(bytes,speed)
        append_unsigned(bytes,UInt64(preference_checksum(bytes,PAYLOAD)),4)
        reject(bytes)
    assert slots.key(0) == 26 and slots.key(slots.COUNT-1) == 31
    var empty = slots.Entry.from_bytes(List[UInt8]())
    var saved = slots.Entry.from_bytes(data.copy())
    var bad = slots.Entry.from_bytes(short^)
    assert empty.state == State.EMPTY and not empty.brush
    assert saved.state == State.READY and saved.brush.value().encode() == data
    assert saved.caption(5) == "6 · Pencil 256 px"
    assert bad.state == State.DAMAGED and not bad.brush and len(bad.data) == BYTES+1
    for mode in [Mode.PICK,Mode.SAVE,Mode.REMOVE]:
        assert slots.enabled(mode,saved.state)
        assert not slots.enabled(mode,State.UNAVAILABLE)
        assert slots.enabled(mode,empty.state) == (mode == Mode.SAVE)
        assert slots.enabled(mode,bad.state) == (mode == Mode.REMOVE)
    favorite.diameter = 257
    var refused = False
    try:
        _ = favorite.encode()
    except:
        refused = True
    assert refused
    print("Pixel brush favorites passed round trips, size limits, corruption and range checks")
