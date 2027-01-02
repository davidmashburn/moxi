"""Round-trip editable tone controls and reject every truncated prefix."""
from moxi.pixel_levels import CHANNELS, MIN_GAMMA, MAX_GAMMA, PixelLevels, LevelRange
from moxi.pixel_curves import MAX_POINTS, PixelCurves
from moxi_vector.tone_recipe import (LEVEL_BYTES, MAX_CURVE_BYTES, write_levels, read_levels,
                                     write_curves, read_curves)


def reject(data: List[UInt8], start: Int, levels: Bool):
    var at = start
    var failed = False
    try:
        if levels:
            _ = read_levels(data,at)
        else:
            _ = read_curves(data,at)
    except:
        failed = True
    assert failed and at == start


def main() raises:
    var values = PixelLevels()
    values.rgb = LevelRange(0,1,MAX_GAMMA,255,0)
    values.red = LevelRange(254,255,MIN_GAMMA,8,8)
    values.green = LevelRange(5,247,333,9,219)
    var curves = PixelCurves()
    assert curves.red.add(25,127) == 1
    assert curves.red.remove(1) and curves == PixelCurves()
    curves.red.smooth = False
    assert curves != PixelCurves()
    var data: List[UInt8] = [91]
    write_curves(data,curves)
    var legacy: List[UInt8] = [91,2,0,255,130,0,255,2,0,255,2,0,255]
    assert data == legacy
    var at = 1
    assert read_curves(data,at) == curves and at == len(data) == 1+3*CHANNELS
    for i in range(CHANNELS):
        var curve = curves[i]
        curve.smooth = i%2 == 0
        _ = curve.drag(0,0,255-i)
        _ = curve.drag(1,255,i)
        for j in range(1,MAX_POINTS-1):
            assert curve.add(j*16,(j*57+i)%256) == j
            assert curve.toggle_corner(j)
        curves[i] = curve
    var start = len(data)
    write_levels(data,values)
    var end = len(data)
    write_curves(data,curves)
    assert end-start == LEVEL_BYTES and len(data)-end == MAX_CURVE_BYTES
    assert read_levels(data,at) == values and at == end
    assert read_curves(data,at) == curves and at == len(data)
    var copy = List[UInt8]()
    for i in range(len(data)):
        if i >= start:
            reject(copy,start if i < end else end,i < end)
        copy.append(data[i])
    reject(data,-1,True)
    reject(data,-1,False)
    for i in [0,1,2,3]:
        copy = data.copy()
        copy[start+i] = 255 if i != 1 else 0
        reject(copy,start,True)
    for n in [0,1,MAX_POINTS+1,127,255]:
        copy = data.copy()
        copy[end] = UInt8(n)
        reject(copy,end,False)
    for v in [0,1,16,255]:
        copy = data.copy()
        copy[end+4] = UInt8(v)
        reject(copy,end,False)
    # A three-point channel only accepts the interior bit. A redundant
    # empty mask, either endpoint, and unused bits are noncanonical.
    var mixed = PixelCurves()
    assert mixed.rgb.add(15,77) == 1 and mixed.rgb.toggle_corner(1)
    var tagged = List[UInt8]()
    write_curves(tagged,mixed)
    var encoded: List[UInt8] = [67,0,15,77,255,2,0,2,0,255,2,0,255,2,0,255]
    assert tagged == encoded
    var index = 0
    assert read_curves(tagged,index) == mixed and index == len(tagged)
    for bits in [0,1,3,4,8,256,32768]:
        tagged[5] = UInt8(bits & 255)
        tagged[6] = UInt8(bits >> 8)
        reject(tagged,0,False)
    values.blue.gamma = MAX_GAMMA+1
    var failed = False
    try:
        write_levels(data,values)
    except:
        failed = True
    assert failed and len(data) == at
    print("Passed exact tone controls, inactive slots, truncation and invalid inputs")
