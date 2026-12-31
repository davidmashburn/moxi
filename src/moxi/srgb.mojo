"""Transfer between encoded sRGB bytes and linear light in the same primaries."""
from std.math import pow


def linear_srgb(byte: UInt32) -> Float64:
    """Decode the low byte of a packed channel."""
    return _linear(Float64(byte & 255)/255)


def _linear(v: Float64) -> Float64:
    return v/12.92 if v <= 0.04045 else pow((v+0.055)/1.055,Float64(2.4))


def srgb_byte(linear: Float64) -> Int:
    """Clip to the display range and round once at the byte boundary."""
    var v = max(Float64(0),min(Float64(1),linear))
    var encoded = 12.92*v if v <= 0.0031308 else 1.055*pow(v,Float64(1)/2.4)-0.055
    return Int(encoded*255+0.5)


comptime _BUCKETS = 4096


struct LinearSRGB(Movable):
    """Byte transfer without powers in the inner loop of a color filter.

    One linear bucket spans less than the closest pair of quantization
    thresholds (1 / (12.92 * 255)). At most one comparison is needed after
    looking up the byte that begins the bucket.
    """
    var _ramp: List[Float64]
    var _edges: List[Float64]
    var _base: List[UInt8]

    def __init__(out self):
        self._ramp = List[Float64](capacity=256)
        self._edges = List[Float64](capacity=256)
        self._base = List[UInt8](capacity=_BUCKETS)
        for i in range(256):
            self._ramp.append(linear_srgb(UInt32(i)))
            self._edges.append(_linear((Float64(i)+0.5)/255))
        var byte = 0
        for i in range(_BUCKETS):
            if Float64(i)/_BUCKETS >= self._edges[byte]:
                byte += 1
            self._base.append(UInt8(byte))

    def decode(self, byte: Int) -> Float64:
        return self._ramp[byte]

    def encode(self, light: Float64) -> Int:
        if light <= 0:
            return 0
        if light >= 1:
            return 255
        var byte = Int(self._base[Int(light*_BUCKETS)])
        return byte+Int(light >= self._edges[byte])
