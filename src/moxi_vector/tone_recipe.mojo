"""Compact, lossless settings for the four encoded RGB tone channels.

Records are concatenated in effect order. Advance the caller's cursor only
after all four channels pass validation. Inputs 0 and 255 are implicit.
"""
from moxi.pixel_levels import CHANNELS, LevelRange, PixelLevels
from moxi.pixel_curves import MAX_POINTS, PixelCurves
from .wire import append_unsigned, read_unsigned


comptime LEVEL_BYTES = CHANNELS*6
comptime MAX_CURVE_BYTES = CHANNELS*(2*MAX_POINTS-1)
comptime _LINEAR = UInt8(128)


def write_levels(mut data: List[UInt8], spec: PixelLevels) raises:
    for i in range(CHANNELS):
        if not spec[i].valid():
            raise Error("Invalid levels range")
    for i in range(CHANNELS):
        var v = spec[i]
        data.append(UInt8(v.black))
        data.append(UInt8(v.white))
        append_unsigned(data,UInt64(v.gamma),2)
        data.append(UInt8(v.low))
        data.append(UInt8(v.high))


def read_levels(data: List[UInt8], mut at: Int) raises -> PixelLevels:
    if not 0 <= at <= len(data)-LEVEL_BYTES:
        raise Error("Truncated levels")
    var spec = PixelLevels()
    for i in range(CHANNELS):
        var p = at+6*i
        var v = LevelRange(Int(data[p]),Int(data[p+1]),Int(read_unsigned(data,p+2,2)),
                           Int(data[p+4]),Int(data[p+5]))
        if not v.valid():
            raise Error("Invalid levels range")
        spec[i] = v
    at += LEVEL_BYTES
    return spec


def write_curves(mut data: List[UInt8], spec: PixelCurves):
    for i in range(CHANNELS):
        var curve = spec[i]
        data.append(UInt8(len(curve)) | (UInt8(0) if curve.smooth else _LINEAR))
        data.append(UInt8(curve.y(0)))
        for j in range(1,len(curve)-1):
            data.append(UInt8(curve.x(j)))
            data.append(UInt8(curve.y(j)))
        data.append(UInt8(curve.y(len(curve)-1)))


def read_curves(data: List[UInt8], mut at: Int) raises -> PixelCurves:
    var spec = PixelCurves()
    var p = at
    for i in range(CHANNELS):
        if not 0 <= p < len(data):
            raise Error("Missing curve")
        var n = Int(data[p] & ~_LINEAR)
        if not 2 <= n <= MAX_POINTS or len(data)-p < 2*n-1:
            raise Error("Invalid curve size")
        var curve = spec[i]
        curve.smooth = (data[p] & _LINEAR) == 0
        _ = curve.drag(0,0,Int(data[p+1]))
        p += 2
        for j in range(1,n-1):
            if curve.add(Int(data[p]),Int(data[p+1])) != j:
                raise Error("Curve inputs must increase")
            p += 2
        _ = curve.drag(n-1,255,Int(data[p]))
        p += 1
        spec[i] = curve
    at = p
    return spec
