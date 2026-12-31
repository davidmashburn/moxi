"""Transfer between encoded sRGB bytes and linear light in the same primaries."""
from std.math import pow


def linear_srgb(byte: UInt32) -> Float64:
    """Decode the low byte of a packed channel."""
    var v = Float64(byte & 255)/255
    return v/12.92 if v <= 0.04045 else pow((v+0.055)/1.055,Float64(2.4))


def srgb_byte(linear: Float64) -> Int:
    """Clip to the display range and round once at the byte boundary."""
    var v = max(Float64(0),min(Float64(1),linear))
    var encoded = 12.92*v if v <= 0.0031308 else 1.055*pow(v,Float64(1)/2.4)-0.055
    return Int(encoded*255+0.5)
